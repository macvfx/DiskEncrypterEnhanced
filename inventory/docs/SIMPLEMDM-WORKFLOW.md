# DiskEncrypter SimpleMDM inventory and deployment

**Status:** Inventory scripts available; fleet execution and deployment not performed by this review.

## Purpose and capability boundary

Identify Macs with the approved 2.4.13 no-erase enforcement payload and distinguish version drift from daemon/configuration problems. Keep the optional Access app in a separate assignment and acceptance track. Fleet counts are unknown until devices return results.

A launchd job can be loaded while its process is idle or exited: DiskEncrypter runs when a file system is mounted, at load, every 5 minutes, and when the exception file changes (from 2.4.13; 2.4.11 and 2.4.12 ran when `/Volumes` changed and every 15 minutes); dialogs run in a separate background process. Do not require a continuously present PID. The supplied health check observes registration and configuration; it does not inspect all runtime failures or prove disk protection.

## Roles and evidence

| Stage | Owner/tool | Input | Retained evidence |
| --- | --- | --- | --- |
| Baseline | Administrator | Approved release and script hashes | Release tag, package digest and verification results |
| Inventory | SimpleMDM script jobs | Scoped device groups | Per-device result, job completion time, failed/offline device list |
| Pilot | Administrator and test Mac | Disposable external media | Before/after inventory, daemon evidence, actual write results |
| Deployment | SimpleMDM/Munki | Approved package and explicit group scope | Assignment/version, install results and deferrals |
| Reconciliation | Administrator | Fresh survey | Ready, review, failed and stale counts with denominator |

## Workflow

```mermaid
flowchart TD
    A[Run inventory jobs] --> B{Fresh results returned?}
    B -- No --> C[Keep unknown and retry collection]
    B -- Yes --> D{Approved payload and configuration?}
    D -- Yes --> E[Record installation readiness]
    D -- No --> F[Classify missing, older, modified or service issue]
    F --> G[Resolve holds and pilot approved installation]
    G --> H[Deploy to selected groups]
    H --> A
    E --> I[Run separate live disk acceptance on pilot Macs]
```

## Operator procedure

1. Create one attribute per desired script using the names in the [README](../README.md). Leave default/group values unset so they cannot masquerade as a collected device result.
2. Run on a test Mac first. Store complete stdout in the matching custom attribute. Confirm each job finishes, returns one line, and produces no unexpected stderr.
3. Run against the intended Mac fleet. Retain the target device count and job completion timestamp. Define a freshness window appropriate to operations, for example 24 hours; this is a proposed policy, not a script-enforced rule.
4. Export a private inventory with device identifier, management group, job response time, package version, script version, integrity, installation health and optional app version. Do not put device identifiers into public reports.
5. Count distinct devices, not job responses. Classify fresh ready, fresh review, failed collection, offline/pending and stale/no result. Count a device once even if it belongs to multiple groups. Report fleet readiness against the full intended fleet, with unknowns visible.
6. Obtain the [2.4.13 installer](https://github.com/macvfx/DiskEncrypterEnhanced/releases/tag/2.4.13). Verify the package digest, installer signature, notarization and Gatekeeper acceptance before importing it. Package SHA-256: `09d47d24521a88dab85ec7f8dd60af3c10c3cb75fde8b7a31d7436a7596ef9fd`. This digest is for the package, not the script.
7. Inspect the imported app metadata: receipt `com.custom.diskencrypter`, version `2.4.13`, correct intended installation type and target groups. Use **Managed Installs** when installation is mandatory; use **Managed Updates** to update existing installations. Do not use Default Installs when an ongoing required installation policy is intended. [SimpleMDM assignments](https://simplemdm.pdq.com/hc/en-us/articles/32770221283483-Groups-Managing-App-Assignments).
8. Pilot each installation type present in the fleet: older package, script-only/legacy daemon, disabled daemon and clean installation. Keep valuable unencrypted media disconnected during pilot mutation. Do not deploy the Access app as a side effect of the enforcement upgrade.
9. Resolve the holds below. Expand deployment in groups only after the pilot succeeds. Record deferred and failed installations separately.
10. Rerun the survey. Require a fresh approved script hash, expected receipt and acceptable health result. Schedule repeat inventory if desired; no schedule has been created by this work.

## Failure and hold paths

| Observation | Operator action |
| --- | --- |
| Existing exception state | Defer replacement; end the exception through the supported workflow and verify read-only restoration. Preserve failed/pending state for diagnosis. The installer defers whenever the state file exists, even if its timestamp is old. |
| Legacy daemon installed/loaded | From 2.4.11 the package stops and removes the legacy `com.custom.diskencrypter.volumewatcher` job and leaves one enforcement job. Confirm with the status check afterwards. Do not run the uninstaller as an automatic pre-step: it can remove the payload/receipt and create a protection gap. |
| Job persistently disabled | Determine why first. From 2.4.11 the package clears the disabled override when it installs; recheck afterwards. |
| Modified script or custom plist | Compare against approved configuration. Do not automatically replace local policy customizations based solely on a hash mismatch. |
| Receipt current but payload missing/modified | Treat as inconsistent installation. Receipt-based package detection may not repair this by itself; verify a supported reinstall/repair path on a pilot device. |
| Install reports success but daemon absent | Hold rollout; inspect postinstall/bootstrap/kickstart evidence. A package receipt is insufficient. |
| Writable volume unexpectedly remains writable | Stop writing and eject disposable test media. Preserve diagnostics privately. Do not force-unmount valuable media or delete exception state as a workaround. |
| Device offline, job failed, old attribute | Keep unknown; rerun collection and use job timestamps to distinguish new responses. |

## Acceptance checklist

- [ ] Full target fleet denominator recorded
- [ ] Per-device job completion and freshness available
- [ ] Receipt and payload results reconciled
- [ ] Legacy and disabled-job cases handled in pilot
- [ ] Active exception deferrals preserved
- [ ] Post-install payload and configuration independently checked
- [ ] Actual protection demonstrated with disposable pilot media
- [ ] Access release acceptance tracked separately

## Planned improvements

A future enforcement tool should expose `--version` and a documented structured status interface, including daemon health, last enforcement result, active exception and restoration-pending state. These features are not implemented by the inventory kit.
