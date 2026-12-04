import Darwin
import Foundation
import os

struct AuthenticatedCaller: Sendable {
    let uid: uid_t
    let username: String
}

/// Owns the timed exception. One rule throughout: while a disk may be
/// writable, the record that says so is never dropped, and nothing that could
/// restore protection is given up, until the disk is measured read-only or
/// disconnected.
final class ExceptionManager: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.macvfx.DiskEncrypterAccess.Helper.state")
    private let store: any ExceptionStateStoring
    private let audit: any AuditAppending
    private let disk: any DiskControlling
    private let now: @Sendable () -> Date
    private let requireRoot: Bool
    private var timer: DispatchSourceTimer?
    /// A restoration the store could not save. It survives until the record
    /// is written or removed, but not a helper restart; the enforcement
    /// script is the backstop then, because the saved record is not active.
    private var pendingRecovery: ActiveException?
    private static let log = Logger(subsystem: HelperConstants.machServiceName, category: "expiry")

    init(
        store: any ExceptionStateStoring = ProtectedExceptionStore(),
        audit: any AuditAppending = ProtectedAuditLog(),
        disk: any DiskControlling = DiskMutationController(),
        now: @escaping @Sendable () -> Date = { Date() },
        requireRoot: Bool = true
    ) {
        self.store = store
        self.audit = audit
        self.disk = disk
        self.now = now
        self.requireRoot = requireRoot
    }

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.reconcileExpiration(trigger: "helper startup")
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 5, repeating: 10)
            timer.setEventHandler { [weak self] in
                self?.reconcileExpiration(trigger: "expiry timer")
            }
            timer.resume()
            self.timer = timer
        }
    }

    /// Runs after any request in progress, but only if no exception depends
    /// on this helper by then (a request may have started one meanwhile).
    func whenIdleWithoutException(_ block: @escaping @Sendable () -> Void) {
        queue.async { if !self.ownsExceptionLocked() { block() } }
    }

    /// True while this helper is responsible for an exception: a saved
    /// record, one held in memory, or state it cannot read. Runs after any
    /// request in progress.
    func ownsException() -> Bool {
        queue.sync { ownsExceptionLocked() }
    }

    private func ownsExceptionLocked() -> Bool {
        if pendingRecovery != nil { return true }
        do { return try store.read() != nil } catch { return true }
    }

    func snapshot(reply: @escaping (Result<HelperSnapshot, Error>) -> Void) {
        queue.async {
            self.reconcileExpiration(trigger: "status request")
            reply(Result { try self.makeSnapshot() })
        }
    }

    func auditHistory(
        limit: Int,
        reply: @escaping (Result<[ExceptionAuditEvent], Error>) -> Void
    ) {
        queue.async {
            reply(Result { try self.audit.readRecent(limit: limit) })
        }
    }

    func begin(
        request: ExceptionRequest,
        caller: AuthenticatedCaller,
        reply: @escaping (Result<HelperSnapshot, Error>) -> Void
    ) {
        queue.async {
            reply(Result { try self.beginLocked(request: request, caller: caller) })
        }
    }

    func revoke(
        requestID: UUID,
        caller: AuthenticatedCaller,
        reply: @escaping (Result<HelperSnapshot, Error>) -> Void
    ) {
        queue.async {
            reply(Result { try self.revokeLocked(requestID: requestID, caller: caller) })
        }
    }

    func reconcile(reply: @escaping (Result<HelperSnapshot, Error>) -> Void) {
        queue.async {
            self.reconcileExpiration(trigger: "explicit reconciliation")
            reply(Result { try self.makeSnapshot() })
        }
    }

    // MARK: - Requests

    private func beginLocked(request: ExceptionRequest, caller: AuthenticatedCaller) throws -> HelperSnapshot {
        guard !requireRoot || geteuid() == 0 else { throw ExceptionManagerError.helperNotRoot }
        reconcileExpiration(trigger: "new request")
        if pendingRecovery != nil { throw ExceptionManagerError.storageProblem }
        if let existing = try store.read() {
            throw ExceptionManagerError.exceptionAlreadyActive(existing.volumeName)
        }
        guard [5, 15, 30, 60].contains(request.durationMinutes),
              request.durationMinutes <= HelperConstants.maximumDurationMinutes else {
            throw ExceptionManagerError.invalidDuration
        }
        let cleanedNote = request.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanedNote.count >= HelperConstants.minimumReasonLength,
              cleanedNote.count <= 500 else {
            throw ExceptionManagerError.invalidNote
        }
        guard let volume = try disk.resolve(volumeUUID: request.volumeUUID) else {
            throw ExceptionManagerError.volumeChanged
        }

        let started = now()
        let expires = started.addingTimeInterval(TimeInterval(request.durationMinutes * 60))
        var active = ActiveException(
            requestID: request.requestID,
            volumeUUID: request.volumeUUID.uppercased(),
            bsdName: volume.bsdName,
            volumeName: volume.name,
            fileSystem: volume.fileSystem,
            note: cleanedNote,
            requestedBy: caller.username,
            requestingUID: caller.uid,
            startedAt: started,
            expiresAt: expires,
            expiresAtEpoch: Int64(expires.timeIntervalSince1970),
            status: .activating,
            retryCount: 0,
            lastRetryAt: nil,
            lastError: nil,
            cameraMediaStructureDetected: CameraMediaDetector.detect(at: volume.mountPoint)
        )

        try appendAudit(.requested, active: active, detail: "Administrator requested a timed write exception.")
        do {
            try store.write(active)
        } catch {
            // Nothing is writable yet: refuse, and say so in the audit log.
            try? appendAudit(.failed, active: active, detail: "Exception refused: its state could not be saved (\(error.localizedDescription)). Nothing was made writable.")
            throw error
        }

        do {
            let mounted = try disk.remountWritable(volumeUUID: active.volumeUUID)
            active.bsdName = mounted.bsdName
            active.status = .active
            try store.write(active)
            try appendAudit(.granted, active: active, detail: "Selected volume remounted writable; other volumes remain protected.")
            return try makeSnapshot()
        } catch {
            // The disk may be writable now. Keep the record until it is
            // measured protected, so this helper (or the next one, or the
            // enforcement script) restores it.
            active.status = .expirationPending
            active.restorationCause = .activationFailure
            active.lastError = error.localizedDescription
            persist(active)
            if restoreProtection(&active, trigger: "failed start") {
                throw ExceptionManagerError.activationFailedRestored(error.localizedDescription)
            }
            throw ExceptionManagerError.activationFailedRestoring(error.localizedDescription)
        }
    }

    private func revokeLocked(
        requestID: UUID,
        caller: AuthenticatedCaller
    ) throws -> HelperSnapshot {
        guard var active = try currentRecord() else { return try makeSnapshot() }
        guard active.requestID == requestID else { throw ExceptionManagerError.requestMismatch }
        if active.restorationCause == nil {
            active.restorationCause = .administratorRevocation
        }
        revokedBy = caller.username
        defer { revokedBy = nil }
        restoreProtection(&active, trigger: "ended early")
        return try makeSnapshot()
    }

    private var revokedBy: String?

    // MARK: - Restoration

    /// Restores protection when an exception is due: after its expiry, after
    /// End Now (even before the original expiry), after a failed start, or
    /// for a record left in "activating" by an interrupted start.
    private func reconcileExpiration(trigger: String) {
        do {
            guard var active = try currentRecord() else { return }
            let pastExpiry = now() >= active.expiresAt
            // This queue runs one request at a time, so a record still
            // "activating" here is left over from an interrupted start.
            let interrupted = active.status == .activating
            guard pastExpiry || interrupted || active.status == .expirationPending else { return }
            if active.status == .expirationPending, let lastRetryAt = active.lastRetryAt {
                let interval: TimeInterval = active.retryCount < 10 ? 30 : 300
                guard now().timeIntervalSince(lastRetryAt) >= interval else { return }
            }
            if active.restorationCause == nil {
                if interrupted {
                    active.restorationCause = .activationFailure
                } else if active.status == .active {
                    active.restorationCause = .scheduledExpiry
                }
                // A pending record from before 0.2.0 keeps no cause: it is
                // reported as not recorded, never guessed.
            }
            restoreProtection(&active, trigger: trigger)
        } catch {
            Self.log.error("Could not reconcile exception state: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Makes the volume read-only, or confirms it is gone. True when
    /// protection is measured restored. On failure the record is kept as
    /// pending, and the timer retries it.
    @discardableResult
    private func restoreProtection(_ active: inout ActiveException, trigger: String) -> Bool {
        let result: DiskProtectionResult
        do {
            result = try protect(volumeUUID: active.volumeUUID)
        } catch {
            active.status = .expirationPending
            active.retryCount += 1
            active.lastRetryAt = now()
            active.lastError = error.localizedDescription
            persist(active)
            auditQuietly(.expirationPending, active: active,
                         detail: "\(Self.describe(active.restorationCause)) pending, retry \(active.retryCount): \(error.localizedDescription)")
            return false
        }
        finishRestoration(active, result: result, trigger: trigger)
        return true
    }

    /// A volume already mounted read-only is protected; remounting it again
    /// would only interrupt whoever is reading it.
    private func protect(volumeUUID: String) throws -> DiskProtectionResult {
        if let volume = try disk.resolve(volumeUUID: volumeUUID), volume.isReadOnly {
            return .protected(volume)
        }
        return try disk.remountReadOnly(volumeUUID: volumeUUID)
    }

    private func finishRestoration(_ active: ActiveException, result: DiskProtectionResult, trigger: String) {
        let outcome = switch result {
        case .protected: "volume read-only"
        case .disconnected: "the volume was disconnected"
        }
        let (action, detail): (ExceptionAuditAction, String) = switch active.restorationCause {
        case .administratorRevocation:
            (.revoked, "Exception ended early\(revokedBy.map { " by \($0)" } ?? ""); \(outcome) (\(trigger)).")
        case .activationFailure:
            (.failed, "Exception could not start (\(active.lastError ?? "unknown error")); protection restored: \(outcome) (\(trigger)).")
        case .scheduledExpiry:
            (.expired, "Timed exception expired; \(outcome) (\(trigger)).")
        case nil:
            (.expired, "Exception ended, cause not recorded by an older helper; \(outcome) (\(trigger)).")
        }
        do {
            try store.remove()
            pendingRecovery = nil
        } catch {
            // Protected, but the record could not be removed. Mark it pending
            // so the enforcement script stops honouring it; the next pass
            // sees the volume read-only and only retries the removal.
            var leftover = active
            leftover.status = .expirationPending
            leftover.lastRetryAt = now()
            leftover.lastError = "Protection restored, but the exception record could not be removed: \(error.localizedDescription)"
            persist(leftover)
        }
        auditQuietly(action, active: active, detail: detail)
    }

    /// Saves the record, or holds it in memory when the store fails.
    private func persist(_ active: ActiveException) {
        do {
            try store.write(active)
            pendingRecovery = nil
        } catch {
            pendingRecovery = active
            Self.log.fault("Could not save exception state; holding it in memory: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The record held in memory wins: it is newer than the saved one.
    private func currentRecord() throws -> ActiveException? {
        if let pendingRecovery { return pendingRecovery }
        return try store.read()
    }

    private func makeSnapshot() throws -> HelperSnapshot {
        HelperSnapshot(
            activeException: try currentRecord(),
            auditLogPath: audit.logPath,
            storageProblem: pendingRecovery == nil
                ? nil
                : "The helper could not save its state. It keeps restoring protection, and refuses new exceptions until saving works."
        )
    }

    private static func describe(_ cause: RestorationCause?) -> String {
        switch cause {
        case .administratorRevocation: "Early end"
        case .activationFailure: "Restoration after a failed start"
        case .scheduledExpiry: "Expiry"
        case nil: "Protection"
        }
    }

    private func auditQuietly(_ action: ExceptionAuditAction, active: ActiveException, detail: String) {
        do {
            try appendAudit(action, active: active, detail: detail)
        } catch {
            Self.log.error("Could not write the audit log (\(action.rawValue, privacy: .public)): \(error.localizedDescription, privacy: .public)")
        }
    }

    private func appendAudit(
        _ action: ExceptionAuditAction,
        active: ActiveException,
        detail: String
    ) throws {
        try audit.append(ExceptionAuditEvent(
            eventID: UUID(),
            requestID: active.requestID,
            timestamp: now(),
            action: action,
            volumeUUID: active.volumeUUID,
            volumeName: active.volumeName,
            bsdName: active.bsdName,
            fileSystem: active.fileSystem,
            durationMinutes: Int(active.expiresAt.timeIntervalSince(active.startedAt) / 60),
            expiresAt: active.expiresAt,
            cameraMediaStructureDetected: active.cameraMediaStructureDetected ?? false,
            requestedBy: active.requestedBy,
            requestingUID: active.requestingUID,
            note: active.note,
            detail: detail
        ))
    }
}

/// When an app update replaces the helper's file, the old process exits so
/// launchd starts the new one, but only when no exception depends on it.
enum HelperReplacementPolicy {
    static func shouldExit(replaced: Bool, ownsException: Bool) -> Bool {
        replaced && !ownsException
    }
}

enum ExceptionManagerError: LocalizedError {
    case helperNotRoot
    case exceptionAlreadyActive(String)
    case invalidDuration
    case invalidNote
    case volumeChanged
    case requestMismatch
    case storageProblem
    case activationFailedRestored(String)
    case activationFailedRestoring(String)

    var errorDescription: String? {
        switch self {
        case .helperNotRoot: "The privileged helper is not running as root."
        case .exceptionAlreadyActive(let name): "An exception is already active for \(name)."
        case .invalidDuration: "The requested duration is not permitted."
        case .invalidNote: "A reason between \(HelperConstants.minimumReasonLength) and 500 characters is required."
        case .volumeChanged: "The selected volume is disconnected or its stable identity changed."
        case .requestMismatch: "The exception request identifier does not match the active exception."
        case .storageProblem: "The helper could not save its state, so it is not starting new exceptions. Protection is still being restored."
        case .activationFailedRestored(let detail): "The exception could not start (\(detail)). The volume is read-only again."
        case .activationFailedRestoring(let detail): "The exception could not start (\(detail)). Protection is being restored; the helper keeps retrying."
        }
    }
}
