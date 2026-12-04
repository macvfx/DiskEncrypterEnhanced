import Foundation
import Combine
import os

enum ExceptionOperation: Equatable {
    case starting
    case ending
}

@MainActor
final class AccessModel: ObservableObject {
    @Published private(set) var volumes: [ExternalVolume] = []
    @Published var selectedVolumeID: String?
    @Published var duration: ExceptionDuration = .fifteenMinutes
    @Published var note = ""
    @Published private(set) var isRefreshing = false
    @Published private(set) var exceptionOperation: ExceptionOperation?
    @Published private(set) var errorMessage: String?
    @Published private(set) var helperStatus: HelperStatus = .checking
    @Published private(set) var activeException: ActiveException?
    @Published private(set) var auditEvents: [ExceptionAuditEvent] = []
    @Published private(set) var isLoadingHistory = false
    @Published private(set) var historyError: String?
    @Published private(set) var helperVersion: String?
    @Published private(set) var helperBuild: String?
    @Published private(set) var helperUpdateMessage: String?
    /// nil until the helper first answers; false after it refused, dropped
    /// or did not answer the last request.
    @Published private(set) var helperReachable: Bool?
    /// True when the helper has taken more than a few seconds to answer, so
    /// the window can offer Reset Helper instead of waiting for the timeout.
    @Published private(set) var helperIsSlow = false
    @Published private(set) var isResettingHelper = false
    /// True while the window shows an exception the helper has not confirmed
    /// since its status stopped being ready. Kept, never cleared, because a
    /// disk may still be writable.
    @Published private(set) var activeExceptionUnconfirmed = false
    /// The helper said it could not save its state (0.2.0 helpers).
    @Published private(set) var helperStorageProblem: String?
    /// Goes up each time an exception this window knew about ends (expired,
    /// revoked here or elsewhere, or replaced), so the history window can
    /// reload.
    @Published private(set) var exceptionEndCount = 0
    /// True once the first disk scan has finished, so an empty list before
    /// that is not read as "the volume was ejected".
    @Published private(set) var hasScannedVolumes = false
    private var snapshotInFlight = false
    /// Disk scans: one at a time. Events that arrive during a scan ask for
    /// one more scan after it, never a second scan alongside it.
    @Published private(set) var isScanningVolumes = false
    private var rescanRequested = false
    private var lastScanError: String?
    private var scheduledRescan: Task<Void, Never>?
    private var followUpRescan: Task<Void, Never>?
    let currentUserIsAdmin: Bool
    let appVersion = BuildInfo.version
    let appBuild = BuildInfo.build
    private var reregistrationAttempted = false

    private let discovery: DiskutilVolumeDiscovery
    private let service: any PrivilegedExceptionServicing
    private let defaults: UserDefaults
    private let slowHelperDelay: UInt64
    private let retryPause: UInt64
    private let rescanDelay: UInt64
    private let remountSettleDelay: UInt64
    private static let log = Logger(subsystem: "com.macvfx.DiskEncrypterAccess", category: "helper")

    /// The app build that last registered the helper with launchd.
    static let registeredBuildKey = "RegisteredHelperBuild"

    init(
        discovery: DiskutilVolumeDiscovery = DiskutilVolumeDiscovery(),
        service: any PrivilegedExceptionServicing = XPCPrivilegedExceptionService(),
        currentUserIsAdmin: Bool = AdminEligibility.currentUserIsAdmin(),
        defaults: UserDefaults = .standard,
        slowHelperDelay: UInt64 = 15_000_000_000,
        retryPause: UInt64 = 1_500_000_000,
        rescanDelay: UInt64 = 750_000_000,
        remountSettleDelay: UInt64 = 3_000_000_000
    ) {
        self.discovery = discovery
        self.service = service
        self.currentUserIsAdmin = currentUserIsAdmin
        self.defaults = defaults
        self.slowHelperDelay = slowHelperDelay
        self.retryPause = retryPause
        self.rescanDelay = rescanDelay
        self.remountSettleDelay = remountSettleDelay
    }

    var selectedVolume: ExternalVolume? {
        volumes.first { $0.id == selectedVolumeID }
    }

    var volumeSummary: String {
        switch volumes.count {
        case 0: "No mounted unencrypted external or removable volumes found."
        case 1: "1 mounted unencrypted external or removable volume found."
        default: "\(volumes.count) mounted unencrypted external or removable volumes found."
        }
    }

