# RC1 SMB location refusal

On November 24, 2026, the tester ran the RC1-based demo in the Windows 11
VirtualBox guest as `VAUTest`. They launched it from the guest's Windows SMB
share, first via `\\localhost\VAU-RC1-SMB` and then via the same share mapped
to `Z:`.

The UNC screenshot showed the updater's unsupported UNC path error. The mapped
drive screenshot showed the unsupported network drive error. Download was
disabled in both screenshots. The tester confirmed that the demo remained
responsive after dismissing each dialog and that the HTTPS server logged no
new manifest or package requests during either attempt.
