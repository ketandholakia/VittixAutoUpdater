# RC1 shutdown during manifest check

On November 24, 2026, the tester ran the RC1-based C demo as `dev` in the
Windows 11 VirtualBox guest. The guest-local HTTPS server logged that it
received the manifest request and held its response for eight seconds.

The tester reported closing the demo during the delayed check and observing
no crash or access-violation dialog. Afterward, the following guest command
returned no process:

```powershell
Get-Process VittixAutoUpdaterEnhancedDemo -ErrorAction SilentlyContinue
```
