# CI build — one-time secret setup

The `build-ipa.yml` workflow produces a signed `.ipa` on every push to
`main`. You need to upload 7 repo secrets ONCE. After that, every merge
creates a Release with the `.ipa` attached.

Go to **Settings → Secrets and variables → Actions → New repository secret**
and add these names:

| secret | what it is | how to generate |
|---|---|---|
| `APPLE_CERT_P12_BASE64` | your iOS signing cert | `security export -k login.keychain -t certs -f pkcs12 -P 'pw' -o cert.p12 && base64 -i cert.p12 \| pbcopy` |
| `APPLE_CERT_PASSWORD` | passphrase for the `.p12` above | the `pw` you chose during export |
| `APPLE_PROVISIONING_PROFILE_BASE64` | your `.mobileprovision` | `base64 -i Nexora.mobileprovision \| pbcopy` |
| `APPLE_PROVISION_UUID` | the UUID inside the profile | `security cms -D -i Nexora.mobileprovision \| grep -A1 UUID` |
| `APPLE_TEAM_ID` | your 10-char Apple team id | developer.apple.com → Membership |
| `APPLE_BUNDLE_ID` | matches the profile | default: `com.nexora.panel` |
| `KEYCHAIN_PASSWORD` | throwaway scope for the CI keychain | any random string, `openssl rand -hex 16` |
| `VOIDX_BUILD_KEY` | asset-vault build secret | `openssl rand -hex 32` — **do not rotate** or old ipas can't decrypt |

Optional:
| secret | default | notes |
|---|---|---|
| `EXPORT_METHOD` | `ad-hoc` | set to `development` for a dev build, `app-store` for TestFlight/App Store |

## What triggers a build

- every push to `main` (including merges from feature PRs)
- or manually from **Actions → build ipa → Run workflow** on the `main` branch

## Where the .ipa lands

- **Releases tab** — tagged `build-<run_number>`, newest at the top
- **workflow run artifact** — under the Actions tab, named `VoidX-ipa-<sha>`
  (kept for 90 days by default)

## What the pipeline verifies before publishing

- the `.ipa` contains **no `www/`** folder (closed-source check)
- the `.ipa` contains `assets.vault` (asset-encryption step ran)

If either check fails the workflow fails and no release is published.
