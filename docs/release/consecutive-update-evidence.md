# RC1 consecutive update evidence

The tester ran consecutive signed updates on November 24, 2026, as `dev` in
the Windows 11 VirtualBox guest. The disposable demo builds used
`v1.0.0-rc1` updater source and the guest-local HTTPS endpoint. The install
directory ended in `Café`. The tester left the executable backup in place
between updates.

| Check | A → B | B → C |
| --- | --- | --- |
| Updated app launched in a new process | Yes, version `2.0.0.0` | Yes, version `3.0.0.0` |
| Installed executable and secondary file matched the payload SHA-256 hashes | Yes | Yes |
| Local settings matched the original SHA-256 hash | Yes | Yes |
| Executable backup matched the previous build's SHA-256 hash | Yes, matched A | Yes, matched B |

The tester supplied the output from the guest evidence file at
`%LOCALAPPDATA%\VAU-RC1-Sequence-25ed222b4e2d4cb89ac0adb0238f2d9b\result.txt`.
