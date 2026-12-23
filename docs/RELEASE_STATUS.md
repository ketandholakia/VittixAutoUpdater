# 1.0.0-rc1 release status

## October audit follow-up

Statuses reflect current source. The test column identifies automated coverage
and remaining verification gaps. The original findings are in the
[October security assessment](audit/03-security-assessment.md).

| Finding | Status | Fix commits and current behavior | Covering tests and gaps |
| --- | --- | --- | --- |
| VAU-001 Signed metadata disabled by default | Fixed | `b306ada` requires signed manifests by default. The network manager checks detached signatures against configured keys before parsing. The engine persists the accepted floor. [Configuration](../VittixAutoUpdater.Types.pas), [network](../VittixAutoUpdater.Network.pas), [anti-rollback](security/manifest-anti-rollback.md) | `SecureDefaultsRequireSignedMetadata`, `SignedManifestFetchRejectsTamperingAndUnknownKeys`, `EngineRejectsBadMetadataBeforePackageRequest`, and the scoped registry tests below |
| VAU-002 Incomplete multi-file rollback | Partially fixed | `4bc2436` backs up destinations and restores replaced files or removes new files on handled copy failure. The helper copies files in place. If the helper is killed or the machine loses power, the next start now reports `aoInterrupted` with the backup location, and the stale-staging sweep keeps that backup. Restoring automatically remains open; when the helper stops between renaming and replacing the executable, the application cannot start until `<exe>.old` is renamed back by hand. [Apply helper generation](../VittixAutoUpdater.Engine.pas) | `ApplyScriptBacksUpRestoresAndPreservesFiles` covers a forced copy failure. `ApplyScriptRecordsInterruptedApply` stops the helper after its backup step. Automatic startup recovery remains uncovered. |
| VAU-003 Predictable shared-temp helper | Fixed | `b306ada` uses a unique private staging directory, restricted ACLs, and exclusive helper creation. The helper now takes a per-install lock folder before changing files, so applies to the same installation serialize; a helper that cannot get the lock within 10 seconds leaves the installation alone. The engine removes a lock older than 15 minutes before it launches a helper. A lock left by a dead helper therefore blocks updates for up to 15 minutes, and the clearing is not run by the helper itself. [Staging](../VittixAutoUpdater.Staging.pas), [apply](../VittixAutoUpdater.Engine.pas) | `AllocationsAreUniqueAndUseProtectedAcl`, `ConcurrentAllocationsAreIsolated`, `ExistingStagingFileIsNotReused` cover staging. `ApplyScriptSerializesWithPerInstallLock` runs two real helpers against one installation, and `StaleApplyLockIsClearedOnlyWhenOld` covers stale-lock clearing. A helper killed while it holds the lock is covered by the stale-lock test only; no test kills a real helper. |
| VAU-004 ZIP limits and reparse protection | Partially fixed | `b306ada`, `b6c5236`, and `d3b198a` enforce archive limits and preflight path conflicts. The engine checks ancestors for reparse points, checks free space, and exclusively creates output with `FILE_FLAG_OPEN_REPARSE_POINT`. Output still uses full paths, so the proposed handle-relative extraction remains open. [Extraction](../VittixAutoUpdater.Engine.pas) | `ZipResourceLimitsEnforceBoundaries`, `ZipPreflightRejectsMalformedAndAmbiguousArchives`, `ZipExtractionRejectsReparsePointAncestorBeforeWrites`, `ZipExtractionRejectsReparseReplacementBeforeWrite` |
| VAU-005 Redirect and URL policy validation | Fixed | `b306ada` constrains secure redirect hops, and `21ad32b` discards intermediate GET response bodies. The URL policy rejects userinfo and an authority containing `@`, `\`, `%`, spaces, or control characters, in configured URLs, manifest `download_url` values, and redirect targets. GET and HEAD follow redirects themselves in every mode, including when `RequireHttps` is off, so every hop is validated and hop-limited before it is requested. The RTL `IHTTPResponse` does not expose the URL it was served from; with automatic redirects disabled, the final response always comes from the last validated URL. [Redirect handling](../VittixAutoUpdater.Network.pas) | `HttpsAndRedirectRulesArePureAndStrict`, `UrlPolicyRejectsCredentialsAndHiddenHosts`, `LoopbackHttpDownloadRetryResumeAndRedirects` (now also plain HTTP hop limit and credential redirect), `ManifestRedirectDiscardsResponseBody`. Live HTTPS redirect and downgrade acceptance remains pending. |
| VAU-006 Platform TLS validation and no transport pinning | Open | `b306ada` supplies the independent signed-metadata protection recommended by the audit. The network manager relies on Windows HTTP certificate and hostname validation. Authenticode publisher pins apply to installed payload binaries. [Transport](../VittixAutoUpdater.Network.pas), [Authenticode](../VittixAutoUpdater.Engine.pas) | No automated coverage for expired, hostname-mismatched, or untrusted TLS certificates. `AuthenticodeFixtureThumbprintAndPins` covers publisher pins only. |

## Post-audit fixes

| Issue | Status | Behavior | Covering tests and gaps |
| --- | --- | --- | --- |
| Apply helper did not wait for application exit | Fixed | The helper renamed `App.exe` as its exit check, but Windows allows a running executable to be renamed. The engine now passes its process ID, and the helper polls `tasklist` until that process exits or 120 seconds pass. On timeout the helper exits with code 1 and leaves the installation unchanged. [Apply helper generation](../VittixAutoUpdater.Engine.pas) | `ApplyScriptWaitsForProcessIdBeforeRename`, `ApplyScriptWaitsForRunningProcessToExit`, `ApplyScriptLeavesInstallUnchangedWhenProcessStaysRunning` |
| Engine reported success before the helper ran | Fixed | The helper writes its outcome to `HKCU\Software\VittixAutoUpdater\ApplyResult\<install hash>` before it restarts the application. `TakePreviousApplyResult` reads and clears it, and the VCL component raises `OnPreviousApplyResult` after the form loads. | `ApplyScriptRecordsOutcomeAndCleansStaging`, `ApplyScriptKeepsBackupWhenRestoreFails`, `ApplyScriptRejectsUnsafeResultKeyAndVersion`, `ApplyResultReaderParsesAndClearsResults`. The component event has no automated GUI test. If the helper is killed or the machine loses power, no outcome is recorded. |
| Staging directories left behind | Fixed | The helper removes its staging directory on every outcome except a failed restore, which keeps the backup for recovery. The engine constructor removes staging directories older than seven days that have no backup folder. | `ApplyScriptRecordsOutcomeAndCleansStaging`, `StaleStagingSweepRemovesOnlyOldUnprotectedDirectories` |
| Authenticode checked only `.exe` and `.dll` | Fixed | `RequiresAuthenticodeVerification` also covers `.bpl`, `.ocx`, `.cpl`, `.sys`, `.drv`, `.scr`, `.com`, and `.msi`. Revocation checking remains off (`WTD_REVOKE_NONE`). | `AuthenticodeCoversSignedBinaryTypes` |
| No clock skew allowance for `issued_at` | Fixed | `IsManifestWithinAge` accepts an `issued_at` up to `ManifestClockSkewMinutes` (10) ahead of the client clock. | `ManifestAgeRejectsStaleAndFutureDocuments` |
| `TUpdateManifest.Empty` leaked strings | Fixed | `Empty` uses `Default(TUpdateManifest)` instead of `FillChar`. | `EmptyManifestReleasesExistingStrings` |
| 8.3 short names bypassed install path checks | Fixed | `UsesShortNameAlias` compares each existing destination below the install directory with its long form, and the engine refuses a mismatch. | `ShortNameAliasesAreRejected` checks real aliases when the volume has 8.3 names. |
| Rollback floor read-check-write could race | Fixed | A `Local\` mutex keyed by the trust-state key serializes the update. A lock timeout fails closed. The lock covers sessions of one user; the floor is per user. | `RollbackFloorUpdateWaitsForOtherProcessLock` holds the lock from another thread, not another process. |
| Stale `VI_CON` user agent | Fixed | `DefaultUserAgent` is used by the configuration, the network manager, and when the configured value is empty. | `DefaultUserAgentNamesTheProduct` |
| `.sig` URL keeps the manifest query string | Open, documented | The signature URL appends `.sig` to the manifest path and keeps its query. Presigned manifest URLs therefore need a matching presigned signature URL, which is not supported. | — |
| Authenticode revocation not checked | Fixed (opt-in) | `CheckAuthenticodeRevocation` sets `WTD_REVOKE_WHOLECHAIN` with `WTD_REVOCATION_CHECK_CHAIN_EXCLUDE_ROOT`. It is off by default because clients that cannot reach revocation servers refuse updates. Configuration stream version 5 stores it. | `AuthenticodeRevocationIsOptIn`, `VisualComponentLoadsLegacyConfigData` (versions 1 to 5), `VclComponentStreamsConfigAndDeliversEventsOnMainThread`, `SettingsDialogRoundTripsRevocationOption`. No automated test verifies a revoked or online-checked certificate. |
| Settings dialog failed to load | Fixed | `OnControlChanged` was private, so the DFM could not bind its 26 events and creating `TUpdateSettingsForm` raised `EReadError`. It is now published. The test project now resolves the dialog's unscoped `Spin` and `Registry` units. | `SettingsDialogRoundTripsRevocationOption` creates the form from its DFM. |

## Windows package builds

From a Delphi 12 Athens RAD Studio Command Prompt with both Windows compilers
installed, run these commands in the repository root.

```bat
BuildPackages.bat Win32
BuildPackages.bat Win64
```

The Win32 command builds the runtime and design packages. The Win64 command
builds the runtime package. The Delphi 12 IDE uses the Win32 design package
and its Win32 `designide` dependency.

Check the Release BPL version resources for `Vittix` and version `1.0.0.0`.
Build `TestCompilation.dproj` in Debug for Win32 and Win64 and run each
`TestCompilation.exe` from the output directories under
`%TEMP%\VittixAutoUpdaterTests`. The pytest suite runs on pushes.

## Source archive

Run `powershell -File tools/make-release-zip.ps1` from the repository root
after committing the intended release contents. It archives `HEAD` to
`VittixAutoUpdater.zip`. Use `-OutputPath` to select another destination.
The optional `-IncludeTestLogs` switch includes any already committed
`docs/security/*.log` files. Keep new test logs with release evidence.

## Registry and clean-VM acceptance

`EnginePersistsRollbackFloorAndRejectsReplayedManifest` and
`RegistryCorruptionAndAccessFailureFailClosed` already cover registry persistence
across engine recreation, corruption, and simulated access failure in a
disposable HKCU test scope. Track separate process and clean-VM acceptance in
the [acceptance results](release/ACCEPTANCE_RESULTS.md).
