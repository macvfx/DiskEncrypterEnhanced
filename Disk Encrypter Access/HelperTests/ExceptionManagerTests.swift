import Foundation
import XCTest

final class ExceptionManagerTests: XCTestCase {
    func testHelperRejectsCraftedShortReason() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShortReasonTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ExceptionStoragePaths(
            stateURL: root.appendingPathComponent("state/active-exception.plist"),
            auditURL: root.appendingPathComponent("logs/exceptions.jsonl")
        )
        let disk = FakeDiskController()
        let manager = ExceptionManager(
            store: ProtectedExceptionStore(paths: paths),
            audit: ProtectedAuditLog(paths: paths),
            disk: disk,
            requireRoot: false
        )
        let requestData = try JSONSerialization.data(withJSONObject: [
            "requestID": UUID().uuidString,
            "volumeUUID": try XCTUnwrap(disk.volume.volumeUUID),
            "bsdName": disk.volume.bsdName,
            "volumeName": disk.volume.name,
            "fileSystem": disk.volume.fileSystem,
            "note": "short",
            "durationMinutes": 5,
        ])
        let request = try JSONDecoder().decode(ExceptionRequest.self, from: requestData)
        let rejected = expectation(description: "short reason rejected")

        manager.begin(
            request: request,
            caller: AuthenticatedCaller(uid: 501, username: "example-admin")
        ) { result in
            switch result {
            case .success:
                XCTFail("The helper accepted a crafted short reason.")
            case .failure(let error):
                XCTAssertTrue(error.localizedDescription.contains("10"))
            }
            rejected.fulfill()
        }

