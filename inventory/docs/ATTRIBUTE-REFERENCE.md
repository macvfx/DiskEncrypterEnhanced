# Attribute reference

Each script is standalone and emits one newline-terminated value. All are read-only. Run using Bash on macOS; no Python, Homebrew or network access is required. SimpleMDM system/root execution is recommended for consistent access.

## Short status field

`de_status` (`check-enforcement-status.sh`) is one short value for a SimpleMDM column: the installed version and the LaunchDaemon state.

| Output | Meaning |
| --- | --- |
| `2.4.11 loaded` | Current version installed and its job loaded. |
| `<version> not-loaded` | Installed but the job is not loaded: not enforcing. |
| `<version> loaded-legacy` | Only the old manual install's job (`com.custom.diskencrypter.volumewatcher`) is loaded. Upgrade with the package. |
| `receipt-<version>-no-script` | A package receipt exists but the script is missing. |
| `unknown`, `unreadable` or `symlink-review` before the state | A script is present but its version can't be read. |
| `not-installed` | No script, no receipt, no job. |

The version is read from the script's own banner, so it reports and does not prove. Use `de_script_integrity` when you need proof that the bytes are the approved ones.

## Version and integrity fields

| Attribute | Output | Interpretation |
| --- | --- | --- |
| `de_package_version` | Numeric version / `missing` / `unknown` | Package receipt only; a failed receipt query is represented as missing. Check job status before treating it as absent. |
| `de_script_version` | `2.4.11` | Exact SHA-256 match to the approved no-erase script. |
| `de_script_version` | `unverified-<version>` | Extracted runtime banner from different bytes. Historical banners can be inaccurate. |
| `de_script_version` | `missing` / `unreadable` / `unrecognized` / `symlink-review` | Expected version cannot be certified. |
| `de_script_integrity` | `verified-2.4.11-no-erase` | Exact approved script bytes. |
| `de_script_integrity` | `unrecognized-<sha256>` | Readable different bytes; no judgment about maliciousness or historical version. |
| `de_script_integrity` | `missing` / `unreadable` / `unknown` / `symlink-review` | No approved integrity assertion. |
| `de_access_version` | `<version>+<build>` | Installed app metadata, such as `0.1.0+8`. |
| `de_access_version` | `missing` / `unreadable` / `unknown` / `symlink-review` | No usable installed app metadata. |

Only one enforcement script hash is approved by this kit:

```text
30e10e6ba77ac3616c53061825f11c3507700847a7d7116d75e646ff77884d46
```

This was matched against the 2.4.11 package payload and the repository source at commit `36936e4` (2.4.6 baseline: `21ef4f1b6b60f733bb301b5e5a9602c1c16c6275ba7c6c98fdf391a937105b70`). It is not the erase-capable script and is not a package checksum. Future versions require an independently reviewed baseline update; they will intentionally fail the current target check. Do not blindly downgrade a legitimate newer release.

The expected installed paths are `/Library/Application Support/Custom/DiskEncrypter_Enhanced.sh` and `/Applications/Disk Encrypter Access.app`. Alternate/manual installations require a separately reviewed checker adjustment. The Access checker does not search user Applications folders or mounted DMGs, inspect signatures, or identify the running helper's loaded version.

## Installation health field

The combined health checker preserves the earlier survey's format and is a convenience observation, not an enforcement or security attestation.

| Field | Meaning |
| --- | --- |
| `status` | `READY` if all target installation checks pass, otherwise `REVIEW`. |
| `script` | Runtime version banner. Use the separate version/integrity checks for certification; this field alone is unverified. |
| `receipt` | Package receipt version or `none`. |
| `hash` | `verified-2.4.11-no-erase`, `unrecognized`, `missing` or `unreadable`. |
| `daemon` | `loaded`, `loaded-other-program`, `unloaded` or `unknown` for the current package label. |
| `enabled` | Persistent disabled override observation: `yes`, `no` or `unknown`. An absent override defaults to yes; the approved plist has no Disabled key. |
| `config` | Exact approved package plist hash match, custom contents or missing. |
| `legacy` | Known legacy watcher label loaded, its plist installed, or absent. Other labels are not exhaustively inventoried. |
| `permissions` | Basic root-owner, no group/other write bits, direct symlink checks for the script, immediate directory and plist. Not a full ACL/ancestor/security audit. |
| `dryrun` | The inspected managed preference activates dry-run (`yes`), does not (`no`) or cannot be read (`unknown`). The script's actual activation value is the string `yes`. |
| `access` | Installed app version/build or absent. Does not affect READY. |
| `helper` | Helper launchd registration observed or unloaded. Does not affect READY or attest loaded helper bytes. |
| `issues` | Comma-separated failed checks, or `none`. |
| `checked` | Collection time in UTC. A device clock error can affect this value. |

The expected package plist SHA-256 is `c55caad0c57aec8d9290ec07f75f12f82bc8b7fe819b6d6fa92e366270381e47`. A harmless plist reserialization can still require review because the comparison is byte-for-byte.

READY does not test no-login enforcement, busy disks, writable remounts, helper authorization, expiry, root-owned exception paths, code signatures, all launchd arguments/overrides, last exit status, stale running script bytes, or resistance to a privileged attacker. A root administrator can alter both enforcement and inventory evidence. Do not interpret a fresh installation observation as continuous runtime protection.
