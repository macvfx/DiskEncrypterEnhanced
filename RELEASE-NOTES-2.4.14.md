# DiskEncrypter Enhanced 2.4.14

**Test build, not published.**

This release limits how long the enforcement script honours a Disk Encrypter Access exception. It includes all fixes of 2.4.11 to 2.4.13; upgrade with the installer package.

## Fixes

- **An exception is honoured only for a window Access can grant.** Before, the script let a disk stay writable as long as the exception record's expiry was in the future, however far ahead. Disk Encrypter Access grants at most 60 minutes, so a record that expires more than 61 minutes from now (the maximum plus a minute for clock steps) is now ignored. The script logs a warning and makes the disk read-only on the next run.

## Changes

- The expiry and the current time are read as plain decimal numbers. Leading zeros are not read as octal, and any value that is not a number is ignored.
- If the Mac's clock is set back by more than about a minute during an exception, the script ends the exception early. This fails safe; the Access helper's own expiry is unchanged.

## Notes

- Only the script changed. The LaunchDaemon and log rotation rule are the same as in 2.4.13.
- The inventory checks in `inventory/` are updated for 2.4.14 (new script hash). Macs still on 2.4.13 report `unrecognized` for script integrity until upgraded.
- A normal 60-minute exception keeps its disk writable until it ends, as before.

Package receipt `com.custom.diskencrypter` version `2.4.14`. macOS 15 or later.
