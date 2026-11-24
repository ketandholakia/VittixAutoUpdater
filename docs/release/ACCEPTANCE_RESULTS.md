# 1.0.0-rc1 acceptance results

Run the [manual checklist](../../MANUAL_TEST_CHECKLIST.md) on a clean Windows VM
using the Delphi 12 Athens release builds. The registry rows track the
[VAU-T01 owner acceptance](../security/VAU-T01-owner-acceptance.md) scenarios,
including separate process execution for persistence. Record the date, tester,
and a link to evidence for each completed run. Store logs with release evidence.

| Acceptance item | Status | Date | Tester | Evidence link |
| --- | --- | --- | --- | --- |
| Install the signed release on a clean Windows VM as a standard user | NOT RUN | — | — | — |
| Normal update, rollback policy, signature rejection, stale-manifest rejection, and HTTPS redirect and downgrade handling | NOT RUN | — | — | — |
| Live HTTPS redirect and HTTP downgrade rejection | PASS | 2026-11-24 | dev | [HTTPS redirect evidence](https-redirect-evidence.md) |
| Download size, checksum, retries, interrupted transfer, and matching-ETag Range resume | NOT RUN | — | — | — |
| Close during manifest check and verify worker shutdown | PASS | 2026-11-24 | dev | [Manifest-check shutdown evidence](manifest-check-shutdown-evidence.md) |
| Close during package download and verify partial download cleanup | PASS | 2026-11-24 | dev | [Package-download shutdown evidence](package-download-shutdown-evidence.md) |
| Close immediately after Install and verify helper exit, replacement, restart, and staging cleanup | NOT RUN | — | — | — |
| Automatic shutdown after Install, replacement, restart, and helper file cleanup | PASS | 2026-11-24 | dev | [Install shutdown evidence](install-shutdown-evidence.md) |
| Repeat Install from a non-writable directory and verify refusal and absence of elevation | PASS | 2026-11-24 | VAUTest | [Program Files refusal evidence](program-files-refusal-evidence.md) |
| Consecutive signed updates A → B → C with final builds, non-ASCII install path, preserved settings, and rotating executable backup | PASS | 2026-11-24 | dev | [Consecutive update evidence](consecutive-update-evidence.md) |
| Forced mid-copy failure and verification of restored hashes, settings, restart, and retained backup | PASS | 2026-11-24 | dev | [Forced-copy rollback evidence](forced-copy-rollback-evidence.md) |
| Program Files refusal as a standard user and responsive GUI | PASS | 2026-11-24 | VAUTest | [Program Files refusal evidence](program-files-refusal-evidence.md) |
| SMB UNC refusal, responsive GUI, disabled Download, and zero network requests | PASS | 2026-11-24 | VAUTest | [SMB refusal evidence](smb-refusal-evidence.md) |
| SMB mapped-drive refusal, responsive GUI, disabled Download, and zero network requests | PASS | 2026-11-24 | VAUTest | [SMB refusal evidence](smb-refusal-evidence.md) |
| Authenticode publisher pin using the expected certificate SHA-256 thumbprint | PASS | 2026-11-24 | dev | [Authenticode pin evidence](authenticode-pin-evidence.md) |
| SmartScreen and customer antivirus with HTTPS download, signed payload, and Authenticode pin enabled | NOT RUN | — | — | — |
| Recoverable offline signing key and passphrase backups, with no private signing key on the test VM | NOT RUN | — | — | — |
| Record executable hash, manifest signature, Windows version, and GUI evidence | NOT RUN | — | — | — |
| Attach Win32 and Win64 DUnitX logs and the Python signing-test log to the release | NOT RUN | — | — | — |
| Registry rollback floor across fresh processes in a disposable HKCU test scope. Accept, persist, recreate, reload, reject older, and accept newer | NOT RUN | — | — | — |
| Corrupted rollback floor fails closed in a disposable HKCU test scope | NOT RUN | — | — | — |
| Registry access denial fails closed in a disposable HKCU test scope | NOT RUN | — | — | — |
