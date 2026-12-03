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
- Restores read-only protection at expiry or early revocation. A busy disk becomes visibly `expirationPending`; the helper never force-unmounts it and uses bounded rapid retries followed by five-minute retry intervals.
- Reconciles persisted state after helper restart, app exit, sleep/wake, or reboot.
- Includes standard macOS About and Help windows describing current controls, safety behavior, history, and troubleshooting.

The existing DiskEncrypter scripts consult the protected state and skip enforcement only when the mounted volume UUID matches an unexpired `activating` or `active` exception.

## Releases

Disk Encrypter Access has its own release track inside the DiskEncrypter Enhanced repository. App tags use `access-v<version>` so they remain distinct from DiskEncrypter installer tags.

The current app release is `access-v0.1.6` (build 14). It keeps the privileged helper up to date after the app is replaced, and adds time limits; see `RELEASE-NOTES-0.1.6.md`. 0.1.1 added cards in built-in SD card slots. Its DMG contains the optional app and bundled privileged helper; it does not install the main DiskEncrypter enforcement package. Install DiskEncrypter 2.4.6 or later first; 2.4.11 or later is recommended, because it fixes security issues in 2.4.6.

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

**After updating the app, requests fail or stick at "Enabling access".** macOS keeps running the helper registered by the previous copy of the app until the helper is registered again. A plain helper restart is not enough. From 0.1.6 the app registers the helper again by itself when a new build opens, and when the helper is older or doesn't answer; the helper also restarts itself when an update replaces it. The window's footer shows both versions, for example `App 0.1.6 (14) · Helper 0.1.6 (14)`, or `Helper not reachable`. If it doesn't answer, click **Reset Helper**.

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

**Why did the helper refuse the connection?** The helper logs every refusal with its reason:

```bash
log show --last 30m --predicate 'subsystem == "com.macvfx.DiskEncrypterAccess.Helper"' --info
```

**A request fails with "did not answer within … seconds".** From 0.1.6, every `diskutil` step has a 60-second limit and every request to the helper has a limit too, so a busy disk ends in an error instead of a frozen window. Eject the disk, reconnect it and try again.

## Future SimpleMDM reporting

The protected local audit log is canonical. A future adapter can publish a sanitized current-state or last-event value to a SimpleMDM custom attribute without embedding an API credential in the user-facing app. Sending the operator-entered reason must be separately configurable because it may contain private information.
