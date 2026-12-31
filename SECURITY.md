# Security

Only the current preview is being maintained. There is no guaranteed response
time or paid security support agreement.

For a security problem, use the repository's **Security → Report a vulnerability**
entry when available. Do not open a public issue with private documents, index
contents, credentials, or an exploit that exposes another user's data.

If private reporting is unavailable, open a generic issue asking the maintainer
for a confidential channel, without technical or personal details.

The local content database stores plaintext. See [privacy](PRIVACY.md).

Pinfind distribution packages use Apple Development signing without Apple
notarization. Local source builds default to ad-hoc signing. Download the DMG
from [this repository's releases](https://github.com/kains2866/fox-find/releases)
and compare its SHA-256 with the published digest. If macOS cannot verify the
developer, use [Open Anyway for Pinfind](docs/GETTING-STARTED.md#first-launch)
only after confirming the source. If macOS reports malware or damage, or the
digest differs, stop and verify the package with the maintainer.

[In-app updates](docs/UPDATES.md) require signed Sparkle metadata and a signed
archive. The app carries Pinfind's public key. Keep the signing key private.
