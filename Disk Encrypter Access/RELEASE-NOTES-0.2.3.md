# Disk Encrypter Access 0.2.3 (build 19), test build

Test build, not published. This build hardens how the helper writes its exception history.

## Fixes

- **The helper followed links when writing the exception history.** The history file is `/Library/Logs/DiskEncrypter/exceptions.jsonl`, and the helper writes it as root. Cause: the folder and file were opened by path, and their owner and permissions were set by path after writing, so a link or hard link left in that folder would have been followed. `/Library/Logs` can be written by administrators without a password. Now:
  - the folder and the file are opened without following links;
  - the folder must be a real folder owned by root, and the file a regular file with one link owned by root;
  - owner and permissions (root:wheel, 0750 folder, 0600 file) are set on the open file, not by path;
  - reading History uses the same checks;
  - a folder or file that fails is not used, and a new exception is refused with a message saying an administrator should remove it. The helper then creates it again.
- Existing installs, where the helper made the folder and file, are unchanged and keep working.

## Notes

- Four new helper tests cover a linked file, a hard-linked file, a linked folder and normal creation. Built on a Mac: 48 tests pass.
- Tested on a Mac with the notarized build, 10 December 2026:
  - folder owned by root, no link inside: exception allowed, folder set to root:wheel 0750 (expected);
  - folder owned by an administrator account: exception refused;
  - root-owned folder with `exceptions.jsonl` a link to another file: exception refused, the other file unchanged.
- On the test Mac `/Library/Logs` is root:wheel 0755, so planting a link there already needs root. This build is defence in depth there.
- Updating from 0.2.x: open the app once after installing; the helper restarts with the new build.
- Use with DiskEncrypter 2.4.13 or later. macOS 14 or later.
