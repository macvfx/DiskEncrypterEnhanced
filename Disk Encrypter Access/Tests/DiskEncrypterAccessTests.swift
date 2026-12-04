import Security
import ServiceManagement
import XCTest
@testable import Disk_Encrypter_Access

final class DiskEncrypterAccessTests: XCTestCase {
    func testAdminGroupMatchingUsesSupplementaryGroups() {
        XCTAssertTrue(AdminEligibility.containsAdminGroup([20, 80, 204], adminGroupID: 80))
        XCTAssertFalse(AdminEligibility.containsAdminGroup([20, 61, 204], adminGroupID: 80))
    }

    func testServiceManagementPermissionErrorRequiresApproval() {
        let error = NSError(
            domain: "SMAppServiceErrorDomain",
            code: Int(EPERM),
            userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"]
        )

        guard case .approvalRequired = XPCPrivilegedExceptionService.registrationError(from: error) else {
            return XCTFail("Service Management permission errors must enter the approval flow.")
        }
    }

    func testRegistrationFailureIncludesDomainAndCode() {
        let error = NSError(
            domain: "ExampleRegistrationDomain",
            code: 108,
            userInfo: [NSLocalizedDescriptionKey: "Unable to read plist"]
        )

        guard case .registrationFailed(let detail) = XPCPrivilegedExceptionService.registrationError(from: error) else {
            return XCTFail("Unexpected registration error mapping.")
        }
        XCTAssertTrue(detail.contains("ExampleRegistrationDomain code 108"))
    }

    func testParsesMountedUnencryptedExternalVolume() throws {
        let info: [String: Any] = [
            "Internal": false,
            "WholeDisk": false,
            "BusProtocol": "USB",
            "MountPoint": "/Volumes/Example_Media",
            "VolumeName": "Example Media",
            "VolumeUUID": "11111111-2222-3333-4444-555555555555",
            "FilesystemName": "ExFAT",
            "ParentWholeDisk": "disk8",
            "TotalSize": 64_000_000_000 as NSNumber,
            "Writable": false,
        ]

        let volume = try XCTUnwrap(DiskutilVolumeDiscovery.parseVolumeInfo(info, identifier: "disk8s1"))
        XCTAssertEqual(volume.name, "Example Media")
        XCTAssertEqual(volume.parentWholeDisk, "disk8")
        XCTAssertTrue(volume.isReadOnly)
        XCTAssertTrue(volume.isEligible)
    }

    func testHelperVersionCheck() {
        XCTAssertTrue(HelperVersionCheck.isCurrent(appBuild: "10", helperBuild: "10"))
        XCTAssertFalse(HelperVersionCheck.isCurrent(appBuild: "10", helperBuild: "9"))
        // Helpers before 0.1.2 report no build: treat as outdated
        XCTAssertFalse(HelperVersionCheck.isCurrent(appBuild: "10", helperBuild: nil))
        // If the app's own build is unknown, do nothing
        XCTAssertTrue(HelperVersionCheck.isCurrent(appBuild: nil, helperBuild: nil))
    }

