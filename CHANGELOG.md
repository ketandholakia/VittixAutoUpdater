# Changelog

This project follows the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format.

## [1.0.0-rc1]

### Security

- Require signed update manifests by default and enforce HTTPS and package SHA-256 verification.
- Persist a per-installation anti-rollback floor for accepted signed metadata.
- Apply ZIP entry count, expanded size, compression ratio, and free-space limits before extraction.
- Stage updates in private directories and back up changed files before applying the update. Restore replaced files and remove newly added files when a copy fails.
- Refuse UNC paths and mapped network drives before network and staging work. Check that the install directory is writable before launching the apply helper.

### Fixed

- The apply helper now waits for the application process to exit, for up to 120 seconds, before it renames or copies any file. Windows allows a running executable to be renamed, so the previous rename retry did not wait for exit. If the application keeps running past the timeout, the helper exits with code 1 and leaves the installation unchanged.
- The apply helper records its real outcome (applied, not applied, rolled back, or restore failed) under `HKCU\Software\VittixAutoUpdater\ApplyResult\<install hash>` before restarting the application. `TUpdateEngine.TakePreviousApplyResult` reads and clears it, and `TVittixAutoUpdaterUI` reports it on the next start through the new `OnPreviousApplyResult` event, or in its status label when no handler is assigned. The status shown when the helper starts is now "Installing update after the application closes..." instead of claiming success.
- The apply helper removes its staging directory on every outcome except a failed restore, where it keeps the backup and records the directory as `RecoveryPath`. Previously a successful update left an empty staging directory and a failed one left the whole package behind.
- The engine removes staging directories left by interrupted updates when they are older than seven days. Directories that keep a recovery backup are never removed.
- The install directory write check now runs before the apply helper file is created.
