# RC1 shutdown during package download

On November 24, 2026, the tester ran a fresh copy of the RC1-based demo as
`dev` in the Windows 11 VirtualBox guest. The guest-local HTTPS endpoint
served the signed C manifest and streamed the package in delayed chunks.
The server reported that the package transfer had started, then reported
that the client closed the connection during a write.

The tester reported closing the demo during the transfer and seeing no crash
or access-violation dialog. The guest PowerShell process query returned no demo
process. A recursive comparison against the staging directory baseline
returned no new files or directories after shutdown.
