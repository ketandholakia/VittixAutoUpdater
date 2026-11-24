# RC1 automatic shutdown after Install

On November 24, 2026, the tester applied the signed C update to a fresh
RC1-based A demo as `dev` in the Windows 11 VirtualBox guest. Clicking Install
closed the old demo automatically before the tester could close the form
manually. The tester reported no crash or access violation.

The installed executable reported version `3.0.0.0` and ran from the test
install path with PID `480`, replacing the original PID `6072`. The recursive
staging comparison showed one new empty operation directory. The downloaded
package, extracted payload, backup, and apply script were absent. The helper
exit code was not captured.

This run covers the automatic shutdown path. Closing the form manually after
helper launch remains unexercised.
