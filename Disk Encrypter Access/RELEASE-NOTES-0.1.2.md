# Disk Encrypter Access 0.1.2 (build 10)

This release keeps the privileged helper up to date when the app is replaced, and stops a busy disk from freezing the window.

## Fixes

- **After an update, the old helper kept running.** Replacing the app does not make macOS run the new helper; it keeps the one registered by the previous copy. After updating to 0.1.1, the 0.1.0 helper rejected cards in built-in SD slots ("disconnected or its stable identity changed"), and requests could stick at "Enabling access". The helper now reports its version. When it is older than the app and no exception is active, the app registers it again, which is what turning **Allow in the Background** off and on in System Settings did by hand. If that doesn't work, the window says what to do.
- **No time limits (review item SEC-09).** Each `diskutil` command the app or helper runs now has a 60-second limit, and requests to the helper have limits too: 2 minutes for status, 5 minutes for starting or ending an exception. Command output is read while the command runs, so a command with a lot of output can't stall. A hung step now ends with a clear error.

## Changes

- The window footer shows the app and helper versions, for example `App 0.1.2 (10) · Helper 0.1.2 (10)`.
- The README has a Troubleshooting section.

## Notes

- Updating from 0.1.0 or 0.1.1: the old helper can't report its version, so the app treats it as outdated and registers the new one on first launch. macOS may ask for approval again.
- The other open review items for the helper (recovery after a failed start, early end retries, caller signature check) are planned for 0.2.0.
- Use with DiskEncrypter 2.4.12 or later. macOS 14 or later.