        wait(for: [rejected], timeout: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.auditURL.path))
    }

    func testCameraMediaDetectorChecksOnlyKnownRootDirectories() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CameraMediaDetectorTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        XCTAssertFalse(CameraMediaDetector.detect(at: root.path))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("DCIM", isDirectory: true),
            withIntermediateDirectories: false
        )
        XCTAssertTrue(CameraMediaDetector.detect(at: root.path))
    }

    func testDiskResolutionUsesDirectStableUUIDLookup() throws {
        let uuid = "11111111-2222-3333-4444-555555555555"
        let plist: [String: Any] = [
            "DeviceIdentifier": "disk8s1",
            "Internal": false,
            "WholeDisk": false,
            "BusProtocol": "USB",
            "MountPoint": "/Volumes/Example_Media",
            "VolumeName": "Example Media",
            "VolumeUUID": uuid,
            "FilesystemName": "ExFAT",
            "ParentWholeDisk": "disk8",
            "TotalSize": 64_000_000_000 as NSNumber,
            "Writable": false,
        ]
        let runner = RecordingDiskutilRunner(
            output: CommandOutput(
                status: 0,
                stdout: try PropertyListSerialization.data(
                    fromPropertyList: plist,
                    format: .xml,
                    options: 0
                ),
                stderr: Data()
            )
        )

        let resolved = try DiskMutationController(runner: runner).resolve(volumeUUID: uuid)

        XCTAssertEqual(resolved?.bsdName, "disk8s1")
        XCTAssertEqual(runner.requests, [["info", "-plist", uuid]])
    }

    func testGrantAndAutomaticExpiryRestoreReadOnly() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskEncrypterAccessHelperTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ExceptionStoragePaths(
            stateURL: root.appendingPathComponent("state/active-exception.plist"),
            auditURL: root.appendingPathComponent("logs/exceptions.jsonl")
        )
        let store = ProtectedExceptionStore(paths: paths)
        let disk = FakeDiskController()
        let clock = TestClock(Date(timeIntervalSince1970: 1_700_000_000))
        let manager = ExceptionManager(
            store: store,
            audit: ProtectedAuditLog(paths: paths),
            disk: disk,
            now: { clock.date },
            requireRoot: false
        )
        let request = try ExceptionRequest(
            volume: disk.volume,
            duration: .fiveMinutes,
            note: "Export approved deliverables"
        )

        let granted = expectation(description: "granted")
        manager.begin(
            request: request,
            caller: AuthenticatedCaller(uid: 501, username: "example-admin")
        ) { result in
            XCTAssertEqual(try? result.get().activeException?.status, .active)
            granted.fulfill()
        }
        wait(for: [granted], timeout: 2)
        XCTAssertFalse(disk.volume.isReadOnly)
        XCTAssertNotNil(try store.read())

        clock.date = clock.date.addingTimeInterval(301)
        let expired = expectation(description: "expired")
        manager.reconcile { result in
            XCTAssertNil(try? result.get().activeException)
            expired.fulfill()
        }
        wait(for: [expired], timeout: 2)
        XCTAssertTrue(disk.volume.isReadOnly)
        XCTAssertNil(try store.read())

        let actions = try String(contentsOf: paths.auditURL, encoding: .utf8)
        XCTAssertTrue(actions.contains("\"action\":\"requested\""))
        XCTAssertTrue(actions.contains("\"action\":\"granted\""))
        XCTAssertTrue(actions.contains("\"action\":\"expired\""))
    }

    func testBusyDiskBecomesExpirationPendingWithoutLosingState() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskEncrypterAccessHelperTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ExceptionStoragePaths(
            stateURL: root.appendingPathComponent("state/active-exception.plist"),
            auditURL: root.appendingPathComponent("logs/exceptions.jsonl")
        )
        let store = ProtectedExceptionStore(paths: paths)
        let disk = FakeDiskController()
        let clock = TestClock(Date(timeIntervalSince1970: 1_700_000_000))
        let manager = ExceptionManager(
            store: store,
            audit: ProtectedAuditLog(paths: paths),
            disk: disk,
            now: { clock.date },
            requireRoot: false
        )
        let request = try ExceptionRequest(
            volume: disk.volume,
            duration: .fiveMinutes,
            note: "Export approved deliverables"
        )

        let granted = expectation(description: "granted")
        manager.begin(
            request: request,
            caller: AuthenticatedCaller(uid: 501, username: "example-admin")
        ) { _ in granted.fulfill() }
        wait(for: [granted], timeout: 2)

        disk.failReadOnly = true
        clock.date = clock.date.addingTimeInterval(301)
        let pending = expectation(description: "pending")
        manager.reconcile { result in
            let active = try? result.get().activeException
            XCTAssertEqual(active?.status, .expirationPending)
            XCTAssertEqual(active?.retryCount, 1)
            pending.fulfill()
        }
        wait(for: [pending], timeout: 2)
        XCTAssertFalse(disk.volume.isReadOnly)
        XCTAssertNotNil(try store.read())
        XCTAssertTrue(try String(contentsOf: paths.auditURL, encoding: .utf8)
            .contains("\"action\":\"expirationPending\""))
    }

    func testProtectedAuditHistoryReturnsMostRecentBoundedEvents() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditHistoryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ExceptionStoragePaths(
            stateURL: root.appendingPathComponent("state/active-exception.plist"),
            auditURL: root.appendingPathComponent("logs/exceptions.jsonl")
        )
        let audit = ProtectedAuditLog(paths: paths)
        let requestID = UUID()
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        for (offset, action) in [ExceptionAuditAction.requested, .granted, .revoked].enumerated() {
            try audit.append(ExceptionAuditEvent(
                eventID: UUID(),
                requestID: requestID,
                timestamp: base.addingTimeInterval(TimeInterval(offset)),
                action: action,
                volumeUUID: "11111111-2222-3333-4444-555555555555",
                volumeName: "Example Media",
                bsdName: "disk8s1",
                fileSystem: "ExFAT",
                durationMinutes: 15,
                expiresAt: base.addingTimeInterval(900),
                cameraMediaStructureDetected: false,
                requestedBy: "example-admin",
                requestingUID: 501,
                note: "Export approved deliverables",
                detail: "Example audit detail."
            ))
        }

        let recent = try audit.readRecent(limit: 2)
        XCTAssertEqual(recent.map(\.action), [.granted, .revoked])
    }

    // MARK: - SEC-E1-01 audit log does not follow links

    private func auditFixture(_ name: String) throws -> (root: URL, paths: ExceptionStoragePaths) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let paths = ExceptionStoragePaths(
            stateURL: root.appendingPathComponent("state/active-exception.plist"),
            auditURL: root.appendingPathComponent("logs/exceptions.jsonl")
        )
        return (root, paths)
    }

    private func exampleAuditEvent() -> ExceptionAuditEvent {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        return ExceptionAuditEvent(
            eventID: UUID(),
            requestID: UUID(),
            timestamp: base,
            action: .requested,
            volumeUUID: "11111111-2222-3333-4444-555555555555",
            volumeName: "Example Media",
            bsdName: "disk8s1",
            fileSystem: "ExFAT",
            durationMinutes: 15,
            expiresAt: base.addingTimeInterval(900),
            cameraMediaStructureDetected: false,
            requestedBy: "example-admin",
            requestingUID: 501,
            note: "Export approved deliverables",
            detail: "Example audit detail."
        )
    }

    func testAuditLogRefusesSymlinkedFile() throws {
        let (root, paths) = try auditFixture("AuditSymlinkFile")
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("unrelated.txt")
        try Data("keep".utf8).write(to: target)
        try FileManager.default.createDirectory(
            at: paths.auditURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: paths.auditURL, withDestinationURL: target)

        let audit = ProtectedAuditLog(paths: paths)
        XCTAssertThrowsError(try audit.append(exampleAuditEvent()))
        XCTAssertThrowsError(try audit.readRecent(limit: 10))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "keep")
    }

    func testAuditLogRefusesHardLinkedFile() throws {
        let (root, paths) = try auditFixture("AuditHardLink")
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("unrelated.txt")
        try Data("keep".utf8).write(to: target)
        try FileManager.default.createDirectory(
            at: paths.auditURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: target, to: paths.auditURL)

        XCTAssertThrowsError(try ProtectedAuditLog(paths: paths).append(exampleAuditEvent()))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "keep")
    }

    func testAuditLogRefusesSymlinkedDirectory() throws {
        let (root, paths) = try auditFixture("AuditSymlinkDirectory")
        defer { try? FileManager.default.removeItem(at: root) }
        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: elsewhere.path)
        try FileManager.default.createSymbolicLink(
            at: paths.auditURL.deletingLastPathComponent(), withDestinationURL: elsewhere)

        XCTAssertThrowsError(try ProtectedAuditLog(paths: paths).append(exampleAuditEvent()))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: elsewhere.appendingPathComponent(paths.auditURL.lastPathComponent).path))
        let mode = try FileManager.default.attributesOfItem(atPath: elsewhere.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o755)
    }

    func testAuditLogCreatesProtectedFileAndAppends() throws {
        let (root, paths) = try auditFixture("AuditCreate")
        defer { try? FileManager.default.removeItem(at: root) }
        let audit = ProtectedAuditLog(paths: paths)
        XCTAssertEqual(try audit.readRecent(limit: 10), [])
        try audit.append(exampleAuditEvent())
        try audit.append(exampleAuditEvent())
        XCTAssertEqual(try audit.readRecent(limit: 10).count, 2)
        let fileMode = try FileManager.default.attributesOfItem(atPath: paths.auditURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(fileMode?.intValue, 0o600)
        let folderMode = try FileManager.default.attributesOfItem(
            atPath: paths.auditURL.deletingLastPathComponent().path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(folderMode?.intValue, 0o750)
    }

    // MARK: - 0.2.0 recovery ownership

    private struct Harness {
        let root: URL
        let paths: ExceptionStoragePaths
        let store: FailingStore
        let audit: FailingAudit
        let disk: FakeDiskController
        let clock: TestClock

        init() {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("RecoveryTests-\(UUID().uuidString)", isDirectory: true)
            paths = ExceptionStoragePaths(
                stateURL: root.appendingPathComponent("state/active-exception.plist"),
                auditURL: root.appendingPathComponent("logs/exceptions.jsonl")
            )
            store = FailingStore(ProtectedExceptionStore(paths: paths))
            audit = FailingAudit(ProtectedAuditLog(paths: paths))
            disk = FakeDiskController()
            clock = TestClock(Date(timeIntervalSince1970: 1_700_000_000))
        }

        func manager() -> ExceptionManager {
            let clock = clock
            return ExceptionManager(store: store, audit: audit, disk: disk, now: { clock.date }, requireRoot: false)
        }

        func request(_ duration: ExceptionDuration = .sixtyMinutes) throws -> ExceptionRequest {
            try ExceptionRequest(volume: disk.volume, duration: duration, note: "Export approved deliverables")
        }

        func actions() throws -> [ExceptionAuditAction] {
            try ProtectedAuditLog(paths: paths).readRecent(limit: 100).map(\.action)
        }

        func details() throws -> [String] {
            try ProtectedAuditLog(paths: paths).readRecent(limit: 100).map(\.detail)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: root) }
    }

    private let caller = AuthenticatedCaller(uid: 501, username: "example-admin")

    private func begin(_ manager: ExceptionManager, _ request: ExceptionRequest) -> Result<HelperSnapshot, Error> {
        let done = expectation(description: "begin")
        var outcome: Result<HelperSnapshot, Error>!
        manager.begin(request: request, caller: caller) { outcome = $0; done.fulfill() }
        wait(for: [done], timeout: 2)
        return outcome
    }

    private func revoke(_ manager: ExceptionManager, _ id: UUID) -> HelperSnapshot? {
        let done = expectation(description: "revoke")
        var snapshot: HelperSnapshot?
        manager.revoke(requestID: id, caller: caller) { snapshot = try? $0.get(); done.fulfill() }
        wait(for: [done], timeout: 2)
        return snapshot
    }

    private func reconcile(_ manager: ExceptionManager) -> HelperSnapshot? {
        let done = expectation(description: "reconcile")
        var snapshot: HelperSnapshot?
        manager.reconcile { snapshot = try? $0.get(); done.fulfill() }
        wait(for: [done], timeout: 2)
        return snapshot
    }

    // B1: End Now on a busy disk is retried long before the original expiry.
    func testEndNowWhileBusyIsRetriedBeforeTheOriginalExpiry() throws {
        let h = Harness(); defer { h.cleanUp() }
        let manager = h.manager()
        let request = try h.request(.sixtyMinutes)
        _ = try begin(manager, request).get()

        h.disk.failReadOnly = true
        let pending = revoke(manager, request.requestID)
        XCTAssertEqual(pending?.activeException?.status, .expirationPending)
        XCTAssertEqual(pending?.activeException?.restorationCause, .administratorRevocation)

        h.clock.date = h.clock.date.addingTimeInterval(31)   // 59 minutes before expiry
        h.disk.failReadOnly = false
        XCTAssertNil(reconcile(manager)?.activeException)
        XCTAssertTrue(h.disk.volume.isReadOnly)
        XCTAssertNil(try h.store.read())
        XCTAssertEqual(try h.actions().last, .revoked)
    }

    func testEndNowPendingSurvivesAHelperRestart() throws {
        let h = Harness(); defer { h.cleanUp() }
        let request = try h.request(.sixtyMinutes)
        do {
            let first = h.manager()
            _ = try begin(first, request).get()
            h.disk.failReadOnly = true
            _ = revoke(first, request.requestID)
        }
        h.disk.failReadOnly = false
        h.clock.date = h.clock.date.addingTimeInterval(31)
        let second = h.manager()
        XCTAssertNil(reconcile(second)?.activeException)
        XCTAssertTrue(h.disk.volume.isReadOnly)
        XCTAssertEqual(try h.actions().last, .revoked)
    }

    func testRecordFromAnOlderHelperDecodesWithoutACause() throws {
        let h = Harness(); defer { h.cleanUp() }
        let request = try h.request(.sixtyMinutes)
        _ = try begin(h.manager(), request).get()
        let data = try Data(contentsOf: h.paths.stateURL)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("restorationCause"))
        XCTAssertNil(try h.store.read()?.restorationCause)
    }

    func testPendingRecordFromAnOlderHelperIsRetriedAndNotGivenACause() throws {
        let h = Harness(); defer { h.cleanUp() }
        let request = try h.request(.sixtyMinutes)
        _ = try begin(h.manager(), request).get()
        var legacy = try XCTUnwrap(h.store.read())
        legacy.status = .expirationPending        // as 0.1.7 left a busy End Now
        try h.store.write(legacy)

        XCTAssertNil(reconcile(h.manager())?.activeException)
        XCTAssertTrue(h.disk.volume.isReadOnly)
        XCTAssertTrue(try h.details().last?.contains("cause not recorded") ?? false)
    }

    // B2: a failed start keeps responsibility until protection is measured.
    func testFailedStateWriteAfterRemountRestoresReadOnly() throws {
        let h = Harness(); defer { h.cleanUp() }
        h.store.failWrites = [2]                   // the "active" write
        let result = begin(h.manager(), try h.request())
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertTrue(error.localizedDescription.contains("read-only again"))
        }
        XCTAssertTrue(h.disk.volume.isReadOnly)
        XCTAssertNil(try h.store.read())
        XCTAssertEqual(try h.actions().last, .failed)
    }

    func testFailedGrantAuditAndFailedRollbackStayPendingUntilRestored() throws {
        let h = Harness(); defer { h.cleanUp() }
        h.audit.failAppends = [2]                  // the "granted" entry
        h.disk.failReadOnly = true
        let manager = h.manager()
        XCTAssertThrowsError(try begin(manager, try h.request()).get()) { error in
            XCTAssertTrue(error.localizedDescription.contains("being restored"))
        }
        let pending = try XCTUnwrap(h.store.read())
        XCTAssertEqual(pending.status, .expirationPending)
        XCTAssertEqual(pending.restorationCause, .activationFailure)
        XCTAssertFalse(h.disk.volume.isReadOnly)

        h.disk.failReadOnly = false
        h.clock.date = h.clock.date.addingTimeInterval(31)
        XCTAssertNil(reconcile(manager)?.activeException)
        XCTAssertTrue(h.disk.volume.isReadOnly)
        XCTAssertEqual(try h.actions().last, .failed)
    }

    func testUnsavableRestorationIsHeldInMemoryAndBlocksNewExceptions() throws {
        let h = Harness(); defer { h.cleanUp() }
        h.store.failWrites = Set(2...50)
        h.disk.failReadOnly = true
        let manager = h.manager()
        XCTAssertThrowsError(try begin(manager, try h.request()).get())

        let snapshot = try XCTUnwrap(reconcile(manager))
        XCTAssertEqual(snapshot.activeException?.status, .expirationPending)
        XCTAssertNotNil(snapshot.storageProblem)
        XCTAssertTrue(manager.ownsException())

        XCTAssertThrowsError(try begin(manager, try h.request()).get()) { error in
            XCTAssertTrue(error.localizedDescription.contains("not starting new exceptions"))
        }
        XCTAssertEqual(h.disk.writableCount, 1, "no second writable transition")
    }

    func testPendingRecordIsRestoredBeforeANewGrant() throws {
        let h = Harness(); defer { h.cleanUp() }
        let old = try h.request()
        h.disk.failReadOnly = true
        h.audit.failAppends = [2]
        XCTAssertThrowsError(try begin(h.manager(), old).get())
        XCTAssertNotNil(try h.store.read())

        h.disk.failReadOnly = false
        h.clock.date = h.clock.date.addingTimeInterval(31)
        let restarted = h.manager()
        let fresh = try h.request()
        let granted = try begin(restarted, fresh).get()
        XCTAssertEqual(granted.activeException?.requestID, fresh.requestID)
        XCTAssertEqual(granted.activeException?.status, .active)
        XCTAssertEqual(try h.actions().suffix(3), [.failed, .requested, .granted])
    }

    func testRestoredButUnremovableRecordIsNeverHonouredAndNotRemountedAgain() throws {
        let h = Harness(); defer { h.cleanUp() }
        let manager = h.manager()
        _ = try begin(manager, try h.request(.fiveMinutes)).get()
        h.store.failRemoves = [1]
        h.clock.date = h.clock.date.addingTimeInterval(301)
        let snapshot = reconcile(manager)
        XCTAssertEqual(snapshot?.activeException?.status, .expirationPending, "not active, so the script enforces")
        XCTAssertTrue(h.disk.volume.isReadOnly)

        h.clock.date = h.clock.date.addingTimeInterval(31)
        XCTAssertNil(reconcile(manager)?.activeException)
        XCTAssertEqual(h.disk.readOnlyCount, 1, "already read-only: not unmounted again")
        XCTAssertEqual(h.disk.writableCount, 1)
    }

    func testInterruptedStartIsRestoredAtLaunch() throws {
        let h = Harness(); defer { h.cleanUp() }
        let manager = h.manager()
        _ = try begin(manager, try h.request()).get()
        var stuck = try XCTUnwrap(h.store.read())
        stuck.status = .activating                 // as if the helper died mid-start
        try h.store.write(stuck)

        XCTAssertNil(reconcile(h.manager())?.activeException)
        XCTAssertTrue(h.disk.volume.isReadOnly)
        XCTAssertEqual(try h.actions().last, .failed)
    }

    // B3: a replaced helper stays while it owns an exception.
    func testReplacedHelperExitsOnlyWithoutAnException() throws {
        XCTAssertTrue(HelperReplacementPolicy.shouldExit(replaced: true, ownsException: false))
        XCTAssertFalse(HelperReplacementPolicy.shouldExit(replaced: true, ownsException: true))
        XCTAssertFalse(HelperReplacementPolicy.shouldExit(replaced: false, ownsException: false))

        let h = Harness(); defer { h.cleanUp() }
        let manager = h.manager()
        XCTAssertFalse(manager.ownsException())
        let request = try h.request()
        _ = try begin(manager, request).get()
        XCTAssertTrue(manager.ownsException())
        _ = revoke(manager, request.requestID)
        XCTAssertFalse(manager.ownsException())
    }
}

