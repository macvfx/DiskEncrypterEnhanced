# Native enforcement implementation options

**Status: proposal only. No native replacement has been implemented by this review.**

## Recommendation

Use a signed Swift LaunchDaemon for enforcement with a separate optional UI, plus a small status CLI for SimpleMDM. Fix important existing recovery and workflow problems before replacing the shell. A staged migration makes behavior and regression evidence easier to compare.

| Option | Benefits | Costs and limits | Assessment |
| --- | --- | --- | --- |
| Harden and retain Bash | Small near-term change, familiar deployment, easy inspection | Continued process orchestration and text parsing; difficult shared state and event handling | Suitable immediate maintenance path |
| Wrap shell in an app or executable | Distribution appearance and launcher convenience | Same disk logic, races, child processes and state handling; source obscurity adds little protection | Insufficient as a security migration |
| Native enforcement daemon and separate UI | Structured disk APIs, lifecycle events, shared state machine, clear service health | More implementation, signing, deployment and acceptance work | Preferred longer-term architecture |
| GUI-only enforcement app | Familiar interaction | Protection can disappear on logout/app exit and depend on a user session | Unsuitable as the primary enforcement boundary |

## Proposed components

- Enforcement daemon: discover eligible volumes, decide policy without a logged-in user, process mount/appearance/disappearance events, and verify final mount state.
- Shared policy/state library: one exception schema and recovery state machine used by enforcement and the Access helper. Avoid two independent mutation owners racing on the same volume.
- Privileged operation boundary: narrowly typed requests, authenticated callers and durable recovery; no arbitrary command execution interface.
- UI: prompts and explanation in the appropriate user session. Closing it must not stop enforcement or expiry.
- CLI: `--version` and `status --json` exposing payload/build, service health, last successful enforcement, pending restoration and exception state without reasons or credentials.
- Managed configuration and deployment: retain the existing preference contract where practical, define migration compatibility and keep enforcement and optional Access assignments separate.

[Apple Disk Arbitration](https://developer.apple.com/library/archive/documentation/DriversKernelHardware/Conceptual/DiskArbitrationProgGuide/Introduction/Introduction.html) provides disk lifecycle notification and mount approval mechanisms. Evaluate mount approval callbacks in a prototype rather than promising that a native daemon removes every initial writable window. Confirm behavior across supported filesystems, operating systems and hardware.

## Migration gates

1. Document current intended policy and build a filesystem/transport test matrix. Distinguish intended behavior from existing defects.
2. Harden protected state, recovery, dependency handling and status reporting in the current implementation.
3. Extract pure policy and state-machine code with failure-injection tests. Define one source of truth for mutation ownership and exception status.
4. Run a read-only native observation prototype on pilot machines. Compare discovery results against the current implementation without competing disk mutations.
5. Test native enforcement on isolated Macs with disposable disks. Cover no-login, rapid reconnect, changing BSD identifiers, busy volumes, multi-volume disks, app exit, helper crash, reboot, failed audit/storage and clock changes.
6. Implement a controlled migration leaving one enforcement service; preserve exception recovery across interruption and verify after installation. Do not equate rollback with disabling protection.
7. Release a separately versioned candidate only after signed-build acceptance. Increment semantic version and build number when app features change.

A compiled executable does not stop a root administrator from changing enforcement. Define the intended adversary: protection against routine user mistakes and standard-user bypass differs from resistance to a privileged administrator. Retain package and runtime evidence separately from any broader security claim.