    var validationMessage: String? {
        if selectedVolume == nil { return "Select one volume." }
        if selectedVolume?.volumeUUID == nil { return "This volume has no stable UUID and cannot be safely excepted." }
        let cleanedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanedNote.isEmpty { return "A reason is required for the audit record." }
        if cleanedNote.count < HelperConstants.minimumReasonLength {
            return "Enter at least \(HelperConstants.minimumReasonLength) characters for the reason."
        }
        if cleanedNote.count > 500 { return "Keep the reason to 500 characters or fewer." }
        if !currentUserIsAdmin { return "Only an administrator can request an exception." }
        if activeException != nil { return "End the current exception before requesting another one." }
        if helperStatus == .checking { return "Checking the privileged helper…" }
        if helperStatus != .ready { return "Privileged helper approval is required before disk access can change." }
        if helperReachable == nil { return "Waiting for the privileged helper to answer…" }
        if helperReachable == false {
            return helperUpdateMessage ?? "The privileged helper is not answering. Click Refresh to try again."
        }
        if !helperIsCurrent {
            return helperUpdateMessage ?? "The privileged helper is older than this app. Reopen the app to update it."
        }
        return nil
    }

    /// False when the running helper comes from an older copy of the app.
    var helperIsCurrent: Bool {
        HelperVersionCheck.isCurrent(appBuild: appBuild, helperBuild: helperBuild)
    }

    var versionText: String {
        let app = "App \(appVersion ?? "?") (\(appBuild ?? "?"))"
        guard helperStatus == .ready else { return app }
        let helper = if helperReachable == nil {
            "Checking helper…"
        } else if helperReachable == false {
            "Helper not reachable"
        } else if helperBuild == nil {
            "Helper older than 0.1.2"
        } else {
            "Helper \(helperVersion ?? "?") (\(helperBuild ?? "?"))"
        }
        return "\(app) · \(helper)"
    }

    var canStartException: Bool {
        validationMessage == nil && !isRefreshing && exceptionOperation == nil
    }

    var helperStatusText: String {
        switch helperStatus {
        case .checking:
            "Checking the privileged helper…"
        case .notInstalled:
            "The bundled root helper must be registered before disk access can change."
        case .requiresApproval:
            "An administrator must approve the helper in System Settings > General > Login Items & Extensions."
        case .unavailable(let detail):
            detail
        case .ready:
            "The signed helper is approved. Requests are validated and recorded in the protected audit log."
        }
    }

    func refreshVolumes() async {
        isRefreshing = true
        errorMessage = nil
        defer { isRefreshing = false }
        // The helper's registration status answers at once; show it before
        // the disk scan, which can take a while, finishes.
        helperStatus = await service.status()
        async let helperWork: Void = refreshHelperAfterLaunch()
        await rescanVolumes()
        await helperWork
    }

    // MARK: - Volume changes

    /// Scans the disks and updates the list. Only the list: the helper is
    /// not asked anything. A call while a scan runs makes that scan run once
    /// more when it finishes, so the newest state always wins.
    func rescanVolumes() async {
        guard !isScanningVolumes else {
            rescanRequested = true
            return
        }
        isScanningVolumes = true
        defer { isScanningVolumes = false }
        repeat {
            rescanRequested = false
            do {
                setVolumes(try await discovery.mountedUnencryptedExternalVolumes())
                // A scan that works again clears its own earlier error,
                // never one from a helper request.
                if let lastScanError, errorMessage == lastScanError { errorMessage = nil }
                lastScanError = nil
            } catch {
                lastScanError = error.localizedDescription
                errorMessage = error.localizedDescription
            }
        } while rescanRequested
    }

    /// Asks for a scan soon. Calls that come close together (a camera card
    /// or a disk with several partitions mounts several volumes in a row)
    /// make one scan.
    func scheduleVolumeRescan() {
        scheduledRescan?.cancel()
        scheduledRescan = Task { [weak self, rescanDelay] in
            if rescanDelay > 0 { try? await Task.sleep(nanoseconds: rescanDelay) }
            guard !Task.isCancelled else { return }
            await self?.rescanVolumes()
        }
    }

    /// A volume was mounted or renamed, the Mac woke, or the app came to the
    /// front.
    func volumesMayHaveChanged() {
        scheduleVolumeRescan()
    }

