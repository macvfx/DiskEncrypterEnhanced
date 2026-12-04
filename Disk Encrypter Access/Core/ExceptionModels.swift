import Foundation

enum ExceptionDuration: Int, CaseIterable, Codable, Identifiable, Sendable {
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case sixtyMinutes = 60

    var id: Int { rawValue }
    var title: String { rawValue == 60 ? "1 hour" : "\(rawValue) min" }
    var interval: TimeInterval { TimeInterval(rawValue * 60) }
}

struct ExceptionRequest: Codable, Equatable, Sendable {
    let requestID: UUID
    let volumeUUID: String
    let bsdName: String
    let volumeName: String
    let fileSystem: String
    let note: String
    let durationMinutes: Int

    init(volume: ExternalVolume, duration: ExceptionDuration, note: String) throws {
        guard let volumeUUID = volume.volumeUUID else { throw ExceptionValidationError.missingStableIdentifier }
        let cleaned = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw ExceptionValidationError.missingNote }
        guard cleaned.count >= HelperConstants.minimumReasonLength else {
            throw ExceptionValidationError.noteTooShort
        }
        guard cleaned.count <= 500 else { throw ExceptionValidationError.noteTooLong }

        requestID = UUID()
        self.volumeUUID = volumeUUID
        bsdName = volume.bsdName
        volumeName = volume.name
        fileSystem = volume.fileSystem
        self.note = cleaned
        durationMinutes = duration.rawValue
    }
}

/// Why protection is being restored. Records written before 0.2.0 have none.
enum RestorationCause: String, Codable, Sendable {
    case activationFailure
    case administratorRevocation
    case scheduledExpiry
}

enum ActiveExceptionStatus: String, Codable, Sendable {
    case activating
    case active
    case expirationPending
}

struct ActiveException: Codable, Equatable, Sendable {
    let requestID: UUID
    let volumeUUID: String
    var bsdName: String
    let volumeName: String
    let fileSystem: String
    let note: String
    let requestedBy: String
    let requestingUID: UInt32
    let startedAt: Date
    let expiresAt: Date
    let expiresAtEpoch: Int64
    var status: ActiveExceptionStatus
    var retryCount: Int
    var lastRetryAt: Date?
    var lastError: String?
    let cameraMediaStructureDetected: Bool?
    /// Set when restoration starts (0.2.0). Optional so older records decode.
    var restorationCause: RestorationCause? = nil
}

struct HelperSnapshot: Codable, Equatable, Sendable {
    let activeException: ActiveException?
    let auditLogPath: String
    /// The running helper's own version and build. Helpers before 0.1.2 do
    /// not send them, so both decode as nil.
    let helperVersion: String?
    let helperBuild: String?
    /// Set when the helper could not save its state and is holding a
    /// restoration in memory (0.2.0). It refuses new exceptions meanwhile.
    let storageProblem: String?

    init(
        activeException: ActiveException?,
        auditLogPath: String,
        helperVersion: String? = BuildInfo.version,
        helperBuild: String? = BuildInfo.build,
        storageProblem: String? = nil
    ) {
        self.activeException = activeException
        self.auditLogPath = auditLogPath
        self.helperVersion = helperVersion
        self.helperBuild = helperBuild
        self.storageProblem = storageProblem
    }
}

/// Version of the running program. The app reads its own Info.plist. The
/// helper has no Info.plist of its own: embedding one (0.1.2, 0.1.3) changed
/// its signing identifier, and launchd then refused to start it, because the
/// registered launch requirement names the original identifier. So the
/// helper reads the Info.plist of the app it was started from. Read once, at
/// start-up, so it describes the code that is running.
enum BuildInfo {
    static let version: String? = info["CFBundleShortVersionString"]
    static let build: String? = info["CFBundleVersion"]

    private static let info: [String: String] = {
        if let own = strings(Bundle.main.infoDictionary), own["CFBundleVersion"] != nil {
            return own
        }
        guard let executable = Bundle.main.executableURL else { return [:] }
        return enclosingAppInfo(for: executable)
    }()

    /// Info.plist strings of the nearest `.app` bundle that contains the file.
    static func enclosingAppInfo(for executable: URL) -> [String: String] {
        var url = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        while url.path != "/" {
            if url.pathExtension == "app" {
                return strings(Bundle(url: url)?.infoDictionary) ?? [:]
            }
            url.deleteLastPathComponent()
        }
        return [:]
    }

    private static func strings(_ dictionary: [String: Any]?) -> [String: String]? {
        dictionary?.compactMapValues { $0 as? String }
    }
}

/// After the app is replaced, launchd keeps running the helper it registered
/// before, until the helper is registered again. 0.1.1 shipped a fix that the
/// still-running 0.1.0 helper did not have.
enum HelperVersionCheck {
    static func isCurrent(appBuild: String?, helperBuild: String?) -> Bool {
        guard let appBuild, !appBuild.isEmpty else { return true }  // unknown app build: don't act
        return helperBuild == appBuild
    }
}

enum ExceptionValidationError: LocalizedError {
    case missingStableIdentifier
    case missingNote
    case noteTooShort
    case noteTooLong

    var errorDescription: String? {
        switch self {
        case .missingStableIdentifier: "The selected volume has no stable UUID and cannot receive an exception."
        case .missingNote: "Enter a reason for the exception."
        case .noteTooShort: "Enter at least \(HelperConstants.minimumReasonLength) characters for the reason."
        case .noteTooLong: "Keep the reason to 500 characters or fewer."
        }
    }
}

enum ExceptionAuditAction: String, Codable, Equatable, Sendable {
    case requested
    case granted
    case revoked
    case expired
    case expirationPending
    case denied
    case failed
}

struct ExceptionAuditEvent: Codable, Equatable, Sendable {
    let eventID: UUID
    let requestID: UUID
    let timestamp: Date
    let action: ExceptionAuditAction
    let volumeUUID: String
    let volumeName: String
    let bsdName: String
    let fileSystem: String
    let durationMinutes: Int
    let expiresAt: Date
    let cameraMediaStructureDetected: Bool
    let requestedBy: String
    let requestingUID: UInt32
    let note: String
    let detail: String
}
