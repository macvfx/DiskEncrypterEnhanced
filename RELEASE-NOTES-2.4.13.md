# DiskEncrypter Enhanced 2.4.13

This release makes failure notices tell the truth and enforces the end of a Disk Encrypter Access exception sooner. It includes all fixes of 2.4.11 and 2.4.12; upgrade with the installer package.

## Fixes

- **Failure notices said "read-only again" without checking.** When encryption or conversion failed, the script tried to make the disk read-only but ignored the result. The notice now adds what was measured: read-only again, taken offline, or "Read-only protection could not be confirmed. Stop writing to it and eject it." The last case is also logged as an error and recorded for the inventory checks.
- **"Taken offline" is now checked.** If the read-only mount failed, the disk was reported as unmounted without looking. Now a disk that is still mounted has its state read back: read-only is fine, writable is unmounted again and checked.
- **A partly converted HFS+ disk is found again.** A failed conversion can leave the disk under a new APFS container; that volume is the one made read-only.

## Changes

- The default `encryptionFailedMessage` and `conversionFailedMessage` now say only what failed; the result line is added by the script. A custom message that still says "read-only again" is shown only when that is true; otherwise the default is shown and a warning is logged.
- The LaunchDaemon also runs when the Disk Encrypter Access exception file changes, so a revoked or expired exception is enforced within seconds. The periodic pass runs every 5 minutes instead of 15.
- The logs are rotated. The package adds a rule to `/etc/newsyslog.d/`: `diskencrypter.log` and `diskencrypter_error.log` are compressed and rotated at 1 MB, keeping 5 copies. Before, nothing limited their size.

## Notes

- The LaunchDaemon changed. Install the package; the installer reloads the job.
- The inventory checks in `inventory/` are updated for 2.4.13, including the new LaunchDaemon hash.
- The 5-minute pass writes about three times as many log lines as the 15-minute pass did (about 18 lines per pass when nothing is found); rotation keeps the total to a few MB.
- `uninstall_launchdaemon.sh` also removes the rotation rule and archives the rotated logs.

Package receipt `com.custom.diskencrypter` version `2.4.13`. macOS 15 or later.

SHA-256 for `DiskEncrypter_Enhanced_v2.4.13.pkg`:

`bc22aebc0ca2f19f843f6199ae3750463c0f2ff6a9b9e323febba016a1a30d3a`
