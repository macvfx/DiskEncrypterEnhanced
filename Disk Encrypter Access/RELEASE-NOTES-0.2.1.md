# Disk Encrypter Access 0.2.1 (build 17)

This release fixes an app update that could leave the helper unregistered until the app was reopened, and adds a diagnostics report to the Help menu.

## Fixes

- **An update could leave the helper unregistered.** After updating from 0.1.7, the new helper was already running, but the app still registered it again a few minutes later. macOS removed the helper and kept reporting it as registered for several seconds, so the app's register request did nothing and the helper stayed gone. The app asked to register again, and the helper only came back after the app was quit and reopened. Now:
  - if the running helper already answers with this app's build, the app records that and does not register it again;
  - after registering again, the app waits up to 15 seconds for macOS to finish removing the old helper, then up to about 30 seconds for the new one to answer;
  - if the helper is not registered after that, the app registers it once more by itself.
- **Register Privileged Helper needed a relaunch.** The button now waits for the helper to answer in the same way, so the window updates without reopening the app.
- **The orange "A disk exception still uses the current helper" message showed with matching versions.** It now shows only when the running helper is older than the app. A helper that already has the new build is left to finish its exception with no message.

## Added

- **Help > Export Diagnostics…** saves a text file with the app and helper versions, the registration state, launchd's view of the helper, the last 2 hours of app, helper and launchd log lines about it, and the last 60 lines of the DiskEncrypter log. It holds no exception reasons, but log lines can name disks and accounts, so you choose where it is saved.
- The app now logs its own decisions and errors (registering, skipping, waiting) under the `com.macvfx.DiskEncrypterAccess` subsystem, next to the helper's lines. See Troubleshooting in the README for the `log show` command.

## Notes

- Updating from 0.2.0: open the app once after installing. With no exception active the footer versions match within about 30 seconds, with no click.
- The helper is unchanged from 0.2.0 apart from its version number.
- Use with DiskEncrypter 2.4.13 or later. macOS 14 or later.
