# RC1 Authenticode publisher pin evidence

On November 24, 2026, the tester ran Win32 RC1-based demos as `dev` in the
Windows 11 VirtualBox guest. The guest trusted the disposable Authenticode
publisher certificate. Both runs downloaded the same signed C package from
the guest-local HTTPS endpoint with Authenticode verification enabled.

- With an all-zero publisher pin, the updater reported “Authenticode or
  publisher pin verification failed” and remained at version `2.0.0.0`.
- With the matching SHA-256 publisher pin
  `1efd0cbb50d876f629e8659b390ed651f7b0e229ad8753b8fabd4de82a2263e5`,
  the first install attempt reached the writable-location check and stopped.
  After launching the fixture from a writable guest-local folder and retrying,
  the demo restarted and displayed version `3.0.0.0`.

The tester supplied screenshots of both outcomes. SmartScreen and customer
antivirus acceptance with the release publisher certificate remains pending.
