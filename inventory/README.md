# DiskEncrypter managed Mac inventory kit

Read-only checks for SimpleMDM custom attributes. Pinned to enforcement **2.4.13**; current optional Access app **0.2.3, build 19** (reported from installed metadata, not pinned).

**Each release:** update the pinned values in `check-installed-script-version.sh`, `check-script-integrity.sh` and `check-installation-health.sh` (script SHA-256, LaunchDaemon SHA-256 and version), and the expected values below. `tests/test-enforcement-state.sh` fails until the pins match the repository's script and LaunchDaemon. `check-enforcement-status.sh` has nothing pinned and needs no update.

These standalone Bash scripts read local installation evidence and print one line for a SimpleMDM custom attribute. They do not execute or source DiskEncrypter, mount disks, install software, alter launchd, register a helper, contact an API, or read exception reasons. No API credential is required.

## Choose a check

| Script | Suggested custom attribute | Expected current value | Meaning |
| --- | --- | --- | --- |
| [Enforcement status](scripts/check-enforcement-status.sh) | `de_status` | `2.4.13 loaded` | **Start here.** Short: installed version and whether the LaunchDaemon is loaded. `not-installed` when absent. |
| [Package version](scripts/check-package-version.sh) | `de_package_version` | `2.4.13` | Installed package receipt, which may outlive the payload. |
| [Installed script version](scripts/check-installed-script-version.sh) | `de_script_version` | `2.4.13` | Exact approved no-erase script; other banners are explicitly unverified. |
| [Script integrity](scripts/check-script-integrity.sh) | `de_script_integrity` | `verified-2.4.13-no-erase` | SHA-256 match to the approved script bytes. |
| [Access app version](scripts/check-access-app-version.sh) | `de_access_version` | `0.2.3+19` | Version/build of the app in `/Applications`, not a running helper attestation. |
| [Installation health](scripts/check-installation-health.sh) | `de_installation_health` | Starts with `status=READY;` | Combined package, payload, launchd and configuration observations with timestamp. |

The first four scripts are independent: paste and run each separately. The health script is also standalone. Use the package and script checks together; neither app inventory nor a package receipt proves the enforcement payload is present and correct.

## Quick start

1. Create the desired custom attributes in **Configs > Attributes**.
2. Add each required script in SimpleMDM Scripts. Paste the entire file, including its shebang.
3. Run initially on one test Mac using the system/root execution context. No attribute interpolation is needed.
4. In the script job, enable **Store script output in custom attribute on device record** and choose the matching attribute. Remove only the final newline if needed; preserve the complete value.
5. Inspect job completion and output before expanding to the fleet. Export device rows with all attributes and last response/check-in times.

[SimpleMDM script and Auto Attribute instructions](https://simplemdm.pdq.com/hc/en-us/articles/9355274771355-Scripts).

Local use:

```bash
/bin/bash scripts/check-enforcement-status.sh
/bin/bash scripts/check-package-version.sh
/bin/bash scripts/check-installed-script-version.sh
/bin/bash scripts/check-script-integrity.sh
/bin/bash scripts/check-access-app-version.sh
/bin/bash scripts/check-installation-health.sh
```

All scripts exit zero after returning an inventory value, including `missing` or `unknown`. A successful script job means collection completed, not that the device complies. Keep collection/job failures separate from the attribute result.

## Read the results correctly

- `missing`: the receipt or expected installation path was not found; inspect job errors before concluding absence.
- `unverified-2.4.6`: the banner claims 2.4.6, but the bytes are not the approved 2.4.13 payload. Expect this on Macs not yet upgraded. A stale banner is possible; do not assume this certifies 2.4.6.
- `unrecognized-<sha256>`: a readable script differs from the approved payload. Customization, another version, damage and tampering all require investigation; the value does not distinguish them.
- `unreadable`, `unknown`, `symlink-review`: no positive version/integrity assertion is possible.
- `status=REVIEW`: one or more health checks need investigation; see the `issues` field.
- `status=READY`: expected installation/configuration was observed. This is not a live disk write test, a signature audit, proof of a running process's loaded bytes, or a security approval.

Old, absent or failed collection results must not be counted as current compliance. Version-only fields have no embedded timestamp; use the script job timestamp. The health field includes `checked` in UTC.

## Documentation

- [SimpleMDM inventory and deployment workflow](docs/SIMPLEMDM-WORKFLOW.md)
- [Attribute meanings and limitations](docs/ATTRIBUTE-REFERENCE.md)
- [Native implementation options](../docs/NATIVE-MIGRATION.md)

To report a security issue, follow [SECURITY.md](../SECURITY.md).
