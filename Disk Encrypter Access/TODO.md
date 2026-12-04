# Disk Encrypter Access — TODO

## Volume list does not refresh automatically

The volume list changed only when the user clicked **Refresh**. A volume that
was attached, ejected or remounted did not show up (or disappear) until then,
and the end of an exception (expired or revoked) could leave the list stale.

**Status:** code changes on branch `claude/laughing-tesla-uv37hn`, not yet
built or tested on a Mac. Build, run the unit tests, then run
`Docs/TESTING.md` section 14.

### Done in the branch

- [x] `App/VolumeChangeMonitor.swift` (new, added to the Xcode project):
  watches `NSWorkspace` `didMount`, `didUnmount`, `didRenameVolume`,
  `didWake`, and `NSApplication.didBecomeActive`. One instance for the app,
  started from `ContentView`.
- [x] `AccessModel.rescanVolumes()`: disk scan only, no helper calls. One scan
  at a time; a request during a scan runs one more scan after it.
- [x] `AccessModel.scheduleVolumeRescan()`: events within 0.75 s make one scan
  (camera cards and multi-partition disks mount several volumes in a row).
- [x] `AccessModel.volumeDidUnmount(mountPoint:)`: removes the volume at once,
  clears the selection, then rescans. If it held the active exception, asks
  the helper at once.
- [x] Exception end detected by request ID (`setActiveException`), used by
  every path that changes the exception (poll, start, revoke, launch). Sees an
  end even if a poll was missed and a new exception already replaced it. Scans
  at once and again 3 s later, after the read-only remount settles.
- [x] Helper poll every 2 s around expiry (from 3 s before), 5 s otherwise.
- [x] Active exception card says when its volume is no longer mounted. The
  helper keeps the exception until it ends and records the volume as
  disconnected (unchanged helper behaviour).
- [x] History window reloads when an exception ends (`exceptionEndCount`).
- [x] Unit tests: `VolumeRefreshTests` in `Tests/DiskEncrypterAccessTests.swift`.
- [x] Manual checks: `Docs/TESTING.md` section 14.

### To do on the Mac

- [ ] Build in Xcode; fix any compiler warnings in `VolumeChangeMonitor`
  (Swift 5 mode; `MainActor.assumeIsolated` needs macOS 14, the deployment
  target).
- [ ] Run unit tests (both targets).
- [ ] Run `Docs/TESTING.md` section 14.
- [ ] Check: a remount by the helper (start or end of an exception) sends
  unmount then mount. The list may drop the volume for a moment and the
  selection may clear. Decide if that is acceptable.
- [ ] Bump `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml`
  and the Xcode project, add release notes and a CHANGELOG entry.

### Later, if needed

- [ ] DiskArbitration (`DARegisterDiskDescriptionChangedCallback` with
  `kDADiskDescriptionVolumeWritableKey`) to see read-only/writable remounts
  that `NSWorkspace` does not report. Only needed if section 14 steps 5–7
  show a stale **Read-only** badge after the 3 s follow-up scan.
- [ ] Let the helper end an exception early when its volume is ejected, instead
  of keeping it until expiry. A policy change in `Helper/ExceptionManager.swift`
  with audit wording; not part of this fix.
