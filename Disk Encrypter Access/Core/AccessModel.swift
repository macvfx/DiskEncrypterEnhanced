import Foundation
import Combine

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
    @Published private(set) var helperStatus: HelperStatus = .notInstalled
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
    let currentUserIsAdmin: Bool
    let appVersion = BuildInfo.version
    let appBuild = BuildInfo.build
    private var reregistrationAttempted = false

    private let discovery: DiskutilVolumeDiscovery
    private let service: any PrivilegedExceptionServicing

    init(
        discovery: DiskutilVolumeDiscovery = DiskutilVolumeDiscovery(),
        service: any PrivilegedExceptionServicing = XPCPrivilegedExceptionService(),
        currentUserIsAdmin: Bool = AdminEligibility.currentUserIsAdmin()
    ) {
        self.discovery = discovery
        self.service = service
        self.currentUserIsAdmin = currentUserIsAdmin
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
        do {
            async let found = discovery.mountedUnencryptedExternalVolumes()
            async let status = service.status()
            let (newVolumes, newStatus) = try await (found, status)
            volumes = newVolumes
            helperStatus = newStatus
            if newStatus == .ready {
                apply(try await snapshotRecoveringHelper())
                try await updateHelperIfOutdated()
            } else {
                activeException = nil
            }
            if let selectedVolumeID, !volumes.contains(where: { $0.id == selectedVolumeID }) {
                self.selectedVolumeID = nil
            }
            if selectedVolumeID == nil, volumes.count == 1 {
                selectedVolumeID = volumes[0].id
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshHelperState() async {
        let previous = activeException
        let status = await service.status()
        helperStatus = status
        guard status == .ready else {
            activeException = nil
            return
        }
        do {
            apply(try await snapshotRecoveringHelper())
            if previous != nil, activeException == nil {
                volumes = try await discovery.mountedUnencryptedExternalVolumes()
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
        do {
            let snapshot = try await service.snapshot()
            helperReachable = true
            return snapshot
        } catch let error as PrivilegedServiceError where error.isUnreachable {
            helperReachable = false
            guard !reregistrationAttempted else {
                helperUpdateMessage = Self.manualHelperUpdateMessage
                throw error
            }
            reregistrationAttempted = true
            do {
                try await service.reregister()
            } catch PrivilegedServiceError.approvalRequired {
                helperStatus = .requiresApproval
                helperUpdateMessage = "The updated helper needs approval in System Settings > General > Login Items & Extensions."
                throw PrivilegedServiceError.approvalRequired
            }
            // launchd starts the new helper on demand; give it a moment
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            helperStatus = await service.status()
            do {
                let snapshot = try await service.snapshot()
                helperReachable = true
                helperUpdateMessage = nil
                return snapshot
            } catch let retryError as PrivilegedServiceError where retryError.isUnreachable {
                helperUpdateMessage = Self.manualHelperUpdateMessage
                throw retryError
            }
        } catch {
            // Timed out or failed some other way: it did not answer
            helperReachable = false
            throw error
        }
    }

    static let manualHelperUpdateMessage = "The privileged helper could not be updated automatically. In System Settings > General > Login Items & Extensions, turn Disk Encrypter Access off and on under Allow in the Background, then reopen the app."

    private func apply(_ snapshot: HelperSnapshot) {
        activeException = snapshot.activeException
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
            helperUpdateMessage = "The privileged helper is older than this app. End the current exception, then reopen the app to update the helper."
            return
        }
        guard !reregistrationAttempted else {
            helperUpdateMessage = Self.manualHelperUpdateMessage
            return
        }
        reregistrationAttempted = true
        do {
            try await service.reregister()
        } catch PrivilegedServiceError.approvalRequired {
            helperStatus = .requiresApproval
            helperUpdateMessage = "The updated helper needs approval in System Settings > General > Login Items & Extensions."
            return
        }
        // launchd starts the new helper on demand; give it a moment
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        helperStatus = await service.status()
        if helperStatus == .ready {
            apply(try await service.snapshot())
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
            activeException = try await service.begin(request).activeException
            note = ""
            await refreshVolumes()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func registerHelper() async {
        errorMessage = nil
        do {
            try await service.register()
            helperStatus = await service.status()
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
            self.activeException = try await service.revoke(requestID: activeException.requestID).activeException
            await refreshVolumes()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
