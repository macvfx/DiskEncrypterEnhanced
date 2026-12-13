# Changelog

Newest first. The current release is 2.4.13 (`RELEASE-NOTES-2.4.13.md`); the security fixes arrived in 2.4.11 (`RELEASE-NOTES-2.4.11.md`). Versions before 2.4.11 are superseded and have security issues: don't deploy them.

## 2.4.14 (test build, not published)
- **FIXED:** An exception record from Disk Encrypter Access kept a disk writable until its expiry, however far ahead that was (security review finding SEC-E1-03). Cause: `is_volume_write_exception_active` checked only that the expiry was in the future. Access grants at most 60 minutes, so the script now honours an `activating` or `active` record only while it expires no more than 61 minutes from now (the extra minute allows for clock steps). A record further out is ignored, logged as a warning, and the disk is made read-only on the next run.
- **CHANGED:** The expiry and the current time are read as plain decimal numbers (`10#`, at most 12 digits), so a value with leading zeros is not read as octal and anything else is ignored.
- **CHANGED:** If the Mac's clock is set back by more than about a minute during an exception, the script now ends the exception early. This fails safe; the helper's own expiry is unchanged.
- **CHANGED:** The inventory checks in `inventory/` are pinned to the 2.4.14 script. The LaunchDaemon is unchanged.

## 2.4.13 (released 3 December 2026)
- **FIXED:** When encryption or conversion failed, the notice said the disk was "read-only again" without checking. Cause: the failure branches ignored `mountReadOnly`'s result and showed a fixed message, so a disk that stayed writable, or was taken offline, was described as read-only. The notice now adds the measured result: read-only again, taken offline, or "Read-only protection could not be confirmed. Stop writing to it and eject it." The last case is logged as an error and recorded for the inventory checks.
- **CHANGED:** The default `encryptionFailedMessage` and `conversionFailedMessage` now say only what failed; the script adds the result line. A custom message that still says "read-only again" is used only when that is true; otherwise the default is shown and a warning is logged.
- **FIXED:** When the read-only mount failed, the disk was reported as "taken offline" without checking. Cause: `mountReadOnly` trusted the failed mount command. If the volume is still mounted (something mounted it again), its state is now read back: read-only counts as protected, writable is unmounted again and checked, and anything unproven returns "still writable". The "unmounted again" path also checks that the volume is really gone.
- **FIXED:** After a failed HFS+ conversion the original identifier was protected, which a partial conversion can turn into an APFS physical store. If the disk now has an APFS container, its volume is protected instead.
- **CHANGED:** The LaunchDaemon also runs when `/var/db/DiskEncrypter/active-exception.plist` changes, so a revoked or expired Disk Encrypter Access exception is enforced within seconds, and the periodic pass is every 5 minutes instead of 15 (`StartInterval` 300). The LaunchDaemon changed: install the package.
- **FIXED:** Enforcement ran every 10 seconds, for as long as anything wrote to any mounted volume (iCloud, a backup). Cause: the LaunchDaemon watched `/Volumes`, and launchd watches fire for writes anywhere beneath the folder, not just for new mounts; launchd's 10-second minimum set the pace. New disks are now found with `StartOnMount`, which starts the job only when a file system is mounted. Earlier releases have the same problem.
- **ADDED:** Log rotation. The package installs `/etc/newsyslog.d/com.custom.diskencrypter.conf`: `diskencrypter.log` and `diskencrypter_error.log` are compressed and rotated at 1 MB, keeping 5 copies. Cause: nothing rotated the logs, and the 5-minute pass writes about 18 lines when nothing is found (roughly 340 KB a day). The uninstaller removes the rule and archives the rotated logs too.