    func testAppCodeRequirementCompiles() throws {
        let text = try XCTUnwrap(HelperConstants.appCodeRequirement(teamIdentifier: "ABCDE12345"))
        XCTAssertTrue(text.contains(#"identifier "com.macvfx.DiskEncrypterAccess""#))
        XCTAssertTrue(text.contains(#"certificate leaf[subject.OU] = "ABCDE12345""#))
        var requirement: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(text as CFString, [], &requirement), errSecSuccess)
        XCTAssertNotNil(requirement)
    }

    func testAppCodeRequirementRefusesOddTeamIdentifiers() {
        XCTAssertNil(HelperConstants.appCodeRequirement(teamIdentifier: ""))
        XCTAssertNil(HelperConstants.appCodeRequirement(teamIdentifier: #"X" or anchor apple"#))
        XCTAssertNil(HelperConstants.appCodeRequirement(teamIdentifier: "ÄBCDE12345"))
    }

    func testUnreachableErrors() {
        XCTAssertTrue(PrivilegedServiceError.connectionLost.isUnreachable)
        XCTAssertTrue(PrivilegedServiceError.helperFailed("Couldn’t communicate with a helper application. The connection was invalidated.").isUnreachable)
        XCTAssertFalse(PrivilegedServiceError.helperFailed("The selected volume is disconnected.").isUnreachable)
        XCTAssertFalse(PrivilegedServiceError.timedOut(120).isUnreachable)
    }

    @MainActor
    func testUnreachableHelperIsRegisteredAgainOnce() async {
        let service = FakeService(failuresBeforeSuccess: 1)
        let model = AccessModel(service: service, currentUserIsAdmin: true)
        await model.refreshHelperState()
        XCTAssertEqual(service.reregisterCount, 1)
        XCTAssertEqual(model.helperReachable, true)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.helperUpdateMessage)
    }

    @MainActor
    func testHelperStillUnreachableAfterReregisterShowsManualSteps() async {
        let service = FakeService(failuresBeforeSuccess: 10)
        let model = AccessModel(service: service, currentUserIsAdmin: true)
        await model.refreshHelperState()
        await model.refreshHelperState()
        XCTAssertEqual(service.reregisterCount, 1, "re-register only once per launch")
        XCTAssertEqual(model.helperReachable, false)
        XCTAssertTrue(model.versionText.contains("Helper not reachable"))
        XCTAssertEqual(model.helperUpdateMessage, AccessModel.manualHelperUpdateMessage)
    }

    @MainActor
    func testFooterSaysCheckingUntilTheHelperAnswers() {
        let model = AccessModel(service: FakeService(failuresBeforeSuccess: 0), currentUserIsAdmin: true)
        XCTAssertNil(model.helperReachable)
        // Status is not ready yet, so only the app version shows
        XCTAssertFalse(model.versionText.contains("older"))
    }

    @MainActor
    func testHelperThatKeepsTimingOutIsNotReachable() async {
        // Fails the launch check and every confirm attempt after the re-register
        let service = FakeService(failuresBeforeSuccess: 20, failure: .timedOut(120))
        let model = AccessModel(service: service, currentUserIsAdmin: true, defaults: freshDefaults(), retryPause: 0)
        await model.refreshHelperState()
        XCTAssertEqual(service.reregisterCount, 1, "one automatic re-register, then the Reset Helper button")
        XCTAssertEqual(model.helperReachable, false)
        XCTAssertTrue(model.versionText.contains("Helper not reachable"))
        XCTAssertFalse(model.versionText.contains("older"))
        XCTAssertTrue(model.canResetHelper)
        XCTAssertEqual(model.helperUpdateMessage, AccessModel.manualHelperUpdateMessage)
    }

    func testHelperReadsVersionFromTheEnclosingApp() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Example.app", isDirectory: true)
        let services = app.appendingPathComponent("Contents/Library/LaunchServices", isDirectory: true)
        try FileManager.default.createDirectory(at: services, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.example.app",
            "CFBundleShortVersionString": "9.8.7",
            "CFBundleVersion": "65",
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let helper = services.appendingPathComponent("com.example.helper")
        try Data().write(to: helper)

        let info = BuildInfo.enclosingAppInfo(for: helper)
        XCTAssertEqual(info["CFBundleShortVersionString"], "9.8.7")
        XCTAssertEqual(info["CFBundleVersion"], "65")
        XCTAssertTrue(BuildInfo.enclosingAppInfo(for: root.appendingPathComponent("loose-tool")).isEmpty)
    }

    @MainActor
    func testWindowStartsCheckingWithoutARegisterButton() {
        let model = AccessModel(service: FakeService(failuresBeforeSuccess: 0), currentUserIsAdmin: true, defaults: freshDefaults())
        XCTAssertEqual(model.helperStatus, .checking)
        XCTAssertFalse(model.canResetHelper)
    }

    @MainActor
    func testNewAppBuildWithACurrentHelperIsRecordedWithoutRegisteringAgain() async throws {
        // 0.2.0 testing: registering a helper that already runs this build
        // removed launchd's job, and the register that followed was lost.
        let service = FakeService(failuresBeforeSuccess: 0)
        let defaults = freshDefaults()
        defaults.set("1", forKey: AccessModel.registeredBuildKey)
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: defaults)
        try XCTSkipIf(model.appBuild == nil, "test host has no build number")
        await model.refreshVolumes()
        XCTAssertEqual(service.reregisterCount, 0)
        XCTAssertEqual(defaults.string(forKey: AccessModel.registeredBuildKey), model.appBuild)
        XCTAssertEqual(model.helperReachable, true)
        XCTAssertNil(model.helperUpdateMessage)
    }

    @MainActor
    func testNewBuildWithACurrentHelperOwningAnExceptionShowsNoUpdateMessage() async throws {
        let service = FakeService(failuresBeforeSuccess: 0)
        service.activeException = sampleException()
        let defaults = freshDefaults()
        defaults.set("1", forKey: AccessModel.registeredBuildKey)
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: defaults)
        try XCTSkipIf(model.appBuild == nil, "test host has no build number")
        await model.refreshVolumes()
        XCTAssertEqual(service.reregisterCount, 0)
        XCTAssertNil(model.helperUpdateMessage, "the running helper is already this build")
    }

    @MainActor
    func testReregisterThatLeavesTheHelperUnregisteredRegistersItAgain() async throws {
        let service = FakeService(failuresBeforeSuccess: 0)
        service.helperBuild = "1"                       // older helper
        service.reregisterLeavesUnregistered = true     // as in 0.2.0 testing
        let defaults = freshDefaults()
        defaults.set("1", forKey: AccessModel.registeredBuildKey)
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: defaults, retryPause: 0)
        try XCTSkipIf(model.appBuild == nil, "test host has no build number")
        await model.refreshVolumes()
        XCTAssertEqual(service.reregisterCount, 1)
        XCTAssertEqual(service.registerCount, 1, "registered again when the status turned not registered")
        XCTAssertEqual(model.helperStatus, .ready)
        XCTAssertEqual(model.helperReachable, true)
        XCTAssertEqual(defaults.string(forKey: AccessModel.registeredBuildKey), model.appBuild)
    }

    @MainActor
    func testDiagnosticsReportRunsOnlyReadOnlyCommands() {
        let runner = RecordingRunner()
        let text = DiagnosticsReport(runner: runner).collect(DiagnosticsReport.Context(
            appVersion: "App 0.2.1 (17)", helperSummary: "0.2.1 (17)", helperStatus: "ready", exceptionSummary: "none"
        ))
        XCTAssertEqual(runner.executables, ["/bin/launchctl", "/usr/bin/log", "/usr/bin/tail"])
        XCTAssertTrue(runner.arguments[1].contains { $0.contains("com.macvfx.DiskEncrypterAccess") })
        XCTAssertTrue(text.contains("App 0.2.1 (17)"))
        XCTAssertTrue(text.contains("== Log, last 2h =="))
    }

    @MainActor
    func testNewAppBuildWithAnOlderHelperRegistersItAgainOnce() async throws {
        let service = FakeService(failuresBeforeSuccess: 0)
        service.helperBuild = "1"
        let defaults = freshDefaults()
        defaults.set("1", forKey: AccessModel.registeredBuildKey)
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: defaults, retryPause: 0)
        try XCTSkipIf(model.appBuild == nil, "test host has no build number")
        service.helperBuildAfterReregister = model.appBuild
        await model.refreshVolumes()
        XCTAssertEqual(service.reregisterCount, 1)
        XCTAssertEqual(defaults.string(forKey: AccessModel.registeredBuildKey), model.appBuild)
        XCTAssertEqual(model.helperReachable, true)

        // Next launch of the same build: nothing to do
        let again = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: defaults)
        await again.refreshVolumes()
        XCTAssertEqual(service.reregisterCount, 1)
    }

    // MARK: - 0.2.0: never replace a helper that owns an exception

    private func sampleException() -> ActiveException {
        let start = Date()
        return ActiveException(
            requestID: UUID(), volumeUUID: "11111111-2222-3333-4444-555555555555",
            bsdName: "disk8s1", volumeName: "Example Media", fileSystem: "ExFAT",
            note: "Export approved deliverables", requestedBy: "example-admin", requestingUID: 501,
            startedAt: start, expiresAt: start.addingTimeInterval(900),
            expiresAtEpoch: Int64(start.addingTimeInterval(900).timeIntervalSince1970),
            status: .active, retryCount: 0, lastRetryAt: nil, lastError: nil,
            cameraMediaStructureDetected: false
        )
    }

    @MainActor
    func testNewBuildLeavesAnOlderHelperThatOwnsAnExceptionAlone() async throws {
        let service = FakeService(failuresBeforeSuccess: 0)
        service.helperBuild = "1"
        service.activeException = sampleException()
        let defaults = freshDefaults()
        defaults.set("1", forKey: AccessModel.registeredBuildKey)
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: defaults)
        try XCTSkipIf(model.appBuild == nil, "test host has no build number")
        await model.refreshVolumes()
        XCTAssertEqual(service.reregisterCount, 0)
        XCTAssertEqual(model.helperUpdateMessage, AccessModel.helperBusyMessage)
        XCTAssertNotNil(model.activeException)
        XCTAssertEqual(defaults.string(forKey: AccessModel.registeredBuildKey), "1", "update still owed")
    }

    @MainActor
    func testNewBuildReregistersAHelperThatDoesNotAnswer() async throws {
        let service = FakeService(failuresBeforeSuccess: 1)
        service.activeException = sampleException()       // unknown to the app: no answer
        let defaults = freshDefaults()
        defaults.set("1", forKey: AccessModel.registeredBuildKey)
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: defaults)
        try XCTSkipIf(model.appBuild == nil, "test host has no build number")
        await model.refreshVolumes()
        XCTAssertEqual(service.reregisterCount, 1)
    }

    @MainActor
    func testResetHelperIsRefusedWhenTheHelperAnswersWithAnException() async {
        let service = FakeService(failuresBeforeSuccess: 0)
        service.activeException = sampleException()
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: freshDefaults())
        await model.resetHelper()
        XCTAssertEqual(service.reregisterCount, 0)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNotNil(model.activeException)
    }

    @MainActor
    func testResetHelperProceedsWhenTheHelperDoesNotAnswer() async {
        let service = FakeService(failuresBeforeSuccess: 1)
        service.activeException = sampleException()
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: freshDefaults())
        await model.resetHelper()
        XCTAssertEqual(service.reregisterCount, 1)
    }

    @MainActor
    func testExceptionIsKeptAndMarkedUnconfirmedWhenStatusChanges() async {
        let service = FakeService(failuresBeforeSuccess: 0)
        service.activeException = sampleException()
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: freshDefaults())
        await model.refreshHelperState()
        XCTAssertNotNil(model.activeException)
        XCTAssertFalse(model.activeExceptionUnconfirmed)

        service.setStatus(.requiresApproval)
        await model.refreshHelperState()
        XCTAssertNotNil(model.activeException, "never cleared while a disk may be writable")
        XCTAssertTrue(model.activeExceptionUnconfirmed)

        service.setStatus(.ready)
        await model.refreshHelperState()
        XCTAssertFalse(model.activeExceptionUnconfirmed)
    }

    @MainActor
    func testUpdateThatUnregisteredTheHelperRegistersItAgain() async throws {
        let service = FakeService(failuresBeforeSuccess: 0, status: .notInstalled)
        let defaults = freshDefaults()
        defaults.set("1", forKey: AccessModel.registeredBuildKey)
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: defaults)
        try XCTSkipIf(model.appBuild == nil, "test host has no build number")
        await model.refreshVolumes()
        XCTAssertEqual(service.registerCount, 1)
        XCTAssertEqual(service.reregisterCount, 0, "a fresh registration needs no second re-register")
        XCTAssertEqual(model.helperStatus, .ready)
        XCTAssertEqual(model.helperReachable, true)
        XCTAssertEqual(defaults.string(forKey: AccessModel.registeredBuildKey), model.appBuild)
    }

    @MainActor
    func testFirstInstallWaitsForTheRegisterButton() async {
        let service = FakeService(failuresBeforeSuccess: 0, status: .notInstalled)
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: true, defaults: freshDefaults())
        await model.refreshVolumes()
        XCTAssertEqual(service.registerCount, 0)
        XCTAssertEqual(model.helperStatus, .notInstalled)
    }

    @MainActor
    func testNonAdminNeverRegistersAutomatically() async {
        let service = FakeService(failuresBeforeSuccess: 0, status: .notInstalled)
        let defaults = freshDefaults()
        defaults.set("1", forKey: AccessModel.registeredBuildKey)
        let model = AccessModel(discovery: noDisks, service: service, currentUserIsAdmin: false, defaults: defaults)
        await model.refreshVolumes()
        XCTAssertEqual(service.registerCount, 0)
    }

    @MainActor
    func testStatusTimeoutRegistersTheHelperAgain() async {
        let service = FakeService(failuresBeforeSuccess: 1, failure: .timedOut(120))
        let model = AccessModel(service: service, currentUserIsAdmin: true, defaults: freshDefaults())
        await model.refreshHelperState()
        XCTAssertEqual(service.reregisterCount, 1)
        XCTAssertEqual(model.helperReachable, true)
    }

    @MainActor
    func testResetHelperWhenNotAnswering() async {
        // 1 launch check + 6 confirm attempts fail; Reset Helper then succeeds
        let service = FakeService(failuresBeforeSuccess: 7)
        let model = AccessModel(service: service, currentUserIsAdmin: true, defaults: freshDefaults(), retryPause: 0)
        await model.refreshHelperState()
        XCTAssertEqual(model.helperReachable, false)
        XCTAssertTrue(model.canResetHelper)
        await model.resetHelper()
        XCTAssertEqual(service.reregisterCount, 2)
        XCTAssertEqual(model.helperReachable, true)
        XCTAssertFalse(model.canResetHelper)
    }

    @MainActor
    func testSlowHelperOffersResetBeforeTheTimeout() async {
        let service = FakeService(failuresBeforeSuccess: 0, delay: 600_000_000)
        let model = AccessModel(service: service, currentUserIsAdmin: true, defaults: freshDefaults(), slowHelperDelay: 100_000_000)
        let refresh = Task { await model.refreshHelperState() }
        try? await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertTrue(model.helperIsSlow)
        XCTAssertTrue(model.canResetHelper)
        await refresh.value
        XCTAssertFalse(model.helperIsSlow)
        XCTAssertEqual(model.helperReachable, true)
    }

    private func freshDefaults() -> UserDefaults {
        let name = "DiskEncrypterAccessTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private var noDisks: DiskutilVolumeDiscovery {
        DiskutilVolumeDiscovery(runner: NoDisksRunner())
    }

    func testRegistrationRetryStopsOnlyWhenMacOSKeptTheHelper() {
        let plan = RegistrationRetry()
        XCTAssertTrue(plan.isDone(after: .enabled))
        XCTAssertTrue(plan.isDone(after: .requiresApproval))
        XCTAssertFalse(plan.isDone(after: .notRegistered))
        XCTAssertFalse(plan.isDone(after: .notFound))
        XCTAssertGreaterThan(plan.attempts, 1)
    }

    func testSnapshotFromOlderHelperHasNoVersion() throws {
        let json = #"{"auditLogPath":"/Library/Logs/DiskEncrypter/exceptions.jsonl"}"#
        let snapshot = try JSONDecoder().decode(HelperSnapshot.self, from: Data(json.utf8))
        XCTAssertNil(snapshot.activeException)
        XCTAssertNil(snapshot.helperBuild)
        XCTAssertNil(snapshot.helperVersion)
    }

    func testCommandRunnerStopsAHungCommand() {
        let runner = ProcessCommandRunner(timeout: 1)
        let started = Date()
        XCTAssertThrowsError(try runner.run("/bin/sleep", arguments: ["20"])) { error in
            XCTAssertTrue(error is CommandTimedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 8)
    }

    func testCommandRunnerReadsLargeOutputWithoutStalling() throws {
        // More than a pipe buffer on both streams: the old runner waited for
        // exit before reading, so a command like this could never finish.
        let runner = ProcessCommandRunner(timeout: 20)
        let output = try runner.run(
            "/bin/sh",
            arguments: ["-c", "head -c 300000 /dev/zero | tr '\\\\0' a; head -c 200000 /dev/zero | tr '\\\\0' b >&2"]
        )
        XCTAssertEqual(output.status, 0)
        XCTAssertEqual(output.stdout.count, 300_000)
        XCTAssertEqual(output.stderr.count, 200_000)
    }

    func testAcceptsCardInBuiltInSDSlot() throws {
        // A built-in SD card slot is internal to diskutil, but the card is
        // removable media. 0.1.0 rejected it, so it never appeared.
        let info: [String: Any] = [
            "Internal": true,
            "RemovableMedia": true,
            "Ejectable": true,
            "RemovableMediaOrExternalDevice": true,
            "WholeDisk": false,
            "BusProtocol": "Secure Digital",
            "MountPoint": "/Volumes/Example_Card",
            "VolumeName": "Example Card",
            "VolumeUUID": "22222222-3333-4444-5555-666666666666",
            "FilesystemName": "ExFAT",
            "ParentWholeDisk": "disk6",
            "Writable": false,
        ]
        let volume = try XCTUnwrap(DiskutilVolumeDiscovery.parseVolumeInfo(info, identifier: "disk6s1"))
        XCTAssertEqual(volume.name, "Example Card")
        XCTAssertTrue(volume.isEligible)
    }

    func testRejectsTheMacsOwnDrive() {
        let info: [String: Any] = [
            "Internal": true,
            "RemovableMedia": false,
            "Ejectable": false,
            "RemovableMediaOrExternalDevice": false,
            "WholeDisk": false,
            "BusProtocol": "Apple Fabric",
            "MountPoint": "/Volumes/Example_Data",
            "VolumeName": "Example Data",
            "VolumeUUID": "33333333-4444-5555-6666-777777777777",
            "FilesystemName": "APFS",
            "Writable": true,
        ]
        XCTAssertNil(DiskutilVolumeDiscovery.parseVolumeInfo(info, identifier: "disk3s5"))
    }

    func testRemovableRuleWithoutTheCombinedKey() {
        // Older diskutil output lacks RemovableMediaOrExternalDevice
        XCTAssertTrue(DiskutilVolumeDiscovery.isRemovableOrExternal(["Internal": false]))
        XCTAssertTrue(DiskutilVolumeDiscovery.isRemovableOrExternal(["Internal": true, "RemovableMedia": true]))
        XCTAssertFalse(DiskutilVolumeDiscovery.isRemovableOrExternal(["Internal": true, "RemovableMedia": false]))
        // The combined key wins when present
        XCTAssertFalse(DiskutilVolumeDiscovery.isRemovableOrExternal(["Internal": false, "RemovableMediaOrExternalDevice": false]))
    }

    func testRejectsEncryptedAndDiskImageVolumes() {
        let base: [String: Any] = [
            "Internal": false,
            "WholeDisk": false,
            "MountPoint": "/Volumes/Example_Archive",
            "VolumeName": "Example Archive",
            "VolumeUUID": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
            "FilesystemName": "APFS",
            "Writable": true,
        ]

        var encrypted = base
        encrypted["BusProtocol"] = "USB"
        encrypted["FileVault"] = true
        XCTAssertNil(DiskutilVolumeDiscovery.parseVolumeInfo(encrypted, identifier: "disk9s1"))

        var image = base
        image["BusProtocol"] = "Disk Image"
        XCTAssertNil(DiskutilVolumeDiscovery.parseVolumeInfo(image, identifier: "disk10s1"))
    }

    func testRequestRequiresAndTrimsAuditNote() throws {
        let volume = ExternalVolume(
            bsdName: "disk8s1",
            parentWholeDisk: "disk8",
            name: "Example Media",
            volumeUUID: "11111111-2222-3333-4444-555555555555",
            fileSystem: "ExFAT",
            mountPoint: "/Volumes/Example_Media",
            size: 64_000_000_000,
            isReadOnly: true
        )
        let request = try ExceptionRequest(
            volume: volume,
            duration: .fifteenMinutes,
            note: "  Export approved deliverables  "
        )

        XCTAssertEqual(request.note, "Export approved deliverables")
        XCTAssertEqual(request.durationMinutes, 15)
        XCTAssertThrowsError(try ExceptionRequest(volume: volume, duration: .fiveMinutes, note: ""))
        XCTAssertThrowsError(try ExceptionRequest(volume: volume, duration: .fiveMinutes, note: "Too short"))
        XCTAssertNoThrow(try ExceptionRequest(volume: volume, duration: .fiveMinutes, note: "Camera card"))
    }

    func testProtectedStateAndAuditRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskEncrypterAccessTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ExceptionStoragePaths(
            stateURL: root.appendingPathComponent("state/active-exception.plist"),
            auditURL: root.appendingPathComponent("logs/exceptions.jsonl")
        )
        let store = ProtectedExceptionStore(paths: paths)
        let audit = ProtectedAuditLog(paths: paths)
        let started = Date(timeIntervalSince1970: 1_700_000_000)
        let active = ActiveException(
            requestID: UUID(),
            volumeUUID: "11111111-2222-3333-4444-555555555555",
            bsdName: "disk8s1",
            volumeName: "Example Media",
            fileSystem: "ExFAT",
            note: "Export approved deliverables",
            requestedBy: "example-admin",
            requestingUID: 501,
            startedAt: started,
            expiresAt: started.addingTimeInterval(900),
            expiresAtEpoch: 1_700_000_900,
            status: .active,
            retryCount: 0,
            lastRetryAt: nil,
            lastError: nil,
            cameraMediaStructureDetected: true
        )

        try store.write(active)
        XCTAssertEqual(try store.read(), active)
        let stateMode = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: paths.stateURL.path)[.posixPermissions] as? NSNumber
        ).intValue & 0o777
        XCTAssertEqual(stateMode, 0o600)

        try audit.append(ExceptionAuditEvent(
            eventID: UUID(),
            requestID: active.requestID,
            timestamp: started,
            action: .granted,
            volumeUUID: active.volumeUUID,
            volumeName: active.volumeName,
            bsdName: active.bsdName,
            fileSystem: active.fileSystem,
            durationMinutes: 15,
            expiresAt: active.expiresAt,
            cameraMediaStructureDetected: true,
            requestedBy: active.requestedBy,
            requestingUID: active.requestingUID,
            note: active.note,
            detail: "Selected volume remounted writable."
        ))
        let lines = try String(contentsOf: paths.auditURL, encoding: .utf8)
            .split(separator: "\n")
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("\"action\":\"granted\""))
        XCTAssertTrue(lines[0].contains("\"bsdName\":\"disk8s1\""))
        XCTAssertTrue(lines[0].contains("\"cameraMediaStructureDetected\":true"))
        let auditMode = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: paths.auditURL.path)[.posixPermissions] as? NSNumber
        ).intValue & 0o777
        XCTAssertEqual(auditMode, 0o600)
    }

    func testHistoryGroupsEventsByRequestAndSortsNewestFirst() {
        let olderID = UUID()
        let newerID = UUID()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let events = [
            auditEvent(requestID: olderID, timestamp: base, action: .requested, volumeName: "Example Media"),
            auditEvent(requestID: newerID, timestamp: base.addingTimeInterval(60), action: .requested, volumeName: "Example Archive"),
            auditEvent(requestID: olderID, timestamp: base.addingTimeInterval(10), action: .expired, volumeName: "Example Media"),
            auditEvent(requestID: newerID, timestamp: base.addingTimeInterval(70), action: .revoked, volumeName: "Example Archive"),
        ]

        let records = ExceptionHistoryRecord.records(from: events)

        XCTAssertEqual(records.map(\.id), [newerID, olderID])
        XCTAssertEqual(records[0].action, .revoked)
        XCTAssertEqual(records[0].events.map(\.action), [.requested, .revoked])
        XCTAssertEqual(records[1].action, .expired)
    }

    private func auditEvent(
        requestID: UUID,
        timestamp: Date,
        action: ExceptionAuditAction,
        volumeName: String
    ) -> ExceptionAuditEvent {
        ExceptionAuditEvent(
            eventID: UUID(),
            requestID: requestID,
            timestamp: timestamp,
            action: action,
            volumeUUID: "11111111-2222-3333-4444-555555555555",
            volumeName: volumeName,
            bsdName: "disk8s1",
            fileSystem: "ExFAT",
            durationMinutes: 15,
            expiresAt: timestamp.addingTimeInterval(900),
            cameraMediaStructureDetected: false,
            requestedBy: "example-admin",
            requestingUID: 501,
            note: "Export approved deliverables",
            detail: "Example audit detail."
        )
    }
}

