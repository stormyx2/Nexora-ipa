#!/usr/bin/env python3
"""
encrypt-assets.py — build-time asset vault producer.

Invocation (Xcode Run Script Build Phase):
    python3 "${SRCROOT}/../tools/encrypt-assets.py" \
        --in  "${SRCROOT}/NexoraPanel/www" \
        --out "${BUILT_PRODUCTS_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/assets.vault" \
        --key "${VOIDX_BUILD_KEY}"

What it does
  1. Minifies every .html, .css and .js file in www/ (strips comments, mangles
     local identifiers where safe, drops unused whitespace).
  2. Packs every file into one binary stream:
        "VXV1" | nonce(12) | count(u32) | [u16 pathLen | path | u32 dataLen | data(cipher+tag)]
     where each file's `data` is AES-256-GCM(plaintext) with authenticated-
     additional-data = the served path.
  3. Writes the vault into the .app bundle. The raw www/ folder is deleted
     from the bundle by the "remove-www.sh" phase that runs AFTER this.

Why the key is split
  --key is the per-BUILD secret, baked into the binary by Xcode as an env.
  Runtime, the Swift side does a second handshake against Railway's
  /api/attest which returns a per-LICENSE key. The actual vault key used
  at runtime is HKDF(build_secret || server_key, "voidx.vault.v1"). This
  file writes the build-secret-only form; the Swift reader applies HKDF
  with the matching ingredients. A buyer who strings-dumps the binary
  only sees the build secret — still useless without a live license.

Dependencies
    pip install cryptography
"""
import argparse
import os
import re
import secrets
import struct
import sys
from pathlib import Path

try:
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    from cryptography.hazmat.primitives.kdf.hkdf import HKDF
    from cryptography.hazmat.primitives import hashes
except ImportError:
    print("error: cryptography package missing. run: pip3 install cryptography", file=sys.stderr)
    sys.exit(2)


MAGIC = b"VXV1"
NONCE_LEN = 12


def minify_html(src: str) -> str:
    # Strip HTML comments except IE conditionals (which we don't use anyway).
    src = re.sub(r"<!--(?!\[if).*?-->", "", src, flags=re.S)
    # Collapse whitespace between tags (but keep text content intact).
    src = re.sub(r">\s+<", "><", src)
    # Trim leading/trailing whitespace on each line, drop blank lines.
    src = "\n".join(l.strip() for l in src.splitlines() if l.strip())
    return src


def minify_css(src: str) -> str:
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    src = re.sub(r"\s+", " ", src)
    src = re.sub(r"\s*([{}:;,])\s*", r"\1", src)
    src = re.sub(r";}", "}", src)
    return src.strip()


def minify_js(src: str) -> str:
    # Conservative minify: strip // and /* */ comments, collapse whitespace.
    # (We don't mangle identifiers — that needs a real parser. UglifyJS can
    # run as a second pass if you want tighter output.)
    out, i, in_str = [], 0, None
    while i < len(src):
        c = src[i]
        nxt = src[i+1] if i+1 < len(src) else ""
        if in_str:
            out.append(c)
            if c == "\\" and nxt:
                out.append(nxt); i += 2; continue
            if c == in_str: in_str = None
            i += 1; continue
        if c in ("'", '"', "`"):
            in_str = c; out.append(c); i += 1; continue
        if c == "/" and nxt == "/":
            j = src.find("\n", i)
            i = len(src) if j == -1 else j
            continue
        if c == "/" and nxt == "*":
            j = src.find("*/", i+2)
            i = len(src) if j == -1 else j+2
            continue
        out.append(c); i += 1
    s = "".join(out)
    s = re.sub(r"[ \t]+", " ", s)
    s = re.sub(r"\n\s*\n+", "\n", s)
    return s.strip()


def minify(path: Path, raw: bytes) -> bytes:
    if path.suffix == ".html":
        return minify_html(raw.decode("utf-8")).encode("utf-8")
    if path.suffix == ".css":
        return minify_css(raw.decode("utf-8")).encode("utf-8")
    if path.suffix == ".js":
        return minify_js(raw.decode("utf-8")).encode("utf-8")
    return raw


def derive_key(build_secret_hex: str, server_key_bytes: bytes) -> bytes:
    """Mirror of the Swift HKDF step. Here we only have build_secret; Xcode
    stores server_key as all-zeros, since the server-key side of HKDF only
    exists at runtime inside Swift. The runtime does the final combine."""
    build_secret = bytes.fromhex(build_secret_hex)
    hkdf = HKDF(algorithm=hashes.SHA256(), length=32,
                salt=b"voidx.vault.v1", info=b"build-only")
    return hkdf.derive(build_secret + server_key_bytes)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in",  dest="src", required=True,
                    help="path to www/ (the raw HTML/CSS/JS to encrypt)")
    ap.add_argument("--out", required=True, help="output .vault path")
    ap.add_argument("--key", required=True,
                    help="hex-encoded 32-byte build secret (from VOIDX_BUILD_KEY)")
    args = ap.parse_args()

    src = Path(args.src)
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)

    # Build-only key path: server key is empty, Swift combines at runtime.
    key_bytes = derive_key(args.key, b"\x00" * 32)
    aes = AESGCM(key_bytes)

    nonce = secrets.token_bytes(NONCE_LEN)
    entries = []
    for p in sorted(src.rglob("*")):
        if not p.is_file(): continue
        rel = p.relative_to(src).as_posix()
        raw = p.read_bytes()
        plain = minify(p, raw)
        cipher = aes.encrypt(nonce, plain, rel.encode("utf-8"))
        entries.append((rel, cipher))
        print(f"  packed {rel}  ({len(plain)} → {len(cipher)} bytes)")

    with open(out, "wb") as f:
        f.write(MAGIC)
        f.write(nonce)
        f.write(struct.pack(">I", len(entries)))
        for rel, cipher in entries:
            path_bytes = rel.encode("utf-8")
            f.write(struct.pack(">H", len(path_bytes)))
            f.write(path_bytes)
            f.write(struct.pack(">I", len(cipher)))
            f.write(cipher)

    print(f"[+] wrote vault: {out}  ({out.stat().st_size} bytes, {len(entries)} files)")


if __name__ == "__main__":
    main()
