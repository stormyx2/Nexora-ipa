# CI build — zero Apple setup, zero repo secrets

The `build-ipa.yml` workflow produces an **unsigned** VOID X `.ipa` on
every push to `main`. You don't need an Apple Developer account. You
don't need to upload anything in Settings. The pipeline just runs.

## What triggers a build

- every push to `main` (including merges from feature PRs)
- or manually from **Actions → build ipa → Run workflow**

## Where the .ipa lands

- **Releases tab** — tagged `build-<run_number>`, newest at the top
- **workflow run artifact** — under the Actions tab, named `VoidX-ipa-<sha>`

## How your buyers install it (unsigned path)

Pick any one, all free, all on-device:

| installer   | iOS  | notes |
|---|---|---|
| **TrollStore** | 14.0 – 17.0 | permanent install, zero re-sign needed. Best option if the phone supports it. |
| **Scarlet**    | any         | on-device re-sign with a shared enterprise cert. |
| **Esign**      | any         | same as Scarlet, slightly different UI. |
| **Feather**    | any         | newer alternative, cleaner UI. |
| **Sideloadly** | any         | needs a Mac/Windows + USB cable; signs with the buyer's free Apple ID, re-sign every 7 days. |

For Morocco testers with no PC: Scarlet, Esign or Feather. Share the
Releases download URL, they open it in Safari, tap "install with
<installer>", done.

## What's in the repo

`.voidx_build_key` — the stable asset-vault build key. **Do not rotate
or delete this file.** The vault in old `.ipa` builds is decrypted with
HKDF(this key || server-key-from-/api/attest). If you ever regenerate
it, every existing installed .ipa will fail to decrypt its vault on
next launch and users will see "vault refused this key".

## Verifying the closed-source guarantee

The pipeline fails the build if `www/` leaks into the shipped `.ipa`
or if `assets.vault` is missing. Check the **Verify closed-source**
step in a run log to confirm.