private final class FakeService: PrivilegedExceptionServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var failuresLeft: Int
    private let failure: PrivilegedServiceError
    private let delay: UInt64
    private(set) var reregisterCount = 0
    private(set) var registerCount = 0
    private var currentStatus: HelperStatus
    private var storedException: ActiveException?
    private var storedHelperBuild: String? = BuildInfo.build
    var helperBuildAfterReregister: String?
    var reregisterLeavesUnregistered = false

    var helperBuild: String? {
        get { lock.withLock { storedHelperBuild } }
        set { lock.withLock { storedHelperBuild = newValue } }
    }

    /// The exception the fake helper reports (0.2.0 recovery tests).
    var activeException: ActiveException? {
        get { lock.withLock { storedException } }
        set { lock.withLock { storedException = newValue } }
    }
    func setStatus(_ status: HelperStatus) { lock.withLock { currentStatus = status } }

    init(failuresBeforeSuccess: Int, failure: PrivilegedServiceError = .connectionLost, delay: UInt64 = 0, status: HelperStatus = .ready) {
        currentStatus = status
        failuresLeft = failuresBeforeSuccess
        self.failure = failure
        self.delay = delay
    }

    func status() async -> HelperStatus { lock.withLock { currentStatus } }
    func register() async throws {
        lock.withLock {
            registerCount += 1
            currentStatus = .ready
        }
    }
    func reregister() async throws {
        lock.withLock {
            reregisterCount += 1
            if let next = helperBuildAfterReregister { storedHelperBuild = next }
            if reregisterLeavesUnregistered {
                currentStatus = .notInstalled
                if storedHelperBuild != BuildInfo.build { storedHelperBuild = BuildInfo.build }
            }
        }
    }
    func openApprovalSettings() async {}
    func snapshot() async throws -> HelperSnapshot {
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        let fail = lock.withLock { () -> Bool in
            guard failuresLeft > 0 else { return false }
            failuresLeft -= 1
            return true
        }
        if fail { throw failure }
        return HelperSnapshot(activeException: activeException, auditLogPath: "/Library/Logs/DiskEncrypter/exceptions.jsonl", helperBuild: helperBuild)
    }
    func auditHistory(limit: Int) async throws -> [ExceptionAuditEvent] { [] }
    func begin(_ request: ExceptionRequest) async throws -> HelperSnapshot { try await snapshot() }
    func revoke(requestID: UUID) async throws -> HelperSnapshot { try await snapshot() }
}

