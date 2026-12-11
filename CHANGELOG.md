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
- With `VerifyAuthenticode` enabled, the engine now verifies `.bpl`, `.ocx`, `.cpl`, `.sys`, `.drv`, `.scr`, `.com`, and `.msi` files as well as `.exe` and `.dll`. Packages that ship unsigned Delphi runtime packages must sign them.
- Signed manifests whose `issued_at` is up to 10 minutes in the future are accepted, so clients whose clocks run slightly behind accept freshly signed manifests.
- `TUpdateManifest.Empty` no longer zeroes string fields with `FillChar`, which leaked the strings of the record it replaced.
- Package entries that reach an existing install file or folder through an 8.3 short name, such as `MYAPP~1.EXE`, are refused before the apply helper is created.
- Updates to the persistent rollback floor are serialized across processes with a per-installation mutex. A check that cannot take the lock within 10 seconds fails closed instead of possibly lowering the floor.
- The default user agent is `VittixAutoUpdater/1.0` everywhere. An empty configured user agent now falls back to it instead of sending none.
- Apply helpers for the same installation now serialize: the helper acquires a per-install lock before it changes files. If another helper already holds the lock, the new one waits for up to 10 seconds. If the lock is still held, the new helper exits with code 1 without touching the installation, the other helper's lock, or the shared result. This prevents two applies from interleaving their file copies. A lock folder older than 15 minutes was left by a helper that died, and the engine removes it before it launches the next helper, so a killed helper cannot block updates for good.
- An apply helper that was killed, or stopped by a power loss, left no outcome, so the next start reported nothing. The helper now records an `aoInterrupted` outcome with the backup location before it changes the installation, and replaces it with the real outcome when it finishes. Interrupted results younger than 15 minutes are not reported, because the helper may still be running.
- Update URLs, manifest download URLs, and redirect targets that carry credentials (`https://user:pass@host`) are rejected, as are authorities containing `\`, `%`, spaces, or control characters, which could hide a second host from the URL parser.
- With `RequireHttps` disabled, redirects were followed by the HTTP client without the updater's hop limit or URL checks. The updater now follows redirects itself in every mode, so the final response always comes from a validated URL.
- The settings dialog could not be created because its shared change handler was not published, so loading the form failed with "Error reading EditAppName.OnChange: Invalid property value".

### Added

- `TUpdaterConfig.CheckAuthenticodeRevocation`, off by default. With `VerifyAuthenticode`, it checks every certificate below the root for revocation and refuses the update when a revocation server cannot be reached. The settings dialog has a matching checkbox, and the component saves the option in configuration stream format version 5. Older streams load with the option off.
