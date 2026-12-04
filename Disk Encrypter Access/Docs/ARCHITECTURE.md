# Disk Encrypter Access architecture

## Product boundary

Disk Encrypter Access grants one administrator-approved, time-limited writing exception to one mounted unencrypted external volume. It must not unload DiskEncrypter globally. Every other volume remains protected.

The SwiftUI app is an unprivileged client. It discovers candidate volumes and constructs an exception request, but it cannot change mounts, launchd services, protected state, or audit files by itself.

## Privileged path

The bundled helper:

1. Accept requests only from the correctly signed Disk Encrypter Access application.
2. obtain the requesting UID from the XPC connection and require membership in the local `admin` group;
3. resolve the selected disk again and match its stable Volume UUID, current BSD identifier, filesystem, external status, and writable media status;
4. reject missing notes, excessive durations, unstable identifiers, multiple concurrent exceptions, and changed or disconnected disks;
5. atomically write the active exception to a root-owned property list under `/var/db/DiskEncrypter/`;
6. append requested, granted, revoked, expired, pending, denied, and failed events to a root-owned JSONL log under `/Library/Logs/DiskEncrypter/`;
7. remount only the selected volume normally after the protected exception record exists; and
8. expire or revoke the exception even when the app is closed, asleep, relaunched, or rebooted.

## Protected history reads

The audit log remains root-owned with mode `0600`; the GUI does not read it directly. The privileged XPC helper, which accepts only administrator callers whose code meets the app's signing requirement (identifier, Apple-issued certificate and the helper's own Team ID, checked by XPC from the connection's audit token on every message), exposes a read-only history request to the signed app for an administrator caller. The helper caps each response to 1,000 recent events and reads at most the trailing 2 MiB of the JSONL file. The app groups those events by request UUID for display while preserving the original event sequence and detail.

History access never changes exception state, disk mounts, log ownership, or log contents. If the helper is not registered and approved, the history window explains that protected history is unavailable.

DiskEncrypter will read only the root-owned active-exception property list and skip a volume only when its Volume UUID matches and the absolute expiration time is still in the future.

## Expiration safety

At expiration the helper attempts a clean unmount and read-only remount. It never force-unmounts a busy filesystem. If open files prevent the transition, the state becomes `expirationPending`, the event is logged, and bounded rapid retries continue before moving to five-minute retry intervals. The app displays the unresolved state whenever it is open.

If the disk is disconnected, the exception closes. A later reconnection has no exception and is handled normally by DiskEncrypter.

## Recovery ownership (0.2.0)

One rule: while a disk may be writable, the record that says so is never dropped, and nothing that could restore protection is given up, until the disk is measured read-only or disconnected.

- **Every restoration uses one path.** Expiry, **End Now** and a failed start all set a `restorationCause` (`scheduledExpiry`, `administratorRevocation`, `activationFailure`) and go through the same restore step. The audit action follows the cause: `expired`, `revoked`, or `failed` with "protection restored". A record from an older helper has no cause and is logged as "cause not recorded".
- **An early end is retried at once.** A pending record is retried on the 30-second / 5-minute schedule whether or not the original expiry has passed.
- **A failed start keeps the record.** If anything fails after the disk was remounted writable (the state write, the `granted` audit entry), the record becomes `expirationPending` and protection is restored. If the state can't be written, the helper holds the record in memory, reports a storage problem, and refuses new exceptions. A record left `activating` by an interrupted start is restored at the next helper start.
- **Already read-only is protected.** Before remounting, the helper checks the volume; one already mounted read-only is not unmounted again.
- **Removal fails after a restore.** The record is rewritten as `expirationPending`, so DiskEncrypter stops honouring it, and the helper retries only the removal.
- **Updates wait for the exception.** The app asks the helper before registering it again. A helper that answers with an exception is left alone until it ends; one that doesn't answer may be registered again, because it can't restore anything and the saved record survives for the next helper. A replaced helper keeps running and serving the app while it owns an exception, and exits only once it owns none. **Reset Helper** follows the same rule.
- **Limits.** The in-memory record does not survive a helper crash or reboot; DiskEncrypter's enforcement is the backstop, because the saved record is not `active`. No helper-side lock stops a second app copy from starting an exception while the helper is being replaced; one app per Mac, administrators only.

## Future SimpleMDM reporting

The local protected audit log is canonical. A later reporting adapter can expose a sanitized current-state or last-event value to a SimpleMDM custom attribute. API credentials must not be embedded in the user-facing app, and sending the operator note must be separately configurable because it can contain private information.

## Proof boundary

The helper, storage, fake-disk lifecycle, script syntax, and bundle layout can be verified without privilege. Live registration requires a signed and notarized app in `/Applications` plus administrator approval. Until that gate is run, compilation and unit tests do not prove launchd registration or real-volume mutation.
