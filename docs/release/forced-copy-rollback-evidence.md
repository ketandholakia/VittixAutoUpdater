# RC1 forced-copy rollback evidence

The tester ran the signed B-to-C update on November 24, 2026, in a Windows 11
VirtualBox guest (build 26300.9711) as `dev`. The disposable demo used the
`v1.0.0-rc1` updater source and a guest-local HTTPS endpoint. B was version
`2.0.0.0` and C was version `3.0.0.0`. The run held a read-only sharing lock
on `zz-locked.txt` through the apply attempt.

| Check | Tester-reported evidence |
| --- | --- |
| Copy began before failure | The file watcher observed C create `01-new-in-C.txt`. |
| B restarted | The original PID was `3896` and the replacement PID was `3276`. The installed executable reported `2.0.0.0`. |
| All installed content recovered | The before and after SHA-256 snapshots matched, including `config/settings.ini`. |
| New payload file removed | `01-new-in-C.txt` was absent after rollback. |
| Failed staging retained | The tester reported `apply.cmd` at the retained staging path and listed `backup/files/00-replace-first.txt` (11 bytes) and `backup/files/zz-locked.txt` (23 bytes). |

The guest stored the hash snapshots and result summary under
`%LOCALAPPDATA%\VAU-RC1-Manual-261c12f2cf6646a68fa0f50e7aa26d10`.
