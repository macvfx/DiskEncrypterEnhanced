# Disk Encrypter Access

Disk Encrypter Access is a small SwiftUI macOS administrator tool for granting one audited, time-limited writing exception to one unencrypted external volume. DiskEncrypter remains active for every other disk.

## Current implementation

- Discovers mounted unencrypted external volumes using structured `diskutil` property lists.
- Identifies an exception target by stable Volume UUID rather than a changing BSD disk identifier.
- Requires a local administrator account, one selected disk, an approved duration, and a written reason.
- Bundles a root LaunchDaemon registered through `SMAppService.daemon`.
- Accepts XPC clients only when the running app has the expected bundle identifier, a valid signature, and the same Team ID as the helper.
- Stores active state at `/var/db/DiskEncrypter/active-exception.plist` with root ownership and mode `0600`.
- Appends JSONL audit events to `/Library/Logs/DiskEncrypter/exceptions.jsonl` with root ownership and mode `0600`.
- Presents protected audit events as grouped exceptions in an administrator-only **Exception History** window without weakening log permissions.
- Restores read-only protection at expiry, early revocation, or a failed start. A busy disk becomes visibly `expirationPending`; the helper never force-unmounts it and uses bounded rapid retries followed by five-minute retry intervals. An early end is retried right away, not at the original expiry (0.2.0).
- Reconciles persisted state after helper restart, app exit, sleep/wake, or reboot.
- Includes standard macOS About and Help windows describing current controls, safety behavior, history, and troubleshooting.

The existing DiskEncrypter scripts consult the protected state and skip enforcement only when the mounted volume UUID matches an unexpired `activating` or `active` exception that expires no more than 61 minutes from now (the longest exception plus a minute).

## Releases

Disk Encrypter Access has its own release track inside the DiskEncrypter Enhanced repository. App tags use `access-v<version>` so they remain distinct from DiskEncrypter installer tags.

The current app release is `access-v0.2.3` (build 19). The helper no longer follows a link or uses a folder it does not own when writing the exception history; see `RELEASE-NOTES-0.2.3.md`. 0.2.2 made the volume list update by itself when a disk is mounted or ejected and when an exception ends. 0.2.1 fixed an update that could leave the helper unregistered until the app was reopened, and added **Help > Export Diagnostics…**. 0.2.0 made the helper keep responsibility for restoring protection after a failed start, a busy early end or an app update. 0.1.7 kept the helper up to date after the app is replaced, and added time limits. 0.1.1 added cards in built-in SD card slots. Its DMG contains the optional app and bundled privileged helper; it does not install the main DiskEncrypter enforcement package. Install the current supported DiskEncrypter enforcement package (2.4.13) first. See the repository security policy for supported versions.

## Build and test

Generate the Xcode project after editing `project.yml`:

```bash
xcodegen generate
```

Run tests with an isolated DerivedData directory:

```bash
xcodebuild \
  -project DiskEncrypterAccess.xcodeproj \
  -scheme "Disk Encrypter Access" \
  -configuration Debug \
  -derivedDataPath Build \
  test CODE_SIGNING_ALLOWED=NO
```

The tests use fictional volume identities and a fake disk controller. They do not modify launchd or a real disk.

## Signed helper requirement

`SMAppService` requires a properly code-signed app, and a LaunchDaemon distributed this way must be notarized. Install the signed app in `/Applications`, select **Register Privileged Helper**, then approve it in **System Settings > General > Login Items & Extensions** if macOS requests approval.

An ad-hoc or unsigned development build can compile and run the non-privileged interface, but it is not accepted as live helper-registration proof. Live acceptance must separately verify registration, administrator rejection/approval, XPC caller validation, one disposable external volume, expiry, busy-volume recovery, sleep/wake, reboot, and audit ownership/content.

Use [Docs/TESTING.md](Docs/TESTING.md) for the two-Mac signed-build acceptance checklist, evidence requirements, and failure recovery procedure.