    /// A volume was unmounted. Take it off the list now, so it cannot be
    /// selected for a request, then scan to confirm.
    func volumeDidUnmount(mountPoint: String) {
        let path = Self.normalized(mountPoint)
        let gone = volumes.filter { Self.normalized($0.mountPoint) == path }
        if !gone.isEmpty {
            setVolumes(volumes.filter { Self.normalized($0.mountPoint) != path })
        }
        scheduleVolumeRescan()
        // The helper owns what happens to an exception on an ejected volume;
        // ask it now instead of waiting for the next poll.
        if let activeException, gone.contains(where: { $0.volumeUUID == activeException.volumeUUID }) {
            Task { await refreshHelperState() }
        }
    }

    /// True when an exception is active but its volume is not mounted: it
    /// was ejected. The helper keeps the exception until it ends and then
    /// records the volume as disconnected.
    var activeExceptionVolumeIsMissing: Bool {
        guard hasScannedVolumes, !isScanningVolumes,
              let activeException, activeException.status == .active
        else { return false }
        return !volumes.contains { $0.volumeUUID == activeException.volumeUUID }
    }

    /// How long the window waits between helper checks. Shorter around the
    /// expiry time, so the end shows within a few seconds.
    var helperPollInterval: UInt64 {
        if let activeException,
           activeException.status == .expirationPending
            || activeException.expiresAt.timeIntervalSinceNow < 3 {
            return 2_000_000_000
        }
        return 5_000_000_000
    }

    /// Waits for scans that were asked for (tests).
    func waitForScheduledRescans() async {
        await scheduledRescan?.value
        await followUpRescan?.value
    }

    private func setVolumes(_ newVolumes: [ExternalVolume]) {
        volumes = newVolumes
        hasScannedVolumes = true
        if let selectedVolumeID, !volumes.contains(where: { $0.id == selectedVolumeID }) {
            self.selectedVolumeID = nil
        }
        if selectedVolumeID == nil, volumes.count == 1 {
            selectedVolumeID = volumes[0].id
        }
    }

