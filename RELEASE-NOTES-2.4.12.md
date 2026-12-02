# DiskEncrypter Enhanced 2.4.12

This release fixes two problems found testing 2.4.11 on a Mac with a built-in SD card slot. It includes all the security fixes of 2.4.11; upgrade from 2.4.11 or earlier with the installer package.

## Fixes

- **Camera cards and HFS+ disks got no dialog in 2.4.11.** Their disks were made read-only, but the dialog was never queued, because the disk identifier arrived as `/dev/diskN` and the queue rejected that form. Identifiers are now stored without `/dev/`, and a test covers the real form.
- **An ejected card was reported as still writable.** When a card stayed busy for about 30 seconds, the script ejected it. A built-in SD card slot can eject the card and still report a failure, so the log said "still writable" and no notice was shown. Eject is now judged by whether the card is still mounted, checked two ways, and the user sees "Disk unmounted to protect your data".

## Notes

- The LaunchDaemon and installer scripts are unchanged from 2.4.11.
- The inventory checks in `inventory/` are updated for 2.4.12.
- In testing, the built-in SD card slot was held for 30 seconds by `loginwindow` once, then released. If you see this often in the logs, report it.

Package receipt `com.custom.diskencrypter` version `2.4.12`. macOS 15 or later.

SHA-256 for `DiskEncrypter_Enhanced_v2.4.12.pkg`:

`09d47d24521a88dab85ec7f8dd60af3c10c3cb75fde8b7a31d7436a7596ef9fd`
