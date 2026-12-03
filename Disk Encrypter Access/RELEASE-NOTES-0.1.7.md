# Disk Encrypter Access 0.1.7 (build 15)

This release keeps the privileged helper up to date when the app is replaced, and stops a busy disk from freezing the window. It replaces 0.1.2 to 0.1.6, test builds that were never published: after an update, macOS could not start their helper until it was registered again by hand.

## Fixes

- **launchd kept a stale job for the helper after an update** (found testing 0.1.4). Replacing the app doesn't update launchd's job: it kept pointing at the previous copy, and after several updates at a background-item record macOS had deleted. `launchctl print` then shows `job state = spawn failed`, and the log shows `Could not find and/or execute program` or `BTM record not found`. Turning **Allow in the Background** off and on updated the background-item record but not launchd's job. The app now remembers which build registered the helper; when a different build opens and the helper is registered, it unregisters and registers the helper once, which replaces the job. It waits for macOS to finish removing the old job before registering, then checks that the registration took and tries again up to three times.
- **After an update, the helper had to be registered again by hand** (found testing 0.1.5 and 0.1.6). Installing a new build makes macOS mark the helper "not registered" before the new copy even opens, so the window showed **Register Privileged Helper**. When this Mac registered the helper before, from a different build, and the user is an administrator, the app now registers it again by itself. A first install still shows the Register button, so the first registration stays a deliberate administrator action; macOS still asks for approval if it wants to.
- **A status request that timed out never triggered recovery.** When launchd can't start the helper, requests wait for the 2-minute limit. A timeout while no change is running now counts as "helper not answering", so the app registers the helper again once.
- **The window offered Register Helper at launch, then took it away.** The window assumed the helper was not installed until the first disk scan finished. It now starts with `Checking helper…`, shows the helper's registration as soon as macOS answers, and enables **Start Timed Exception** only after the helper itself has answered.
- **macOS would not start the updated helper** (found testing 0.1.2 and 0.1.3). Those builds embedded an Info.plist in the helper so it could report its version, and that changed the helper's signing identifier from `com.macvfx.DiskEncrypterAccess` to `com.macvfx.DiskEncrypterAccess.Helper`. launchd keeps the launch requirement recorded when the helper was first registered, so it refused to start the new helper (`launchctl print` shows `spawn failed` and `needs LWCR update`), and turning **Allow in the Background** off and on did not fix it. The helper is again signed as `com.macvfx.DiskEncrypterAccess`, as in 0.1.0 and 0.1.1, and reads its version from the app it was started from.
- **After an update, the old helper kept running.** Replacing the app does not make macOS run the new helper; it keeps the one registered by the previous copy. After updating to 0.1.1, the 0.1.0 helper rejected cards in built-in SD slots ("disconnected or its stable identity changed"), and requests could stick at "Enabling access". Now:
  - the helper notices when an update replaces its file and restarts itself between requests, so macOS starts the new one;
  - the helper reports its version, and when it is older than the app and no exception is active, the app registers it again;
  - when the helper refuses or drops the connection, the app registers it again once and retries.

  This is what turning **Allow in the Background** off and on in System Settings did by hand. If it doesn't work, the window says what to do.
- **The helper could reject the app after an update** (found testing 0.1.2). The helper looked up its own signature for every connection. Once an update had replaced its file, that lookup failed and every request was refused with "The privileged helper is not running or the connection was interrupted". The helper now reads its Team ID once at start-up, and XPC checks the app against a fixed signing rule (app identifier, Apple-issued certificate, same team) on every message. The check uses the connection itself rather than a process ID that could be reused, which also closes the caller signature check review item.
- **No reason was logged when the helper refused a connection.** Every refusal is now logged with its reason under the helper's subsystem `com.macvfx.DiskEncrypterAccess.Helper`.
- **No time limits (review item SEC-09).** Each `diskutil` command the app or helper runs now has a 60-second limit, and requests to the helper have limits too: 2 minutes for status, 5 minutes for starting or ending an exception. Command output is read while the command runs, so a command with a lot of output can't stall. A hung step now ends with a clear error.

## Changes

- **Reset Helper** button (orange): appears when the helper is registered but doesn't answer within 15 seconds, or after a request fails. It unregisters and registers the helper again, which does what `launchctl bootout` and the **Allow in the Background** toggle did by hand.
- The window footer shows the app and helper versions, for example `App 0.1.7 (15) · Helper 0.1.7 (15)`. Until the helper first answers it shows `Checking helper…`, and `Helper not reachable` when the helper refuses, drops or does not answer a request.
- The README has a Troubleshooting section.

## Notes

- Updating from 0.1.0, 0.1.1 or the 0.1.2–0.1.6 test builds: the app registers the helper again by itself on first launch if this Mac registered it before; otherwise click **Register Privileged Helper** once. macOS may ask for approval again. If the footer still shows `Helper not reachable`, click **Reset Helper**.
- Active exceptions survive a helper restart: the helper reloads them from its protected store when it starts.
- The other open review items for the helper (recovery after a failed start, early end retries) are planned for 0.2.0.
- Use with DiskEncrypter 2.4.12 or later. macOS 14 or later.
