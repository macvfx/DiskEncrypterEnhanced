# Disk Encrypter Access 0.2.2 (build 18)

This release makes the volume list update by itself instead of only on Refresh.

## Fixes

- **The volume list changed only when Refresh was clicked.** A disk mounted or ejected, or an exception that expired or was revoked, left the list out of date. Cause: the list was scanned only at launch and on Refresh, and the end of an exception was noticed only by the regular helper poll, so a missed poll hid it. Now:
  - the app watches for disks being mounted, unmounted and renamed, for the Mac waking, and for the app coming to the front, and scans again;
  - ejecting a volume removes it from the list at once and clears the selection, then scans again;
  - several mount events in a row make one `diskutil` scan, and scans never overlap;
  - the end of an exception is recognised by its request ID wherever the app hears about it (poll, start, revoke). The disks are scanned at once and again after the read-only remount settles, and History reloads;
  - around expiry the app asks the helper every 2 seconds.
- **The exception card now says when its volume is no longer mounted.**

## Notes

- Manual checks are in `Docs/TESTING.md` section 14. Tested on a Mac: the list updated by itself when an exception ended, when a card was ejected and when it was inserted again.
- Updating from 0.2.0 or 0.2.1: open the app once after installing; the helper restarts with the new build.
- The helper is unchanged from 0.2.1 apart from its version number. Opening the new build registers it again, as with every new build.
- Use with DiskEncrypter 2.4.13 or later. macOS 14 or later.