private final class RecordingRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(String, [String])] = []
    var executables: [String] { lock.withLock { calls.map(\.0) } }
    var arguments: [[String]] { lock.withLock { calls.map(\.1) } }

    func run(_ executable: String, arguments: [String]) throws -> CommandOutput {
        lock.withLock { calls.append((executable, arguments)) }
        return CommandOutput(status: 0, stdout: Data("example output".utf8), stderr: Data())
    }
}

private struct NoDisksRunner: CommandRunning {
    func run(_ executable: String, arguments: [String]) throws -> CommandOutput {
        let empty: [String: Any] = ["AllDisksAndPartitions": [Any](), "AllDisks": [String](), "VolumesFromDisks": [String]()]
        let data = try PropertyListSerialization.data(fromPropertyList: empty, format: .xml, options: 0)
        return CommandOutput(status: 0, stdout: data, stderr: Data())
    }
}

// MARK: - Volume list refresh without Refresh (0.2.2)

@MainActor
final class VolumeRefreshTests: XCTestCase {
    private let cardUUID = "11111111-2222-3333-4444-555555555555"
    private let driveUUID = "66666666-7777-8888-9999-000000000000"

    private func makeModel(_ disks: ScriptedDisksRunner, service: FakeService = FakeService(failuresBeforeSuccess: 0)) -> AccessModel {
        let name = "VolumeRefreshTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return AccessModel(
            discovery: DiskutilVolumeDiscovery(runner: disks),
            service: service,
            currentUserIsAdmin: true,
            defaults: defaults,
            rescanDelay: 0,
            remountSettleDelay: 0
        )
    }

    private func exception(on volumeUUID: String) -> ActiveException {
        let start = Date()
        return ActiveException(
            requestID: UUID(), volumeUUID: volumeUUID,
            bsdName: "disk8s1", volumeName: "Example Media", fileSystem: "ExFAT",
            note: "Export approved deliverables", requestedBy: "example-admin", requestingUID: 501,
            startedAt: start, expiresAt: start.addingTimeInterval(900),
            expiresAtEpoch: Int64(start.addingTimeInterval(900).timeIntervalSince1970),
            status: .active, retryCount: 0, lastRetryAt: nil, lastError: nil,
            cameraMediaStructureDetected: false
        )
    }

    func testMountedVolumeAppearsAndIsSelectedWhenAlone() async {
        let disks = ScriptedDisksRunner()
        let model = makeModel(disks)
        await model.rescanVolumes()
        XCTAssertTrue(model.volumes.isEmpty)

        disks.mount("disk8s1", name: "Example Media", uuid: cardUUID)
        model.volumesMayHaveChanged()
        await model.waitForScheduledRescans()
        XCTAssertEqual(model.volumes.map(\.id), [cardUUID])
        XCTAssertEqual(model.selectedVolumeID, cardUUID)
    }

    func testUnmountRemovesTheVolumeAtOnceAndClearsTheSelection() async {
        let disks = ScriptedDisksRunner()
        disks.mount("disk8s1", name: "Example Media", uuid: cardUUID)
        disks.mount("disk9s1", name: "Shuttle", uuid: driveUUID)
        let model = makeModel(disks)
        await model.rescanVolumes()
        model.selectedVolumeID = cardUUID

        disks.unmount("disk8s1")
        model.volumeDidUnmount(mountPoint: "/Volumes/Example Media/")
        // Gone before any scan runs, so it cannot be requested
        XCTAssertEqual(model.volumes.map(\.id), [driveUUID])
        XCTAssertNotEqual(model.selectedVolumeID, cardUUID)

        await model.waitForScheduledRescans()
        XCTAssertEqual(model.volumes.map(\.id), [driveUUID])
    }

    func testBurstOfMountEventsScansOnce() async {
        let disks = ScriptedDisksRunner()
        let name = "VolumeRefreshTests.\(UUID().uuidString)"
        let model = AccessModel(
            discovery: DiskutilVolumeDiscovery(runner: disks),
            service: FakeService(failuresBeforeSuccess: 0),
            currentUserIsAdmin: true,
            defaults: UserDefaults(suiteName: name)!,
            rescanDelay: 200_000_000
        )
        disks.mount("disk8s1", name: "Card A", uuid: cardUUID)
        disks.mount("disk8s2", name: "Card B", uuid: driveUUID)
        for _ in 0..<5 { model.volumesMayHaveChanged() }
        await model.waitForScheduledRescans()
        XCTAssertEqual(disks.listCount, 1)
        XCTAssertEqual(model.volumes.count, 2)
    }

    func testExceptionThatExpiresRescansTheDisks() async {
        let disks = ScriptedDisksRunner()
        disks.mount("disk8s1", name: "Example Media", uuid: cardUUID, writable: true)
        let service = FakeService(failuresBeforeSuccess: 0)
        service.activeException = exception(on: cardUUID)
        let model = makeModel(disks, service: service)
        await model.rescanVolumes()
        await model.refreshHelperState()
        XCTAssertNotNil(model.activeException)
        XCTAssertEqual(model.volumes.first?.isReadOnly, false)

        // The helper expired it and remounted the volume read-only
        service.activeException = nil
        disks.mount("disk8s1", name: "Example Media", uuid: cardUUID, writable: false)
        await model.refreshHelperState()
        await model.waitForScheduledRescans()
        XCTAssertNil(model.activeException)
        XCTAssertEqual(model.volumes.first?.isReadOnly, true)
        XCTAssertEqual(model.exceptionEndCount, 1)
    }

    func testEndIsSeenWhenANewExceptionAlreadyReplacedTheOldOne() async {
        let disks = ScriptedDisksRunner()
        let service = FakeService(failuresBeforeSuccess: 0)
        service.activeException = exception(on: cardUUID)
        let model = makeModel(disks, service: service)
        await model.refreshHelperState()

        // A missed poll: the old exception ended and another started
        service.activeException = exception(on: driveUUID)
        await model.refreshHelperState()
        await model.waitForScheduledRescans()
        XCTAssertEqual(model.exceptionEndCount, 1)
        XCTAssertGreaterThanOrEqual(disks.listCount, 1)
    }

    func testEjectedExceptionVolumeIsReportedMissing() async {
        let disks = ScriptedDisksRunner()
        disks.mount("disk8s1", name: "Example Media", uuid: cardUUID, writable: true)
        let service = FakeService(failuresBeforeSuccess: 0)
        service.activeException = exception(on: cardUUID)
        let model = makeModel(disks, service: service)
        await model.rescanVolumes()
        await model.refreshHelperState()
        XCTAssertFalse(model.activeExceptionVolumeIsMissing)

        disks.unmount("disk8s1")
        model.volumeDidUnmount(mountPoint: "/Volumes/Example Media")
        await model.waitForScheduledRescans()
        XCTAssertNotNil(model.activeException, "the helper still owns it")
        XCTAssertTrue(model.activeExceptionVolumeIsMissing)
    }

    func testPollIsFasterNearExpiry() async {
        let service = FakeService(failuresBeforeSuccess: 0)
        let model = makeModel(ScriptedDisksRunner(), service: service)
        XCTAssertEqual(model.helperPollInterval, 5_000_000_000)

        let start = Date().addingTimeInterval(-899)
        service.activeException = ActiveException(
            requestID: UUID(), volumeUUID: cardUUID,
            bsdName: "disk8s1", volumeName: "Example Media", fileSystem: "ExFAT",
            note: "Export approved deliverables", requestedBy: "example-admin", requestingUID: 501,
            startedAt: start, expiresAt: start.addingTimeInterval(900),
            expiresAtEpoch: Int64(start.addingTimeInterval(900).timeIntervalSince1970),
            status: .active, retryCount: 0, lastRetryAt: nil, lastError: nil,
            cameraMediaStructureDetected: false
        )
        await model.refreshHelperState()
        XCTAssertEqual(model.helperPollInterval, 2_000_000_000)
    }
}