private final class RecordingDiskutilRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private let output: CommandOutput
    private var storedRequests: [[String]] = []

    init(output: CommandOutput) {
        self.output = output
    }

    var requests: [[String]] { lock.withLock { storedRequests } }

    func run(_ executable: String, arguments: [String]) throws -> CommandOutput {
        XCTAssertEqual(executable, "/usr/sbin/diskutil")
        lock.withLock { storedRequests.append(arguments) }
        return output
    }
}

/// Wraps the real store and fails chosen calls (1-based, per method).
private final class FailingStore: ExceptionStateStoring, @unchecked Sendable {
    private let lock = NSLock()
    private let base: ProtectedExceptionStore
    private var writes = 0
    private var removes = 0
    private var failingWrites: Set<Int> = []
    private var failingRemoves: Set<Int> = []

    init(_ base: ProtectedExceptionStore) { self.base = base }

    var failWrites: Set<Int> {
        get { lock.withLock { failingWrites } }
        set { lock.withLock { failingWrites = newValue } }
    }
    var failRemoves: Set<Int> {
        get { lock.withLock { failingRemoves } }
        set { lock.withLock { failingRemoves = newValue } }
    }

    func read() throws -> ActiveException? { try base.read() }

    func write(_ active: ActiveException) throws {
        let fail = lock.withLock { writes += 1; return failingWrites.contains(writes) }
        if fail { throw FakeDiskError.storage }
        try base.write(active)
    }

