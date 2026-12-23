# RC1 Program Files refusal

On November 24, 2026, the tester used the standard local account `VAUTest`
in the Windows 11 VirtualBox guest to run the RC1-based A demo from
`C:\Program Files\VAU-RC1-ProgramFiles-Test`.

The demo downloaded the signed `3.0.0.0` update from the guest-local HTTPS
endpoint. On Install, it reported “Install location not writable; a signed
elevated helper is required.” The screenshots show the installed version
remaining at `1.0.0.0` and the log toggle responding after the dialog was
dismissed. The tester reported seeing no UAC credential prompt.