## 2.4.12 (released 2 December 2026)
- **FIXED:** HFS+ and ExFAT/FAT/NTFS disks never got a dialog in 2.4.11. Cause: discovery gives their physical disk as `/dev/diskN`, and the dialog queue's validation accepted only `diskN`, so the entry was rejected ("Not queuing a dialog … unexpected volume details"). The tests had used `diskN` only. Identifiers are now stored without `/dev/`; a test uses the real form.
- **FIXED:** A card ejected after staying busy was logged as "still writable" with no notice. Cause: a built-in SD card slot returns a failure from `diskutil eject` even when the card is ejected, and the script trusted the exit code. Eject is now judged by the result: no mount point from `diskutil` and no entry in the mount table.

## 2.4.11 (released 2 December 2026)
- **FIXED:** Encrypting a disk showed up to three windows with countdown bars ("Encrypting…", "Encryption Complete", "Encryption Summary"). The bars were timers, not progress, and the first window often stayed open because the wrong process was stopped. "Encryption Complete" also said the disk was encrypted when encryption had only started. There is now one notice, "Encryption started", and the summary appears only when more than one disk was encrypted.
- **ADDED:** HFS+ disks show a "Converting to APFS" window with a moving bar while conversion runs, which can take minutes. It closes when conversion ends.
- **FIXED:** While a disk was briefly writable during encryption, the protection pass that the remount triggered could make it read-only again mid-step. The disk is now marked while it is being encrypted and the protection pass leaves it alone.
- **FIXED:** If encryption or conversion failed, the disk was left writable. It is now made read-only again.
- **CHANGED:** Short messages (hint not saved, passwords didn't match, encryption started or failed, disk unmounted) are compact windows with a heading. Queued dialogs say how many more disks are waiting.
- **CHANGED:** A protection pass scans again only when a new volume appeared while it ran, not after its own remounts.
- **REMOVED:** The old erase-capable v2.3 script (`DiskEncrypter_Enhanced.sh`) and the manual installer (`install_launchdaemon.sh`, `com.custom.diskencrypter.volumewatcher.plist`). They installed outdated code with known security issues. Use the installer package, which also removes the old manual install's LaunchDaemon.
- **REMOVED:** The `titleProgress`, `subTitleProgress` and `mainButtonLabelProgress` settings, used only by the removed progress window. New settings: `encryptionStartedMessage`, `encryptionFailedMessage`, `conversionWorkingMessage`, `conversionFailedMessage`, `workingButtonLabel`. Messages can contain `{name}`, replaced with the disk's name.

## 2.4.10 (test build, not published)
- **FIXED:** In 2.4.9 the dialog process never started when the script ran as a LaunchDaemon, so disks were made read-only but no dialog appeared. It was started with `nohup`, which in a system daemon exits with "can't detach from console" without running anything. It is now started as a plain background process.

## 2.4.9 (test build, not published)
- **SECURITY:** The encryption password is passed to `diskutil` on standard input (`-stdinpassphrase`) instead of as a command argument, so it never appears in the list of running processes.
- **CHANGED:** The default password minimum is now 8 characters, up from 4. Set `passwordRegex` and `passwordRegexErrorMessage` in managed preferences to choose another rule.
- **ADDED:** A password hint that contains the password is not saved, because anyone holding the disk can read the hint. The user is told, and encryption continues without a hint. New setting: `hintContainsPasswordMessage`.
- **FIXED:** Encrypting and setting the hint unmounted every volume on the physical disk, not just the one being encrypted. They now unmount only that volume.
- **FIXED:** Warnings and errors appeared only in `diskencrypter_error.log`, so the main log could look as if a disk was skipped for no reason. They now appear in both logs.
- **FIXED:** The log said `source: plist` for the dry-run and log-level settings even when there was no settings file.
- **FIXED:** If a disk could not be made read-only, it was left writable after a single try, usually because macOS was still busy with it just after it mounted. The script now retries for about 30 seconds and logs which program is holding the disk. If that fails it tries to eject the disk, and if the read-only mount itself fails it leaves the disk unmounted. Either way the user is told to plug it back in.
- **ADDED:** `forceUnmountOnFailure` (default `no`). When `yes`, a disk that stays busy is force-unmounted and then mounted read-only. It is off by default because a forced unmount can cut off a file being written, which could damage a camera card.
- **CHANGED:** Choosing **Keep Read-Only** on a disk that could not be made read-only now tries again. New settings: `disconnectedMessage`, `stillWritableMessage`.
- **CHANGED:** "No supported unencrypted partitions found" no longer appears as a warning on every run; it is a verbose-level message.
- **FIXED:** While a dialog waited for an answer, the whole script waited too, so a disk connected in the meantime was never made read-only. Protection now never waits for a dialog: each run makes disks read-only, adds a dialog for each to a root-only queue (`/var/db/DiskEncrypter/pending-dialogs.txt`), and finishes. A separate dialog process (the script run with `--dialogs`) shows queued dialogs one at a time, and skips any disk that has since been removed, encrypted or given a Disk Encrypter Access exception.
- **FIXED:** Dialogs could open behind other windows and go unnoticed, because swiftDialog has no Dock icon. They now open centred and stay above other windows.
- **ADDED:** `dialogTimeoutSeconds` (default `900`, 15 minutes; `0` means never). An unanswered dialog closes and counts as **Keep Read-Only**.
- **CHANGED:** The LaunchDaemon now sets `AbandonProcessGroup`, so the dialog process outlives the run that started it, and `StartInterval` 900, a protection pass every 15 minutes in case a mount event is ever missed. That pass also shows dialogs that were waiting for someone to log in.
- **CHANGED:** Routine "already encrypted, skipping" and "mounted read-only, skipping" lines are verbose-level, so the 15-minute pass keeps the log short.

## 2.4.8 (test build, not published)
- **FIXED:** The sidebar text in the exFAT/FAT/NTFS dialog was cut off mid-warning, because the sidebar does not scroll. The dialog is now 700×600 and the text is shorter.
- **CHANGED:** The same sidebar now says not to erase or encrypt camera cards, and to keep them read-only. The encryption steps are marked as for external drives only.
- **CHANGED:** All three disk dialogs (APFS, HFS+ and ExFAT/FAT/NTFS) share one layout: the disk on one line, a heading, then a short list explaining each button. The APFS and HFS+ dialogs open at 820×720 so their text no longer scrolls above the password fields. The default `subTitlePassword`, `subTitleConversion` and `subTitleNonEncryptable` texts changed; Macs that set them in managed preferences keep their own text.
- **ADDED:** If a disk could not be made read-only, its dialog says so ("Could not make this disk read-only") instead of claiming it is protected, and the dialog is never hidden by the cooldown. New settings: `headingReadOnly`, `headingReadOnlyFailed`, `noteReadOnlyFailed`.
- **FIXED:** The default dialog icon (`FileVaultIcon.icns`) no longer exists on current macOS, so swiftDialog showed a generic speech bubble. The default is now Apple's external drive icon, and the ExFAT/FAT/NTFS dialog shows an SD card symbol (new setting `iconPathNonEncryptable`). If a configured icon file is missing, a built-in disk symbol is used instead. Managed preferences that still name `FileVaultIcon.icns` get the fallback.
- **CHANGED:** In the ExFAT/FAT/NTFS (camera card) dialog, **Keep Read-Only** is now the default blue button, so Return keeps the card read-only. **Eject** is the secondary button. The `secondaryButtonLabelNonEncryptable` and `exitButtonLabelNonEncryptable` settings still set the Keep Read-Only and Eject labels.

## 2.4.7 (test build, not published)
- **SECURITY:** Hardened how enforcement keeps its own state and handles helper files. Upgrading from 2.4.6 is recommended.
- **FIXED:** A volume is always made read-only before any "recently handled" check; that check now only avoids showing the same dialog twice.
- **FIXED:** Read-only enforcement unmounts only the affected volume, checks each step and confirms the volume really is read-only. Failures are recorded in `/var/db/DiskEncrypter/last-enforcement-failure.txt`.
- **FIXED:** Enforcement now runs when nobody is logged in (login window, startup, after logout). Dialogs wait until the disk is next connected with someone logged in.
- **FIXED:** A password containing " : " was shortened before encryption, so the disk could end up with a different password than the one typed. Passwords are now read from swiftDialog's JSON output, with a confirmation field.
- **CHANGED:** `downloadSwiftDialog` now defaults to `no`; deploy swiftDialog with your MDM. The download fallback, if enabled, uses a private temporary folder and checks every step.
- **FIXED:** The installer stops and removes the older `com.custom.diskencrypter.volumewatcher` job, clears a disabled override, and only reports success after confirming the daemon is running the installed script.
- **FIXED:** Upgrades could fail with "Bootstrap failed: 5" because the new daemon was started before launchd had finished removing the old one. The installer now waits for the old job to go and retries the start for up to 10 seconds.

## 2.4.6
- Adds fail-closed, time-limited UUID exceptions created by Disk Encrypter Access.
- Keeps the global DiskEncrypter LaunchDaemon loaded while allowing one approved volume.
- Accepts only root-owned mode `600` state with an active status and future expiry.
- Ships as Munki-upgradable package receipt `com.custom.diskencrypter` version `2.4.6`.

## 2.4.5
- **FIXED:** Password hints can now have spaces when encrypting
- Fixed it twice. Should really work now. Default Managed Pref was blocking.
  
## 2.4.4
- **FIXED:** Passwords can now have spaces when encrypting
- Fixed a typo in the error dialog
- Fixed the highlighted text in the installer packge install flow

  *KNOWN ISSUES:*
- If HFS formatted volume has a MBR pation scheme then conversion to APFS will fail. You will need to erase the drive
 
## 2.4.3
- **CHANGED:** Safer option. It does not offer to erase non-encryptable disks , only mount read only or eject
- Instructions in dialog to erase disks after backin up data
- Re-name script from "DiskEncrypter_Enhanced-NO-ERASE.sh" to "DiskEncrypter_Enhanced.sh" to use if installing manually

  *KNOWN ISSUES:*
- If HFS formatted volume has a MBR pation scheme then conversion to APFS will fail. You will need to erase the drive
- Password can't have spaces when encrypting. 
  
## v2.3

- **Changed:** Auto-mount unencrypted disks as read-only before prompting user
- Use "DiskEncrypter_Enhanced.sh" v.2.3 to if installing manually for the "EraseEncrypt" option (that script and the manual installer were removed in 2.4.11)
- Updated dialog options: "Keep Read-Only", "Eject", "Encrypt"
- Improved user workflow with safer default (read-only mount)
- Scans for Internal SD card slot volumes
  
## v2.2

- **Fixed:** Read-only mount re-prompt issue - volumes mounted as read-only or unmounted are now automatically skipped during scanning, preventing repeated prompts when new volumes appear

## Version history summary

### v2.4.11 - December 2, 2026 (released)
- **FIXED:** One "Encryption started" notice instead of three countdown windows; real progress window for HFS+ conversion.
- **FIXED:** Disk no longer made read-only mid-encryption; failed encryption leaves it read-only, not writable.

### v2.4.10 - December 2, 2026 (test build)
- **FIXED:** Dialogs never appeared in 2.4.9: the dialog process failed to start under launchd.

### v2.4.9 - December 2, 2026 (test build)
- **SECURITY:** Password passed to `diskutil` on standard input, never as an argument.
- **CHANGED:** Default password minimum 8 characters; hints containing the password are not saved.
- **FIXED:** Per-volume unmount when encrypting; warnings in the main log; misleading "source: plist" log line.
- **FIXED:** Read-only step fails closed: retries a busy disk, then ejects or leaves it unmounted. Optional `forceUnmountOnFailure`, off by default.
- **FIXED:** Protection no longer waits for an open dialog; dialogs are queued and shown by a separate process, on top, with a 15-minute timeout. A 15-minute safety-net pass was added.

### v2.4.8 - December 2, 2026 (test build)
- **FIXED:** exFAT/FAT/NTFS dialog sidebar text no longer cut off; it now warns not to erase or encrypt camera cards.
- **CHANGED:** Clearer layout for all disk dialogs, an honest heading when read-only fails, and disk icons that exist on current macOS.

### v2.4.7 - December 2, 2026 (test build)
- **SECURITY:** Hardened enforcement state handling and the optional swiftDialog download.
- **FIXED:** Read-only protection is applied before the dialog cooldown, verified after mounting, and applied with no one logged in.
- **FIXED:** Passwords containing " : " were shortened before encryption; passwords now come from JSON output with a confirmation field.
- **FIXED:** Installer removes the legacy job, clears a disabled override and verifies the running daemon.

### v2.4.6 - October 29, 2026
- **ADDED:** Protected, time-limited Volume UUID exceptions for Disk Encrypter Access.
- **SECURITY:** Invalid, unsafe, mismatched or expired exception state fails closed to normal read-only enforcement.
- **DEPLOYMENT:** Versioned Munki upgrade package using receipt `com.custom.diskencrypter` version `2.4.6`.

### Included in 2.4.11 (fixed after 2.4.6)
- **FIXED:** `uninstall_launchdaemon.sh` did nothing on Macs installed from the installer package. The package installs LaunchDaemon `com.custom.diskencrypter`, but the uninstaller only looked for `com.custom.diskencrypter.volumewatcher` (the `install_launchdaemon.sh` label), so the daemon stayed loaded after its script was deleted. It now handles both labels and removes the package receipt.
- **DOCS:** Installation, troubleshooting and file locations now cover both LaunchDaemon labels, including a verified stop, remount, write, eject and restart procedure for temporary unencrypted-disk access.

### v2.4.5 - December 15, 2025
- **FIXED:** Password hints can now have spaces when encrypting
  
### v2.4.4 - December 12, 2025
- **FIXED:** Passwords can now have spaces when encrypting
- Fixed a typo in the error dialog
- Fixed the highlighted text in the installer packge install flow
  
### v2.4.3 - December 11, 2025
- Fixed duplicate dialog issue caused by LaunchDaemon re-triggering
- Added lock file mechanism to prevent concurrent runs
- Added processed volumes tracking to prevent re-processing
- Prevents feedback loop from disk unmount events

### v2.4.2 - December 10, 2025
- Improved dialog layout with infobox for detailed instructions
- Reduced main message text to prevent scrolling
- Better user experience with cleaner dialog presentation

### v2.4 - December 10, 2025
- **CHANGED:** Safer option. It does not offer to erase non-encryptable disks , only mount read only or eject
- Instructions in dialog to erase disks after backin up data
- Re-name script from "DiskEncrypter_Enhanced-NO-ERASE.sh" to "DiskEncrypter_Enhanced.sh" to use if installing manually
  
### v2.3 - December 9, 2025

- **Changed:** Auto-mount unencrypted disks as read-only before prompting user
- Updated dialog options: "Keep Read-Only", "Eject", "Encrypt"
- Improved user workflow with safer default (read-only mount)
- Scans for Internal SD card slot volumes

### v2.2 - December 4, 2025
- Fixed read-only mount re-prompt issue
- Volumes mounted as read-only are now skipped during scanning
- Unmounted volumes are also skipped
- Prevents duplicate prompts when new volumes appear

### v2.1 - December 3, 2025
- Enhanced with comprehensive logging
- Added dry-run mode
- Added command-line arguments
- Improved macOS 15+ compatibility

### v2.0 - December 3, 2025
- Multi-volume support
- Two-phase processing (scan then encrypt)
- Volume name display
- Encryption summary dialog