    func remove() throws {
        let fail = lock.withLock { removes += 1; return failingRemoves.contains(removes) }
        if fail { throw FakeDiskError.storage }
        try base.remove()
    }
}

private final class FailingAudit: AuditAppending, @unchecked Sendable {
    private let lock = NSLock()
    private let base: ProtectedAuditLog
    private var appends = 0
    private var failingAppends: Set<Int> = []

    init(_ base: ProtectedAuditLog) { self.base = base }

    var logPath: String { base.logPath }
    var failAppends: Set<Int> {
        get { lock.withLock { failingAppends } }
        set { lock.withLock { failingAppends = newValue } }
    }

    func append(_ event: ExceptionAuditEvent) throws {
        let fail = lock.withLock { appends += 1; return failingAppends.contains(appends) }
        if fail { throw FakeDiskError.storage }
        try base.append(event)
    }

    func readRecent(limit: Int) throws -> [ExceptionAuditEvent] { try base.readRecent(limit: limit) }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var storedDate: Date

    init(_ date: Date) { storedDate = date }

    var date: Date {
        get { lock.withLock { storedDate } }
        set { lock.withLock { storedDate = newValue } }
    }
}

private final class FakeDiskController: DiskControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var storedVolume = ExternalVolume(
        bsdName: "disk8s1",
        parentWholeDisk: "disk8",
        name: "Example Media",
        volumeUUID: "11111111-2222-3333-4444-555555555555",
        fileSystem: "ExFAT",
        mountPoint: "/Volumes/Example_Media",
        size: 64_000_000_000,
        isReadOnly: true
    )
    private var shouldFailReadOnly = false
    private var writableCalls = 0
    private var readOnlyCalls = 0

    var writableCount: Int { lock.withLock { writableCalls } }
    var readOnlyCount: Int { lock.withLock { readOnlyCalls } }

    var volume: ExternalVolume { lock.withLock { storedVolume } }
    var failReadOnly: Bool {
        get { lock.withLock { shouldFailReadOnly } }
        set { lock.withLock { shouldFailReadOnly = newValue } }
    }

    func resolve(volumeUUID: String) throws -> ExternalVolume? {
        volume.volumeUUID == volumeUUID ? volume : nil
    }

    func remountWritable(volumeUUID: String) throws -> ExternalVolume {
        lock.withLock {
            writableCalls += 1
            storedVolume = replacingReadOnly(false)
            return storedVolume
        }
    }

    func remountReadOnly(volumeUUID: String) throws -> DiskProtectionResult {
        try lock.withLock {
            readOnlyCalls += 1
            if shouldFailReadOnly { throw FakeDiskError.busy }
            storedVolume = replacingReadOnly(true)
            return .protected(storedVolume)
        }
    }

    private func replacingReadOnly(_ readOnly: Bool) -> ExternalVolume {
        ExternalVolume(
            bsdName: storedVolume.bsdName,
            parentWholeDisk: storedVolume.parentWholeDisk,
            name: storedVolume.name,
            volumeUUID: storedVolume.volumeUUID,
            fileSystem: storedVolume.fileSystem,
            mountPoint: storedVolume.mountPoint,
            size: storedVolume.size,
            isReadOnly: readOnly
        )
    }
}

private enum FakeDiskError: LocalizedError {
    case busy
    case storage
    var errorDescription: String? {
        switch self {
        case .busy: "The example volume is busy."
        case .storage: "The example store is not writable."
        }
    }
}
