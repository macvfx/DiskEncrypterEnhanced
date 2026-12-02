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
}

struct HelperSnapshot: Codable, Equatable, Sendable {
    let activeException: ActiveException?
    let auditLogPath: String
    /// The running helper's own version and build. Helpers before 0.1.2 do
    /// not send them, so both decode as nil.
    let helperVersion: String?
    let helperBuild: String?

    init(
        activeException: ActiveException?,
        auditLogPath: String,
        helperVersion: String? = BuildInfo.version,
        helperBuild: String? = BuildInfo.build
    ) {
        self.activeException = activeException
        self.auditLogPath = auditLogPath
        self.helperVersion = helperVersion
        self.helperBuild = helperBuild
    }
}

/// Version of the running program: the app from its Info.plist, the helper
/// from the Info.plist embedded in its binary.
enum BuildInfo {
    static var version: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }
    static var build: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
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
