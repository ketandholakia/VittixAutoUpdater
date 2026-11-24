# RC1 live HTTPS redirect and downgrade evidence

On November 24, 2026, the tester ran the RC1-based A demo as `dev` in the
Windows 11 VirtualBox guest with the guest-local HTTPS test server.

- The manifest endpoint returned a 302 redirect to an HTTPS URL. The server
  observed a request to the redirect target, served the manifest, and then
  served its detached signature. The demo log showed “Update available” and
  “User declined update.”
- After the tester reset the demo, the manifest endpoint redirected to
  `http://127.0.0.1:8080/downgrade-target`. The demo displayed “HTTPS redirect
  rejected: invalid target or HTTPS downgrade” and kept Download disabled.
  The HTTP target's request marker was absent.
