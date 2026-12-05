# SSHTerm

A small SSH client for iPhone/iPad, like Termius: saved hosts, password or private-key login, full xterm-256color terminal.

- SSH: [Citadel](https://github.com/orlandos-nl/Citadel) (pure Swift, SwiftNIO SSH)
- Terminal: [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)
- Passwords and keys are stored in the iOS Keychain
- Host keys are checked trust-on-first-use, like `known_hosts`
- Supported keys: OpenSSH ed25519 and RSA (passphrase optional)

## Get the IPA

Every push to `main` runs GitHub Actions on a Mac runner and builds an **unsigned** IPA:

- **Releases** page → latest `SSHTerm build N` → `SSHTerm.ipa` (direct link, works in KSign "import from URL")
- or **Actions** tab → latest run → artifact `SSHTerm-ipa`

Sign it with KSign (or any signer) using your own certificate.

## Build locally (Mac)

```sh
brew install xcodegen
xcodegen generate
open SSHTerm.xcodeproj
```

Requires iOS 17+.
