# Disk Encrypter Access 0.1.1 (build 9)

Cards in a built-in SD card slot now appear in the app and can be given a timed writing exception.

## Fix

- **Built-in SD card slots were ignored.** The app listed only disks that `diskutil` calls external, and both the app and its helper rejected any volume marked internal. A card in a MacBook's SD slot is reported as internal, so it never appeared, even though DiskEncrypter enforcement protects it. The app and helper now accept a volume when `diskutil` reports it as removable media or an external device. The Mac's own drive is never either, so it stays excluded, as do disk images.

## Notes

- Wording in the window and Help now says "external and removable volumes".
- Tests cover a card in a built-in slot (accepted), the Mac's own drive (rejected), and older `diskutil` output without the combined removable/external key.
- Use with DiskEncrypter 2.4.12 or later. This release does not change the helper's exception, recovery or authorization behaviour; the open review items for the helper are planned for 0.2.0.

macOS 14 or later.