Security issues involving helper authorization, protected audit storage, exception expiry, or disk mutation should be reported privately according to the repository [security policy](../SECURITY.md).

## Troubleshooting

**After updating the app, requests fail or stick at "Enabling access".** macOS keeps running the helper registered by the previous copy of the app until the helper is registered again. A plain helper restart is not enough. From 0.1.7 the app registers the helper again by itself when a new build opens, and when the helper is older or doesn't answer; the helper also restarts itself when an update replaces it. From 0.2.0 it waits while the helper owns an exception (see below). From 0.2.1 it skips registering again when the running helper already has the new build, and after registering it waits up to about 30 seconds for the helper to answer, registering once more if macOS dropped it. The window's footer shows both versions, for example `App 0.2.1 (17) · Helper 0.2.1 (17)`, or `Helper not reachable`. If it doesn't answer, click **Reset Helper**.

If the versions still differ, the footer still says `Helper not reachable`, or you're on 0.1.1 or earlier: open **System Settings > General > Login Items & Extensions**, turn **Disk Encrypter Access** off and on under **Allow in the Background**, then reopen the app.

**The footer stays at `Checking helper…` or shows `Helper not reachable`.** Check whether launchd can start the helper:

```bash
sudo launchctl print system/com.macvfx.DiskEncrypterAccess.Helper | grep -E "state|program"
```

`job state = spawn failed` means launchd can't start the helper. Click **Reset Helper** in the window first. If that doesn't help, remove launchd's job and register again:

```bash
sudo launchctl bootout system/com.macvfx.DiskEncrypterAccess.Helper
```

Then turn **Disk Encrypter Access** off and on under **Allow in the Background**, open the app and click **Register Privileged Helper** if it shows. The log tells you which case you're in: `Could not find and/or execute program` or `BTM record not found` means launchd's job is stale (fixed by the steps above); a launch-constraint error means the helper's signing identity changed, which the 0.1.2 and 0.1.3 test builds did.

**Why did the helper refuse the connection?** The helper logs every refusal with its reason. From 0.2.1 the app logs its own decisions too (registering, skipping, waiting), under the same subsystem prefix:

```bash
log show --last 30m --predicate 'subsystem BEGINSWITH "com.macvfx.DiskEncrypterAccess"' --info
```

**Sending a report.** From 0.2.1, **Help > Export Diagnostics…** saves a text file with the app and helper versions, the registration state, launchd's view of the helper, the last 2 hours of app, helper and launchd log lines about it, and the last 60 lines of the DiskEncrypter log. It holds no exception reasons, but log lines can name disks and accounts, so read it before sending it on.

**After updating the app, the window says "A disk exception still uses the current helper".** From 0.2.0 the app never replaces a helper that owns an exception: that helper is the one that will make the disk read-only again. It updates by itself after the exception ends. To update sooner, click **End Now**.

**The window shows "Last known state" under an exception.** The helper's registration changed (for example it needs approval again), so the app can't confirm the exception. It keeps showing it, because the disk may still be writable. Once the helper answers again the note goes away.

**The window says the helper could not save its state.** The helper could not write `/var/db/DiskEncrypter/active-exception.plist`. It keeps restoring protection from memory and refuses new exceptions until saving works. This memory copy does not survive a restart; DiskEncrypter's own enforcement makes the disk read-only then, because the saved record is not active.

**A request fails with "did not answer within … seconds".** From 0.1.7, every `diskutil` step has a 60-second limit and every request to the helper has a limit too, so a busy disk ends in an error instead of a frozen window. Eject the disk, reconnect it and try again.

## Future SimpleMDM reporting

The protected local audit log is canonical. A future adapter can publish a sanitized current-state or last-event value to a SimpleMDM custom attribute without embedding an API credential in the user-facing app. Sending the operator-entered reason must be separately configurable because it may contain private information.
