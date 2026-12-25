# SwitchSSH

SwitchSSH is a Mac app for people who use more than one Git account. It gives each repository the right SSH key, name and email, so work commits don't go out under your personal account, or the other way round.

- **Set it once:** choose an account for a repository, and Git uses it from then on. You can also clone a new repository with the right account from the start.
- **Catch mix-ups:** SwitchSSH looks through the folders you choose, shows repositories whose settings no longer match their account, and suggests an account for others. You confirm before a suggestion is applied.
- **Look after your keys:** load and unload keys, see which ones need attention or replacing, and review the servers your Mac trusts.
- **Change your mind:** Activity keeps a history of changes, with Undo.
- **Keep it private:** everything stays on your Mac unless you turn on iCloud sync, which never includes private keys. You can lock the app with Touch ID and save encrypted backups.

SwitchSSH never asks to sign in to GitHub or any other Git provider. It works with the SSH and Git already on your Mac.

## Install

You need a Mac with Apple silicon and macOS 13 or later.

1. Download the DMG from the [latest release](https://github.com/mehedee/SwitchSSH/releases/latest).
2. Open it and drag SwitchSSH to Applications.
3. Open SwitchSSH. It is signed by WorkersLab LLC and notarized by Apple.

Or install it with Homebrew:

```sh
brew install --cask madebyghost/tap/switchssh
```

## Connect your first repository

1. Open Guided Setup and select a local Git repository. Setup can be resumed from Settings → General.
2. Choose or add an account. Select a key and enter the Git hostname or an existing alias. You can generate a key and copy its public half in the same flow.
3. Review the account, author and signing changes. Apply & Verify checks local Git settings. Test Connection separately contacts the provider and requires a trusted host key.

Press ⌘K in Repositories or use the menu bar to switch later. Undo in Activity returns to the last state. Unassign restores the original configuration recorded for the project. External edits require review. SwitchSSH declines linked worktrees and mismatched remotes. A shell-level GIT_SSH_COMMAND can override local Git settings.

SSH Keys combines files and agent status. Loading keeps an identity available to the system agent. Unloading leaves the file in place. App Lock protects the interface and leaves agent access unchanged.

Settings groups General, Appearance, Security, Data & Sync and Help & About. Optional iCloud sync exchanges appearance and matching account IDs, labels and update times in a separate CloudKit record. Existing cloud records are untouched. Backups and account setup remain local by default.

## Development

```sh
swift run SwitchSSH
Scripts/verify-core.sh
swift test
Scripts/verify-professional.sh
Scripts/package-dmg.sh
```

For an isolated local app build, run `SWITCHSSH_APP_ONLY=1 Scripts/package-dmg.sh`. This prints a fresh app path under the build directory and leaves existing DMGs alone. To include native window checks in the tests, set `SWITCHSSH_UI_EVIDENCE_DIR` to a writable capture directory on a Mac with a window session.

The packaged DMG opens with `SwitchSSH.app`, an `Applications` shortcut for drag-to-install, and an installation guide.

For external testing before Developer ID notarization, create an ad-hoc-signed,
checksummed build. This seals the complete payload and verifies packaged icons
and Help resources, but macOS may still require Control-click -> Open once:

```sh
APP_VERSION=0.1.1 APP_BUILD=2 Scripts/package-tester-dmg.sh
shasum -a 256 -c dist/SwitchSSH-0.1.1-arm64-tester.dmg.sha256
```

Share the DMG and checksum as files (preferably through Drive, Dropbox, or an
equivalent file-transfer link). Testers should never re-sign or modify the app.

## WorkersLab registration

SwitchSSH distribution defaults are registered for the WorkersLab team identity:

- App bundle ID: `com.workerslab.switchssh`
- Help bundle ID: `com.workerslab.switchssh.help`
- iCloud container: `iCloud.com.workerslab.switchssh`
- Keychain access group: `APPLE_TEAM_ID.com.workerslab.switchssh`

In the Apple Developer portal, select the WorkersLab team and create these items before signing a production build:

1. Create an explicit App ID for `com.workerslab.switchssh`.
2. Enable iCloud with CloudKit and attach `iCloud.com.workerslab.switchssh`.
3. Enable Keychain Sharing for `com.workerslab.switchssh`.
4. Create or download a Developer ID provisioning profile for this App ID.
5. Install the WorkersLab `Developer ID Application` certificate and private key in Keychain.
6. Create a `notarytool` Keychain profile for the WorkersLab Apple Developer account.

## Signed and notarized distribution

The default `Scripts/package-dmg.sh` creates an explicitly unsigned development build. Production distribution uses `Scripts/package-signed-dmg.sh` and requires full Xcode, an installed Developer ID Application identity, the Apple Team ID, and a `notarytool` Keychain profile.

```zsh
export DEVELOPER_ID_APPLICATION='Developer ID Application: WorkersLab Team (TEAMID)'
export APPLE_TEAM_ID='TEAMID'
export BUNDLE_ID='com.workerslab.switchssh'
export ICLOUD_CONTAINER='iCloud.com.workerslab.switchssh'
export PROVISIONING_PROFILE='/path/to/SwitchSSH_WorkersLab.provisionprofile'
export NOTARY_PROFILE='SwitchSSH-WorkersLab-Notary'
./Scripts/signing-readiness.sh
./Scripts/package-signed-dmg.sh
```

Replace `TEAMID` with the 10-character Apple Team ID shown for WorkersLab in Apple Developer membership details or in the installed certificate name.

The signing script injects CloudKit and Keychain entitlements, signs with hardened runtime and timestamping, verifies with `codesign` and Gatekeeper, notarizes, staples, and reassesses the final DMG. Certificates and App Store Connect credentials must remain in Keychain and are never stored in the repository.

The first implementation targets macOS 13+ on Apple Silicon. It intentionally uses the system `ssh`, `ssh-keygen`, `ssh-add`, and `git` binaries.

## Security model

- Account setup writes scoped profiles. Explicit host, trust and key operations can also change files under `~/.ssh`.
- Profiles are generated under `~/.ssh/switchssh/profiles` with `0600` permissions.
- Repository bindings use local `core.sshCommand` and preserve the prior value for reversal.
- Optional repository-local `user.name`, `user.email`, and SSH commit-signing values are restored transactionally with the SSH command.
- Repository scans use a small worker pool; child-process stdout/stderr are drained concurrently, output is bounded, and cancellation terminates superseded processes.
- SSH-agent passphrases remain under `ssh-add`/macOS Keychain control and are never persisted.
- Known-host entries are never automatically accepted; explicit removal creates a timestamped backup.
- Audit records are local and redacted. No telemetry is collected.
- Exports require a password and encrypt all manifest data. Private keys are opt-in.
- The current built-in archive format uses PBKDF2-HMAC-SHA256 with AES-GCM; the file format is versioned for a future Argon2id migration.

## License

[MIT](LICENSE).
