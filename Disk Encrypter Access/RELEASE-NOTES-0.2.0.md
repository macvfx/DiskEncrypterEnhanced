# Disk Encrypter Access 0.2.0 (build 16)

This release makes the helper keep responsibility for a writable disk until it is read-only again: after **End Now** on a busy disk, after a start that fails half-way, and while the app is being updated. It fixes the three open review items for the helper.

## Fixes

- **End Now on a busy disk waited for the original expiry.** If a file was open, **End Now** left the exception "restoration pending", but the helper only retried once the original expiry time had passed. Until then only DiskEncrypter's own pass could make the disk read-only, every 15 minutes before 2.4.13. A pending exception is now retried every 30 seconds (every 5 minutes after 10 tries) from the moment it is ended, and History records it as ended early.
- **A start that failed half-way dropped the record.** If saving the exception or writing the `granted` audit entry failed after the disk had been remounted writable, the helper deleted the record and ignored whether the read-only remount worked. The disk could stay writable until DiskEncrypter's next pass. Now the record is kept as "restoration pending" until the disk is measured read-only or disconnected, and the error says whether protection is back or still being restored. If the record can't be saved at all, the helper keeps it in memory, refuses new exceptions, and the window shows a storage problem.
- **An app update could replace the helper that owned an exception.** 0.1.5 to 0.1.7 registered the helper again after an update before asking it anything, and that stops the running helper. Now:
  - the app asks the helper first; if it answers with an exception, the app leaves it alone and says "A disk exception still uses the current helper. The helper updates after the exception ends.", then updates it once the exception has ended;
  - a helper that doesn't answer can still be registered again, because it can't restore anything and the protected record survives for the new helper;
  - a helper whose file an update replaced keeps running and answering while it owns an exception, and restarts only when it owns none;
  - **Reset Helper** asks the helper first and is refused while it answers with an exception.
- **A start interrupted by a crash or restart was honoured until expiry.** A record left "activating" is now treated as a failed start and restored when the helper starts.

## Changes

- When the helper's registration changes during an exception (for example it needs approval again), the window keeps showing the exception, marked "Last known state", instead of hiding it.
- A disk already mounted read-only counts as protected; the helper no longer unmounts it again.
- The audit log records why protection was restored (expiry, ended early, failed start). Records from older helpers are logged as "cause not recorded".

## Notes

- Updating from 0.1.7 while no exception is active works as before: no click, and the footer versions match.
- Updating while an exception is active: the old helper finishes it, then updates. Click **End Now** to update sooner.
- Known limit: a record held in memory because it couldn't be saved does not survive a helper crash or restart. DiskEncrypter's own enforcement then makes the disk read-only, because the saved record is not active.
- Use with DiskEncrypter 2.4.13 or later. 2.4.13 also enforces the end of an exception within seconds. macOS 14 or later.
