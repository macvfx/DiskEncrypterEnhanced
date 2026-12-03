# Disk Encrypter Access 0.1.3 (build 11)

This release keeps the privileged helper up to date when the app is replaced, and stops a busy disk from freezing the window. It replaces 0.1.2, a test build that was never published: that build's helper could reject the app after an update.

## Fixes

- **After an update, the old helper kept running.** Replacing the app does not make macOS run the new helper; it keeps the one registered by the previous copy. After updating to 0.1.1, the 0.1.0 helper rejected cards in built-in SD slots ("disconnected or its stable identity changed"), and requests could stick at "Enabling access". Now:
  - the helper notices when an update replaces its file and restarts itself between requests, so macOS starts the new one;
  - the helper reports its version, and when it is older than the app and no exception is active, the app registers it again;
  - when the helper refuses or drops the connection, the app registers it again once and retries.

  This is what turning **Allow in the Background** off and on in System Settings did by hand. If it doesn't work, the window says what to do.
- **The helper rejected the app after an update** (found testing 0.1.2). The helper looked up its own signature for every connection. Once an update had replaced its file, that lookup failed and every request was refused with "The privileged helper is not running or the connection was interrupted". The helper now reads its Team ID once at start-up, and XPC checks the app against a fixed signing rule (app identifier, Apple-issued certificate, same team) on every message. The check uses the connection itself rather than a process ID that could be reused, which also closes the caller signature check review item.
- **No reason was logged when the helper refused a connection.** Every refusal is now logged with its reason under the helper's subsystem `com.macvfx.DiskEncrypterAccess.Helper`.
- **No time limits (review item SEC-09).** Each `diskutil` command the app or helper runs now has a 60-second limit, and requests to the helper have limits too: 2 minutes for status, 5 minutes for starting or ending an exception. Command output is read while the command runs, so a command with a lot of output can't stall. A hung step now ends with a clear error.

## Changes

- The window footer shows the app and helper versions, for example `App 0.1.3 (11) · Helper 0.1.3 (11)`, or `Helper not reachable` when the helper refuses the connection.
- The README has a Troubleshooting section.

## Notes

- Updating from 0.1.0, 0.1.1 or the 0.1.2 test build: the old helper is still running until it is registered again. The app does this by itself on first launch; macOS may ask for approval again. If the footer still shows `Helper not reachable`, turn **Allow in the Background** off and on once.
- Active exceptions survive a helper restart: the helper reloads them from its protected store when it starts.
- The other open review items for the helper (recovery after a failed start, early end retries) are planned for 0.2.0.
- Use with DiskEncrypter 2.4.12 or later. macOS 14 or later.