/// diskutil with volumes the test mounts and unmounts.
private final class ScriptedDisksRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var disks: [String: [String: Any]] = [:]
    private var lists = 0

    var listCount: Int { lock.withLock { lists } }

    func mount(_ identifier: String, name: String, uuid: String, writable: Bool = false) {
        let info: [String: Any] = [
            "RemovableMediaOrExternalDevice": true,
            "WholeDisk": false,
            "BusProtocol": "USB",
            "MountPoint": "/Volumes/\(name)",
            "VolumeName": name,
            "VolumeUUID": uuid,
            "FilesystemName": "ExFAT",
            "ParentWholeDisk": String(identifier[..<(identifier.lastIndex(of: "s") ?? identifier.endIndex)]),
            "TotalSize": 64_000_000_000 as NSNumber,
            "Writable": writable,
        ]
        lock.withLock { disks[identifier] = info }
    }

    func unmount(_ identifier: String) {
        lock.withLock { _ = disks.removeValue(forKey: identifier) }
    }

    func run(_ executable: String, arguments: [String]) throws -> CommandOutput {
        let plist: Any? = lock.withLock { () -> Any? in
            if arguments.first == "list" {
                lists += 1
                return ["AllDisks": disks.keys.sorted()] as [String: Any]
            }
            guard let identifier = arguments.last else { return nil }
            return disks[identifier]
        }
        // Like diskutil for a disk that went away between list and info
        guard let plist else { return CommandOutput(status: 1, stdout: Data(), stderr: Data()) }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        return CommandOutput(status: 0, stdout: data, stderr: Data())
    }
}
