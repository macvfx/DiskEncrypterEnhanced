# Disk Encrypter Access — TODO

## Volume list does not refresh automatically

The volume list changes only when the user clicks **Refresh**. A volume that is
attached, ejected or remounted does not show up (or disappear) until then.

### Where it happens now

- `App/ContentView.swift`: `.task { await model.refreshVolumes() }` runs one
  scan at launch. The 5-second loop below it calls only
  `model.refreshHelperState()`, which never rescans disks unless an exception
  just ended.
- `Core/AccessModel.swift` `refreshVolumes()`: the only full rescan
  (`discovery.mountedUnencryptedExternalVolumes()`, which runs `diskutil`).
  Callers: the Refresh button, `startException()` and `revokeException()`.
- `Core/AccessModel.swift` `refreshHelperState()`: rescans only when
  `previous != nil && activeException == nil`. It returns early when
  `snapshotInFlight`, `isRefreshing` or `isResettingHelper` is set, or when the
  helper status is not `.ready`. A missed or failed poll means the list stays
  stale.

### 1. New volume mounted: not shown until Refresh

- [ ] Watch for mounts and rescan. Choose one:
  - `NSWorkspace.shared.notificationCenter`:
    `didMountNotification`, `didUnmountNotification`,
    `didRenameVolumeNotification`. Simple, main-thread, enough for the list.
  - DiskArbitration (`DARegisterDiskAppearedCallback`,
    `DARegisterDiskDisappearedCallback`,
    `DARegisterDiskDescriptionChangedCallback` with
    `kDADiskDescriptionVolumePathKey`) on a `DASession` scheduled on the main
    queue. Also catches disks that appear without mounting and
    read-only/writable remounts.
- [ ] Coalesce events (debounce about 0.5–1 s). A camera card or multi-partition
  disk fires several notifications in a row, and `diskutil` is slow.
- [ ] Avoid overlapping scans: if a scan is running, mark "rescan pending" and run
  once more when it finishes, instead of dropping the event because
  `isRefreshing` is set.
- [ ] Split the disk rescan from `refreshVolumes()` (e.g.
  `rescanVolumes()`), so a mount event does not also re-query helper status and
  re-run `refreshHelperAfterLaunch()`.
- [ ] Keep the selection when the selected volume is still present. Auto-select
  when exactly one volume is listed (current behaviour).

### 2. Volume ejected: still listed

- [ ] Handle `didUnmountNotification` / disk-disappeared: remove the volume from
  `volumes` right away (match on volume UUID / BSD name, `ExternalVolume.id`),
  then rescan to confirm.
- [ ] If the ejected volume was selected, clear `selectedVolumeID`, so the user
  cannot request an exception for a volume that is gone.
- [ ] If the ejected volume holds the **active exception**, refresh helper state
  at once and show that the exception ended (or what the helper reports) rather
  than a countdown for a disk that is no longer attached. Check what the helper
  does in this case (`Helper/ExceptionManager.swift`,
  `Helper/DiskMutationController.swift`): does it end the exception and write
  an audit event when the volume disappears?
- [ ] Ignore `willUnmount` for the list; act on `didUnmount` so a failed eject
  does not hide the volume.

### 3. Exception ended (expired or revoked): list not updated

- [ ] On revoke from the app: `revokeException()` calls `refreshVolumes()`, but
  the helper may still be remounting the volume read-only. Rescan again after
  the remount (mount-change event from item 1/2, or a short delayed second scan).
- [ ] On expiry in the helper: the app relies on the 5-second poll seeing the
  change from active to none. Fix the gaps:
  - When the poll is skipped (`isRefreshing`, `snapshotInFlight`) or fails, the
    transition is lost if the next poll already sees `nil` for `previous`.
    Track the last known request ID instead of `previous` from a single poll.
  - When the countdown in the UI reaches `expiresAt`, trigger an immediate
    `refreshHelperState()` plus a rescan instead of waiting for the next tick.
  - While `helperStatus != .ready` the poll returns early; still rescan disks so
    the list stays right.
- [ ] Revoked from elsewhere (another admin session, helper restart, helper
  update): same path, should rely on the request ID changing, not only on the
  exception becoming `nil`.
- [ ] After any exception end, reload the audit history if the history view is
  open (`loadAuditHistory()`).

### 4. Exception started: volume state

- [ ] After `startException()` the volume is remounted writable. Make sure the
  list shows the new state once the remount finishes (mount-change event), not
  only the scan right after the request.

### 5. App activation

- [ ] Rescan on `NSApplication.didBecomeActiveNotification` (or
  `scenePhase == .active`) as a fallback when notifications were missed while
  the app was in the background or asleep. Also refresh on
  `NSWorkspace.didWakeNotification`.

### Tests

- [ ] Inject a volume-event source into `AccessModel` (protocol with a fake) so
  `Tests/DiskEncrypterAccessTests.swift` can cover: mount adds a volume, unmount
  removes it and clears the selection, burst of events causes one scan,
  exception expiry triggers a rescan, missed poll still detects the end.
- [ ] Manual checks to add to `Docs/TESTING.md`:
  - Insert a USB drive / camera card with the app open: listed within ~2 s.
  - Eject it in Finder: removed within ~2 s; selection cleared.
  - Eject the volume while it has an active exception: card updates, audit
    event recorded.
  - Let an exception expire: list and status update within ~2 s of the expiry.
  - Revoke an exception: volume shows as read-only/protected again after the
    remount.
  - Multi-partition disk and APFS container with several volumes: one rescan,
    all volumes listed.