    private static func normalized(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    /// Records the helper's exception. When one the window knew about is
    /// gone or replaced, the volume is being remounted read-only: scan now
    /// and again once the remount has settled, and let the history reload.
    /// Compares request IDs, so an end is seen even when a poll was missed
    /// and a new exception already took its place.
    private func setActiveException(_ new: ActiveException?) {
        let ended = activeException.map { $0.requestID != new?.requestID } ?? false
        activeException = new
        guard ended else { return }
        exceptionEndCount += 1
        scheduleVolumeRescan()
        followUpRescan?.cancel()
        followUpRescan = Task { [weak self, remountSettleDelay] in
            if remountSettleDelay > 0 { try? await Task.sleep(nanoseconds: remountSettleDelay) }
            guard !Task.isCancelled else { return }
            await self?.rescanVolumes()
        }
    }

    private func refreshHelperAfterLaunch() async {
        do {
            try await registerAgainAfterUpdate()
            guard helperStatus == .ready else {
                markExceptionUnconfirmed()
                return
            }
            // Ask the running helper before replacing it. One that owns an
            // exception is the one that will restore protection, so it stays
            // until the exception ends. One that does not answer can't
            // restore anything; registering again brings back an owner, and
            // the protected record survives for it.
            if let answer = await askHelper(within: slowHelperDelay) {
                apply(answer)
                helperReachable = true
                if helperIsCurrent {
                    // launchd already runs this build's helper, so its job is
                    // sound: nothing to register again (0.2.0 testing: doing
                    // it anyway removed the job and the register was lost).
                    if registeredBuildDiffers, let appBuild {
                        Self.log.notice("Helper already runs build \(appBuild, privacy: .public); recorded without registering again")
                        defaults.set(appBuild, forKey: Self.registeredBuildKey)
                    }
                } else if answer.activeException != nil {
                    Self.log.notice("Helper build \(self.helperBuild ?? "?", privacy: .public) owns an exception; updating it after the exception ends")
                    helperUpdateMessage = Self.helperBusyMessage
                    return
                }
            } else {
                Self.log.notice("Helper did not answer at launch; its state is unknown")
            }
            try await reregisterIfAppChanged()
            guard helperStatus == .ready else { return }
            apply(try await snapshotRecoveringHelper())
            try await updateHelperIfOutdated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Installing a new build makes macOS mark the helper "not registered"
    /// (0.1.6 testing: the background item was disabled before the new copy
    /// even opened). When this Mac registered the helper before, from a
    /// different build, and the user is an administrator, register it again
    /// without waiting for a click. A first install still needs the Register
    /// button, so the first registration stays a deliberate admin action;
    /// macOS still asks for approval if it wants to.
    private func registerAgainAfterUpdate() async throws {
        guard helperStatus == .notInstalled,
              currentUserIsAdmin,
              let appBuild,
              let previous = defaults.string(forKey: Self.registeredBuildKey),
              previous != appBuild,
              !reregistrationAttempted
        else { return }
        reregistrationAttempted = true
        Self.log.notice("Helper not registered after an update from build \(previous, privacy: .public); registering it")
        do {
            try await service.register()
        } catch PrivilegedServiceError.approvalRequired {
            helperStatus = .requiresApproval
            helperUpdateMessage = "The updated helper needs approval in System Settings > General > Login Items & Extensions."
            return
        }
        defaults.set(appBuild, forKey: Self.registeredBuildKey)
        // Give macOS a moment to enable the job
        for _ in 0..<10 {
            helperStatus = await service.status()
            if helperStatus != .notInstalled { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    private var registeredBuildDiffers: Bool {
        guard let appBuild else { return false }
        return defaults.string(forKey: Self.registeredBuildKey) != appBuild
    }

    static let helperBusyMessage = "A disk exception still uses the current helper. The helper updates after the exception ends."

    /// One status request that gives up after `nanoseconds`. nil means the
    /// helper did not answer in time, or refused: its state is unknown.
    private func askHelper(within nanoseconds: UInt64) async -> HelperSnapshot? {
        let service = self.service
        let once = AnswerOnce()
        return await withCheckedContinuation { continuation in
            Task {
                let snapshot = try? await service.snapshot()
                if once.claim() { continuation.resume(returning: snapshot) }
            }
            Task {
                try? await Task.sleep(nanoseconds: nanoseconds)
                if once.claim() { continuation.resume(returning: nil) }
            }
        }
    }

    private func markExceptionUnconfirmed() {
        if activeException != nil { activeExceptionUnconfirmed = true }
    }

    /// After registering, make sure launchd really runs the helper, and
    /// return its first answer. macOS can keep reporting the helper enabled
    /// for a while after unregister, and a register sent then does nothing:
    /// launchd's job is gone and nothing replaces it (0.2.0 testing). When
    /// the status turns "not registered", register once more.
    private func confirmHelperRunning(after action: String) async -> HelperSnapshot? {
        var registeredAgain = false
        for attempt in 1...6 {
            helperStatus = await service.status()
            if helperStatus == .notInstalled, !registeredAgain {
                registeredAgain = true
                Self.log.notice("Helper not registered after \(action, privacy: .public); registering it again")
                do {
                    try await service.register()
                } catch {
                    Self.log.error("Registering the helper again failed: \(error.localizedDescription, privacy: .public)")
                    if case PrivilegedServiceError.approvalRequired = error { helperStatus = .requiresApproval; return nil }
                }
                continue
            }
            if helperStatus == .ready, let answer = await askHelper(within: 3_000_000_000) {
                if attempt > 1 { Self.log.notice("Helper answered after \(action, privacy: .public), check \(attempt)") }
                return answer
            }
            if attempt < 6 { try? await Task.sleep(nanoseconds: retryPause) }
        }
        Self.log.error("Helper did not answer after \(action, privacy: .public); status \(String(describing: self.helperStatus), privacy: .public)")
        return nil
    }

    /// Replacing the app does not update launchd's job for the helper: it
    /// can keep pointing at the old copy, or at a background-item record
    /// macOS has since deleted, and then never starts the helper (0.1.4
    /// testing: "spawn failed", "BTM record not found"). Registering again
    /// fixes it, so do that once whenever this build differs from the build
    /// that last registered. Active exceptions are safe: the helper reloads
    /// them from its protected store when it starts.
    private func reregisterIfAppChanged() async throws {
        guard let appBuild,
              defaults.string(forKey: Self.registeredBuildKey) != appBuild,
              !reregistrationAttempted
        else { return }
        reregistrationAttempted = true
        Self.log.notice("New app build \(appBuild, privacy: .public): registering the helper again")
        do {
            try await service.reregister()
        } catch PrivilegedServiceError.approvalRequired {
            helperStatus = .requiresApproval
            helperUpdateMessage = "The updated helper needs approval in System Settings > General > Login Items & Extensions."
            return
        } catch {
            Self.log.error("Registering the helper again failed: \(error.localizedDescription, privacy: .public)")
        }
        if let answer = await confirmHelperRunning(after: "registering again for a new build") {
            apply(answer)
            helperReachable = true
            defaults.set(appBuild, forKey: Self.registeredBuildKey)
        }
    }

    func refreshHelperState() async {
        // Never stack status requests behind one that is still waiting
        guard !snapshotInFlight, !isRefreshing, !isResettingHelper else { return }
        let previous = activeException
        let status = await service.status()
        helperStatus = status
        guard status == .ready else {
            markExceptionUnconfirmed()
            return
        }
        do {
            // apply() schedules the disk scans when the exception ended
            apply(try await snapshotRecoveringHelper())
            if previous != nil, activeException == nil {
                // The helper waited for the exception to end before updating
                if helperUpdateMessage == Self.helperBusyMessage {
                    helperUpdateMessage = nil
                    await refreshHelperAfterLaunch()
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Reads the helper's state. When launchd reports the helper enabled but
    /// it refuses or drops the connection (an old helper process still
    /// running after the app was replaced), register again once and retry.
    /// Active exceptions are safe: the helper reloads them from its
    /// protected store when it starts.
    private func snapshotRecoveringHelper() async throws -> HelperSnapshot {
        snapshotInFlight = true
        let slowTimer = Task { [slowHelperDelay] in
            try await Task.sleep(nanoseconds: slowHelperDelay)
            if self.snapshotInFlight { self.helperIsSlow = true }
        }
        defer {
            snapshotInFlight = false
            slowTimer.cancel()
            helperIsSlow = false
        }
        do {
            let snapshot = try await service.snapshot()
            helperReachable = true
            return snapshot
        } catch let error as PrivilegedServiceError
                    where error.isUnreachable || (error.isTimeout && exceptionOperation == nil) {
            // A status request that times out while no change is running
            // here means launchd never started the helper.
            helperReachable = false
            guard !reregistrationAttempted else {
                helperUpdateMessage = Self.manualHelperUpdateMessage
                throw error
            }
            reregistrationAttempted = true
            Self.log.notice("Helper did not answer (\(error.localizedDescription, privacy: .public)); registering it again")
            do {
                try await service.reregister()
            } catch PrivilegedServiceError.approvalRequired {
                helperStatus = .requiresApproval
                helperUpdateMessage = "The updated helper needs approval in System Settings > General > Login Items & Extensions."
                throw PrivilegedServiceError.approvalRequired
            } catch {
                Self.log.error("Registering the helper again failed: \(error.localizedDescription, privacy: .public)")
            }
            if let snapshot = await confirmHelperRunning(after: "registering again for an unreachable helper") {
                helperReachable = true
                helperUpdateMessage = nil
                return snapshot
            }
            helperUpdateMessage = Self.manualHelperUpdateMessage
            throw error
        } catch {
            // Timed out or failed some other way: it did not answer
            helperReachable = false
            throw error
        }
    }

    static let manualHelperUpdateMessage = "The privileged helper is not answering. Click Reset Helper. If that doesn't help, see Troubleshooting in the README."

    /// Unregister and register the helper again, from the window. For when
    /// the helper is registered but launchd does not start it. Decided by
    /// the helper's own answer, not the window's copy: a helper that answers
    /// with an exception is never reset; one that does not answer may be.
    func resetHelper() async {
        errorMessage = nil
        if helperReachable != false, let answer = await askHelper(within: slowHelperDelay) {
            apply(answer)
            helperReachable = true
            if answer.activeException != nil {
                errorMessage = "The helper still owns an exception. End it before resetting the helper."
                return
            }
        }
        isResettingHelper = true
        defer { isResettingHelper = false }
        helperReachable = nil
        helperUpdateMessage = nil
        Self.log.notice("Reset Helper: registering the helper again")
        do {
            try await service.reregister()
        } catch PrivilegedServiceError.approvalRequired {
            helperStatus = .requiresApproval
            await service.openApprovalSettings()
            return
        } catch {
            Self.log.error("Reset Helper failed: \(error.localizedDescription, privacy: .public)")
        }
        if let answer = await confirmHelperRunning(after: "Reset Helper") {
            apply(answer)
            helperReachable = true
            if let appBuild { defaults.set(appBuild, forKey: Self.registeredBuildKey) }
        } else if helperStatus != .requiresApproval {
            helperReachable = false
            errorMessage = Self.manualHelperUpdateMessage
        }
    }

    /// Offer Reset Helper when the helper is registered but not answering.
    var diagnosticsContext: DiagnosticsReport.Context {
        let exception = activeException.map {
            "\($0.status.rawValue) on \($0.bsdName), expires \(ISO8601DateFormatter().string(from: $0.expiresAt))\(activeExceptionUnconfirmed ? " (unconfirmed)" : "")"
        } ?? "none"
        return DiagnosticsReport.Context(
            appVersion: "App \(appVersion ?? "?") (\(appBuild ?? "?"))",
            helperSummary: helperReachable == true
                ? "\(helperVersion ?? "?") (\(helperBuild ?? "?"))\(helperStorageProblem.map { "; storage problem: \($0)" } ?? "")"
                : (helperReachable == false ? "not reachable" : "not checked yet"),
            helperStatus: String(describing: helperStatus),
            exceptionSummary: exception
        )
    }

    /// resetHelper itself asks the helper first, so an exception the window
    /// still shows from before does not hide the button.
    var canResetHelper: Bool {
        helperStatus == .ready && exceptionOperation == nil
            && !isResettingHelper && (helperReachable == false || helperIsSlow)
    }

    private func apply(_ snapshot: HelperSnapshot) {
        setActiveException(snapshot.activeException)
        activeExceptionUnconfirmed = false
        helperStorageProblem = snapshot.storageProblem
        helperVersion = snapshot.helperVersion
        helperBuild = snapshot.helperBuild
    }

    /// After the app is replaced, launchd keeps running the helper registered
    /// by the old copy. Register again once, so it runs the bundled helper,
    /// but never while an exception is active: that helper still owns it.
    private func updateHelperIfOutdated() async throws {
        guard !helperIsCurrent else {
            helperUpdateMessage = nil
            return
        }
        if activeException != nil {
            helperUpdateMessage = Self.helperBusyMessage
            return
        }
        guard !reregistrationAttempted else {
            helperUpdateMessage = Self.manualHelperUpdateMessage
            return
        }
        reregistrationAttempted = true
        Self.log.notice("Helper build \(self.helperBuild ?? "?", privacy: .public) is older than the app; registering it again")
        do {
            try await service.reregister()
        } catch PrivilegedServiceError.approvalRequired {
            helperStatus = .requiresApproval
            helperUpdateMessage = "The updated helper needs approval in System Settings > General > Login Items & Extensions."
            return
        } catch {
            Self.log.error("Registering the helper again failed: \(error.localizedDescription, privacy: .public)")
        }
        if let answer = await confirmHelperRunning(after: "registering again for an older helper") {
            apply(answer)
            helperReachable = true
            if let appBuild { defaults.set(appBuild, forKey: Self.registeredBuildKey) }
        }
        helperUpdateMessage = helperIsCurrent ? nil : Self.manualHelperUpdateMessage
    }

    func startException() async {
        guard let volume = selectedVolume else { return }
        errorMessage = nil
        exceptionOperation = .starting
        defer { exceptionOperation = nil }
        do {
            let request = try ExceptionRequest(volume: volume, duration: duration, note: note)
            setActiveException(try await service.begin(request).activeException)
            note = ""
            await refreshVolumes()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func registerHelper() async {
        errorMessage = nil
        Self.log.notice("Register Privileged Helper clicked")
        do {
            try await service.register()
            if let appBuild { defaults.set(appBuild, forKey: Self.registeredBuildKey) }
            // Wait for launchd to start it, so the window doesn't need a relaunch
            if let answer = await confirmHelperRunning(after: "Register Privileged Helper") {
                apply(answer)
                helperReachable = true
            } else if helperStatus == .ready {
                apply(try await snapshotRecoveringHelper())
            }
        } catch PrivilegedServiceError.approvalRequired {
            helperStatus = .requiresApproval
            await service.openApprovalSettings()
        } catch {
            errorMessage = error.localizedDescription
            helperStatus = await service.status()
        }
    }

    func openApprovalSettings() async {
        await service.openApprovalSettings()
    }

    func loadAuditHistory() async {
        helperStatus = await service.status()
        guard helperStatus == .ready else {
            auditEvents = []
            historyError = "The privileged helper must be registered and approved to read protected history."
            return
        }
        isLoadingHistory = true
        historyError = nil
        defer { isLoadingHistory = false }
        do {
            auditEvents = try await service.auditHistory(limit: 500)
        } catch {
            historyError = error.localizedDescription
        }
    }

    func revokeException() async {
        guard let activeException else { return }
        errorMessage = nil
        exceptionOperation = .ending
        defer { exceptionOperation = nil }
        do {
            setActiveException(try await service.revoke(requestID: activeException.requestID).activeException)
            await refreshVolumes()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Lets exactly one of two racing tasks resume a continuation.
private final class AnswerOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            if claimed { return false }
            claimed = true
            return true
        }
    }
}
