# DiskEncrypter Enhanced 2.4.11

This release fixes security issues in 2.4.6 and makes protection independent of the user. Every unencrypted removable disk is made read-only within seconds, whether or not anyone is logged in or answering a dialog. Upgrading from 2.4.6 is recommended. Versions 2.4.7 to 2.4.10 were test builds and were not published; their changes are included here.

## Before you upgrade

- **Deploy swiftDialog with your MDM.** `downloadSwiftDialog` now defaults to `no`. Tested with swiftDialog 3.1.1; dialogs need its `--json` output.
- **End any Disk Encrypter Access exception** first. The installer waits while one is active.
- **The LaunchDaemon changed.** It now sets `AbandonProcessGroup` and runs a protection pass every 15 minutes (`StartInterval` 900). Install the package rather than copying the script, or dialogs will not appear.
- **The default password minimum is now 8 characters**, up from 4. Set `passwordRegex` and `passwordRegexErrorMessage` to choose another rule.

## Security

- Fixed security issues in how 2.4.6 stored its working state and downloaded swiftDialog. State now lives in root-only `/var/db/DiskEncrypter`, and everything read back is validated.
- The encryption password is passed to `diskutil` on standard input, never as a command argument.
- A password containing " : " was shortened before encryption, so the disk could end up with a different password than the one typed. Passwords are now read from swiftDialog's JSON output and must be entered twice.
- A password hint that contains the password is not saved.

## Protection

- A disk is always made read-only first. The "recently handled" check now only avoids showing the same dialog twice, and is keyed by Volume UUID.
- Read-only is confirmed by reading the mount state back. A busy disk is retried for about 30 seconds, and the log names the program holding it. If it still can't be protected, the script tries to eject it, and leaves it unmounted if the read-only mount fails. `forceUnmountOnFailure` (default `no`) allows a forced unmount as a last step. It is off by default because a forced unmount could damage a camera card.
- Protection never waits for a dialog. Disks connected while a dialog is open are protected immediately, and their dialogs are queued and shown one at a time.
- Enforcement runs with nobody logged in: at the login window, at startup and after logout. Dialogs wait until someone logs in.
- Only the affected volume is unmounted, never every volume on the same physical disk.
- A disk whose encryption or conversion fails is made read-only again.

## Dialogs

- One layout for APFS, HFS+ and ExFAT/FAT/NTFS: the disk on one line, a heading, and a short list explaining each button. Dialogs open centred, stay above other windows, and close after 15 minutes (`dialogTimeoutSeconds`) as Keep Read-Only.
- If a disk could not be made read-only, its dialog says so instead of claiming it is protected.
- The camera-card dialog warns not to erase or encrypt camera cards, and Keep Read-Only is its default button.
- Encrypting shows one "Encryption started" notice instead of three countdown windows. HFS+ conversion shows a working window.
- Icons now exist on current macOS: an external drive, and an SD card for ExFAT/FAT/NTFS. A missing icon file falls back to a built-in symbol.

## Installer and logs

- The installer waits for the old daemon to stop, retries the start, removes the legacy `volumewatcher` job, clears a disabled override, and reports success only after confirming the daemon runs the installed script.
- Warnings and errors appear in the main log as well as the error log. Routine "skipping" lines are verbose-only.

## Removed from the repository

The old erase-capable v2.3 script (`DiskEncrypter_Enhanced.sh`) and the manual installer (`install_launchdaemon.sh` with `com.custom.diskencrypter.volumewatcher.plist`). They installed outdated code with known security issues. Install with the package; it removes the old manual install's LaunchDaemon if present. `uninstall_launchdaemon.sh` remains and handles both.

## Settings

New: `forceUnmountOnFailure`, `dialogTimeoutSeconds`, `iconPathNonEncryptable`, `headingReadOnly`, `headingReadOnlyFailed`, `noteReadOnlyFailed`, `disconnectedMessage`, `stillWritableMessage`, `secondTitlePasswordConfirm`, `placeholderPasswordConfirm`, `passwordMismatchMessage`, `hintContainsPasswordMessage`, `encryptionStartedMessage`, `encryptionFailedMessage`, `conversionWorkingMessage`, `conversionFailedMessage`, `workingButtonLabel`. Messages can contain `{name}` for the disk's name.

Removed: `titleProgress`, `subTitleProgress`, `mainButtonLabelProgress`.

Changed defaults: `downloadSwiftDialog` (`no`), `passwordRegex` (8 characters), `iconPath` (external drive icon), and the `subTitlePassword`, `subTitleConversion` and `subTitleNonEncryptable` texts.

## Testing

Tested on a signed install on macOS with real APFS and ExFAT disks:
- read-only enforcement, including a busy disk retried and then protected;
- disks connected while a dialog was open, protected and queued;
- hint refusal;
- encryption, then unlocking with a password containing a space and ":".

61 automated shell tests cover the state files, queue, locks and fail-closed paths.

Package receipt `com.custom.diskencrypter` version `2.4.11`. macOS 15 or later.

SHA-256 for `DiskEncrypter_Enhanced_v2.4.11.pkg`:

`525c10bf48f29a4fb6c4cf908f933719b459df306df3df4dc9581aeab1a11b9c`
