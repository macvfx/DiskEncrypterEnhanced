# DiskEncryption 2.0 "Enhanced"

- **Version:** 2.4.11 (test build, not released)
- **Date:** December 2, 2026
- **Compatibility:** macOS 15+ (Sequoia) and macOS 26+

## What's New in 2.4.11
- **FIXED:** Encrypting a disk showed up to three windows with countdown bars ("Encrypting…", "Encryption Complete", "Encryption Summary"). The bars were timers, not progress, and the first window often stayed open because the wrong process was stopped. "Encryption Complete" also said the disk was encrypted when encryption had only started. There is now one notice, "Encryption started", and the summary appears only when more than one disk was encrypted.
- **ADDED:** HFS+ disks show a "Converting to APFS" window with a moving bar while conversion runs, which can take minutes. It closes when conversion ends.
- **FIXED:** While a disk was briefly writable during encryption, the protection pass that the remount triggered could make it read-only again mid-step. The disk is now marked while it is being encrypted and the protection pass leaves it alone.
- **FIXED:** If encryption or conversion failed, the disk was left writable. It is now made read-only again.
- **CHANGED:** Short messages (hint not saved, passwords didn't match, encryption started or failed, disk unmounted) are compact windows with a heading. Queued dialogs say how many more disks are waiting.
- **CHANGED:** A protection pass scans again only when a new volume appeared while it ran, not after its own remounts.
- **REMOVED:** The old erase-capable v2.3 script (`DiskEncrypter_Enhanced.sh`) and the manual installer (`install_launchdaemon.sh`, `com.custom.diskencrypter.volumewatcher.plist`). They installed outdated code with known security issues. Use the installer package, which also removes the old manual install's LaunchDaemon.
- **REMOVED:** The `titleProgress`, `subTitleProgress` and `mainButtonLabelProgress` settings, used only by the removed progress window. New settings: `encryptionStartedMessage`, `encryptionFailedMessage`, `conversionWorkingMessage`, `conversionFailedMessage`, `workingButtonLabel`. Messages can contain `{name}`, replaced with the disk's name.

## What's New in 2.4.10
- **FIXED:** In 2.4.9 the dialog process never started when the script ran as a LaunchDaemon, so disks were made read-only but no dialog appeared. It was started with `nohup`, which in a system daemon exits with "can't detach from console" without running anything. It is now started as a plain background process.

## What's New in 2.4.9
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

## What's New in 2.4.8
- **FIXED:** The sidebar text in the exFAT/FAT/NTFS dialog was cut off mid-warning, because the sidebar does not scroll. The dialog is now 700×600 and the text is shorter.
- **CHANGED:** The same sidebar now says not to erase or encrypt camera cards, and to keep them read-only. The encryption steps are marked as for external drives only.
- **CHANGED:** All three disk dialogs (APFS, HFS+ and ExFAT/FAT/NTFS) share one layout: the disk on one line, a heading, then a short list explaining each button. The APFS and HFS+ dialogs open at 820×720 so their text no longer scrolls above the password fields. The default `subTitlePassword`, `subTitleConversion` and `subTitleNonEncryptable` texts changed; Macs that set them in managed preferences keep their own text.
- **ADDED:** If a disk could not be made read-only, its dialog says so ("Could not make this disk read-only") instead of claiming it is protected, and the dialog is never hidden by the cooldown. New settings: `headingReadOnly`, `headingReadOnlyFailed`, `noteReadOnlyFailed`.
- **FIXED:** The default dialog icon (`FileVaultIcon.icns`) no longer exists on current macOS, so swiftDialog showed a generic speech bubble. The default is now Apple's external drive icon, and the ExFAT/FAT/NTFS dialog shows an SD card symbol (new setting `iconPathNonEncryptable`). If a configured icon file is missing, a built-in disk symbol is used instead. Managed preferences that still name `FileVaultIcon.icns` get the fallback.
- **CHANGED:** In the ExFAT/FAT/NTFS (camera card) dialog, **Keep Read-Only** is now the default blue button, so Return keeps the card read-only. **Eject** is the secondary button. The `secondaryButtonLabelNonEncryptable` and `exitButtonLabelNonEncryptable` settings still set the Keep Read-Only and Eject labels.

## What's New in 2.4.7
- **SECURITY:** Hardened how enforcement keeps its own state and handles helper files. Upgrading from 2.4.6 is recommended.
- **FIXED:** A volume is always made read-only before any "recently handled" check; that check now only avoids showing the same dialog twice.
- **FIXED:** Read-only enforcement unmounts only the affected volume, checks each step and confirms the volume really is read-only. Failures are recorded in `/var/db/DiskEncrypter/last-enforcement-failure.txt`.
- **FIXED:** Enforcement now runs when nobody is logged in (login window, startup, after logout). Dialogs wait until the disk is next connected with someone logged in.
- **FIXED:** A password containing " : " was shortened before encryption, so the disk could end up with a different password than the one typed. Passwords are now read from swiftDialog's JSON output, with a confirmation field.
- **CHANGED:** `downloadSwiftDialog` now defaults to `no`; deploy swiftDialog with your MDM. The download fallback, if enabled, uses a private temporary folder and checks every step.
- **FIXED:** The installer stops and removes the older `com.custom.diskencrypter.volumewatcher` job, clears a disabled override, and only reports success after confirming the daemon is running the installed script.
- **FIXED:** Upgrades could fail with "Bootstrap failed: 5" because the new daemon was started before launchd had finished removing the old one. The installer now waits for the old job to go and retries the start for up to 10 seconds.

## What's New in 2.4.6
- Adds fail-closed, time-limited UUID exceptions created by Disk Encrypter Access.
- Keeps the global DiskEncrypter LaunchDaemon loaded while allowing one approved volume.
- Accepts only root-owned mode `600` state with an active status and future expiry.
- Ships as Munki-upgradable package receipt `com.custom.diskencrypter` version `2.4.6`.

## What's New in 2.4.5
- **FIXED:** Password hints can now have spaces when encrypting
- Fixed it twice. Should really work now. Default Managed Pref was blocking.
  
## What's New in 2.4.4
- **FIXED:** Passwords can now have spaces when encrypting
- Fixed a typo in the error dialog
- Fixed the highlighted text in the installer packge install flow

  *KNOWN ISSUES:*
- If HFS formatted volume has a MBR pation scheme then conversion to APFS will fail. You will need to erase the drive
 
## What's New in 2.4.3
- **CHANGED:** Safer option. It does not offer to erase non-encryptable disks , only mount read only or eject
- Instructions in dialog to erase disks after backin up data
- Re-name script from "DiskEncrypter_Enhanced-NO-ERASE.sh" to "DiskEncrypter_Enhanced.sh" to use if installing manually

  *KNOWN ISSUES:*
- If HFS formatted volume has a MBR pation scheme then conversion to APFS will fail. You will need to erase the drive
- Password can't have spaces when encrypting. 
  
## What's New in v2.3

- **Changed:** Auto-mount unencrypted disks as read-only before prompting user
- Use "DiskEncrypter_Enhanced.sh" v.2.3 to if installing manually for the "EraseEncrypt" option (that script and the manual installer were removed in 2.4.11)
- Updated dialog options: "Keep Read-Only", "Eject", "Encrypt"
- Improved user workflow with safer default (read-only mount)
- Scans for Internal SD card slot volumes
  
## What's New in v2.2

- **Fixed:** Read-only mount re-prompt issue - volumes mounted as read-only or unmounted are now automatically skipped during scanning, preventing repeated prompts when new volumes appear

## Repository Contents

```
DiskEncrypterEnhanced/
├── DiskEncrypter_Enhanced-NO-ERASE.sh     # Enforcement script (installed as DiskEncrypter_Enhanced.sh)
├── com.custom.diskencrypter.plist         # Example managed-preferences settings
├── packaging/                             # Installer package: LaunchDaemon, pre/postinstall, build script
├── tests/                                 # Shell tests (run: /bin/bash tests/test-enforcement-state.sh)
├── inventory/                             # Read-only SimpleMDM checks (start with check-enforcement-status.sh)
├── docs/                                  # Design notes (native migration options)
├── uninstall_launchdaemon.sh              # Removes the daemon, script and receipt
├── RELEASE-NOTES-2.4.11.md                # Notes for the current release
└── Disk Encrypter Access/                 # Optional exception app and helper
```

The old erase-capable v2.3 script (`DiskEncrypter_Enhanced.sh`) and the manual installer (`install_launchdaemon.sh` with `com.custom.diskencrypter.volumewatcher.plist`) were removed in 2.4.11. They installed outdated code with known security issues. Install with the package instead; it also removes the old manual install's LaunchDaemon if it finds one.

The repository also includes [Disk Encrypter Access](Disk%20Encrypter%20Access/README.md), a SwiftUI administrator tool for one-volume, audited, time-limited writing exceptions. Its signed privileged-helper workflow is separate from the shell-only installation steps below.

## Release tracks

DiskEncrypter and Disk Encrypter Access share the protected exception-state contract, but they are versioned and released independently:

| Component | Release tags | Current release | Purpose |
|---|---|---|---|
| DiskEncrypter installer | `2.4.6`, `2.4.11`, … | [`2.4.11`](https://github.com/macvfx/DiskEncrypterEnhanced/releases/tag/2.4.11) | Installs the enforcement script and LaunchDaemon. |
| Disk Encrypter Access | `access-v0.1.0`, `access-v0.1.1`, … | `access-v0.1.0` | Optional signed macOS app for one audited, time-limited, UUID-specific write exception. |

Install DiskEncrypter before using the Access app. The Access app does not replace or globally unload the enforcement daemon.

## Quick Start Installation

Install with the installer package from [Releases](https://github.com/macvfx/DiskEncrypterEnhanced/releases). It installs LaunchDaemon `com.custom.diskencrypter` (`/Library/LaunchDaemons/com.custom.diskencrypter.plist`).

Macs set up with the old manual installer have LaunchDaemon `com.custom.diskencrypter.volumewatcher` instead. The package stops and removes that job when it installs. To see which a Mac has:

```bash
ls /Library/LaunchDaemons/ | grep diskencrypter
```

### 1. Settings (optional)

Deploy settings as a configuration profile for the preference domain `com.custom.diskencrypter`; `com.custom.diskencrypter.plist` in this repository is an example. Without a profile the built-in defaults are used. Deploy swiftDialog with your MDM as well: automatic download is off by default.

### 2. Install the package

Check the package's SHA-256 against the release notes, then install it with your MDM (Munki, SimpleMDM) or locally:

```bash
sudo installer -pkg DiskEncrypter_Enhanced_v2.4.11.pkg -target /
```

The package installs the script and LaunchDaemon, removes an old manual install's job, clears a disabled override, starts the daemon and confirms it is running the installed script. It defers while a Disk Encrypter Access exception is active.

### 3. Verify Installation

```bash
sudo launchctl list | grep diskencrypter
```

You should see `com.custom.diskencrypter`. If you see `com.custom.diskencrypter.volumewatcher`, the Mac still has the old manual install; install the package to replace it. Use `sudo` — without it, `launchctl list` doesn't show system daemons.

### 4. Monitor Logs

```bash
# View main log
tail -f /var/log/diskencrypter.log

# View error log
tail -f /var/log/diskencrypter_error.log
```

## Key Features

### Safer Handling of Unencrypted Volumes ###
- in v.2.4.2 and above there is no erase option (NO_ERASE version of the script)
- instructions for erasing after backups only
  
### Automatic Encryption Enforcement
- Automatically detects unencrypted external drives and mounts as read-only **(v.2.3)**
- Prompts users to encrypt, eject or keep mounted as read-only **(Encrypt and erase option only in v.2.3)**
- Supports APFS, HFS+, ExFAT/FAT/NTFS volumes

### Smart Volume Handling (v2.2)
- **Skips read-only volumes** - won't re-prompt for volumes already mounted read-only
- **Skips unmounted volumes** - ignores volumes that aren't currently mounted
- **Prevents duplicate prompts** - when new volumes appear, previously handled volumes are automatically skipped

### User Options
1. **Encrypt** - Convert and encrypt the volume with user-provided password (**Note:** in v2.3 exFAT, FAT and NTFS volumes will be erased. Make sure your data is backed up if you choose this option)
2. **Keep Read-Only** - Keep the volume in read-only mode (all un-encrypted volumes are automatically re-mounted as read-only)
3. **Eject** - Unmount and eject the volume

### Advanced Features
- Dry-run mode for testing
- Configurable log levels (0-3)
- AC power requirement for encryption
- SwiftDialog integration for user notifications
- Multi-volume summary
- Automatic log rotation

## Configuration

Edit `/Library/Managed Preferences/com.custom.diskencrypter.plist` to customize:

### Key Settings

```xml
<!-- Enable dry-run mode (no actual operations) -->
<key>dryRun</key>
<string>no</string>

<!-- Log level: 0=minimal, 1=normal, 2=verbose, 3=debug -->
<key>logLevel</key>
<integer>1</integer>

<!-- Enable user notifications -->
<key>notifyUser</key>
<string>yes</string>

<!-- Password requirements -->
<key>passwordRegex</key>
<string>^[^\s]{4,}$</string>
```

## Command Line Usage

The script can also be run manually with options:

```bash
# Test without making changes
sudo /Library/Application\ Support/Custom/DiskEncrypter_Enhanced.sh --dry-run

# Run with verbose logging
sudo /Library/Application\ Support/Custom/DiskEncrypter_Enhanced.sh --log-level 2

# Combine options
sudo /Library/Application\ Support/Custom/DiskEncrypter_Enhanced.sh --dry-run --log-level 3
```

### Options

- `-d, --dry-run` - Test mode (no actual disk operations)
- `-l, --log-level LEVEL` - Set log level (0-3)
- `-h, --help` - Show help message

## Uninstallation

```bash
sudo bash uninstall_launchdaemon.sh
```

Works for both the installer package and the old manual install. This will:
- Unload the LaunchDaemon (either label) and clear any disabled flag
- Remove the LaunchDaemon plist(s), the installed script and the package receipt
- Archive log files to `~/diskencrypter_logs_<timestamp>/`

Settings in `/Library/Managed Preferences/` are left in place, since they may be managed by MDM.

## Troubleshooting

### Check if daemon is running
```bash
sudo launchctl list | grep diskencrypter
```

### Manual daemon control

These use the installer package label, `com.custom.diskencrypter`. For the old manual install, use `com.custom.diskencrypter.volumewatcher` and its plist instead.

```bash
# Status ("Could not find service" = not loaded)
sudo launchctl print system/com.custom.diskencrypter

# Stop for the current boot session
sudo launchctl bootout system/com.custom.diskencrypter

# Keep stopped across reboots (not needed for a short writing exception)
sudo launchctl disable system/com.custom.diskencrypter

# Re-enable after a persistent disable, then start
sudo launchctl enable system/com.custom.diskencrypter
sudo launchctl bootstrap system /Library/LaunchDaemons/com.custom.diskencrypter.plist
```

Starting the daemon runs the script immediately (`RunAtLoad`) against every mounted volume — eject any drive you don't want it to act on first.

### Temporarily write to an unencrypted disk

Use this procedure only for a deliberate, short-lived exception. Stopping the daemon does **not** change a disk that DiskEncrypter has already mounted read-only; the volume must be unmounted and mounted again after the daemon is confirmed stopped.

First, identify the volume and its parent physical disk. Replace the fictional identifiers below with the values shown by `diskutil list external physical`:

```bash
diskutil list external physical
VOLUME_ID="diskXsY"
PHYSICAL_DISK="diskX"
```

Stop the installer-package daemon and confirm it is no longer loaded:

```bash
sudo launchctl bootout system/com.custom.diskencrypter
sudo launchctl print system/com.custom.diskencrypter
```

The second command should report `Could not find service`. If it still prints service details, **stop here**; do not remount the unencrypted volume while DiskEncrypter remains active.

Remount only the intended volume and verify that it is writable:

```bash
diskutil unmount "$VOLUME_ID"
diskutil mount "$VOLUME_ID"
diskutil info "$VOLUME_ID" | grep -E "Media Read-Only|Volume Read-Only"
```

Both read-only fields should report `No`. If either reports `Yes`, do not write to the disk until the cause is understood. A hardware write-protect switch, unsupported filesystem, damaged filesystem, or another policy can also make a volume read-only.

When the write is complete, eject the physical disk **before** restarting DiskEncrypter:

```bash
diskutil eject "$PHYSICAL_DISK"
sudo launchctl bootstrap system /Library/LaunchDaemons/com.custom.diskencrypter.plist
sudo launchctl print system/com.custom.diskencrypter
```

The final command should print the loaded service. Because the plist uses `RunAtLoad`, restarting DiskEncrypter immediately scans all mounted volumes.

For a Mac still on the old manual install (removed in 2.4.11), substitute these values throughout the stop, status and start commands, or better, install the package:

| Setting | Installer package | Old manual install |
|---|---|---|
| LaunchDaemon label | `com.custom.diskencrypter` | `com.custom.diskencrypter.volumewatcher` |
| LaunchDaemon plist | `/Library/LaunchDaemons/com.custom.diskencrypter.plist` | `/Library/LaunchDaemons/com.custom.diskencrypter.volumewatcher.plist` |

`launchctl bootout` is the appropriate temporary control: the plist remains installed and will load again after `bootstrap` or the next reboot. Avoid `launchctl disable` for a short exception because its disabled state persists across reboots.

### Check logs
```bash
# Main log
cat /var/log/diskencrypter.log

# Error log
cat /var/log/diskencrypter_error.log

# System log
log show --predicate 'process == "DiskEncrypter"' --last 1h
```

### Test manually
```bash
# Dry-run mode to test without changes
sudo /Library/Application\ Support/Custom/DiskEncrypter_Enhanced.sh --dry-run --log-level 3
```

## File Locations

| Component | Location |
|-----------|----------|
| Script | `/Library/Application Support/Custom/DiskEncrypter_Enhanced.sh` |
| LaunchDaemon (installer package) | `/Library/LaunchDaemons/com.custom.diskencrypter.plist` |
| LaunchDaemon (old manual install, removed in 2.4.11) | `/Library/LaunchDaemons/com.custom.diskencrypter.volumewatcher.plist` |
| Settings | `/Library/Managed Preferences/com.custom.diskencrypter.plist` |
| Main Log | `/var/log/diskencrypter.log` |
| Error Log | `/var/log/diskencrypter_error.log` |
| Log Archives | `/var/log/diskencrypter_archives/` |

## Requirements

- macOS 15+ (Sequoia) or macOS 26+
- Full Disk Access permission
- Root/administrator privileges
- AC power for encryption operations
- swiftDialog, deployed by your MDM (automatic download is off by default)

## Version History

### v2.4.11 - December 2, 2026 (test build)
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

### Unreleased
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

## Support

For issues or questions, check the logs first:
```bash
tail -100 /var/log/diskencrypter.log
tail -100 /var/log/diskencrypter_error.log
```

## License

© 2022 Thijs Xhaflaire

## Credits

Created by: Thijs Xhaflaire in 2022
Enhanced: December 2025
