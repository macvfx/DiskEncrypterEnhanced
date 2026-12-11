import Darwin
import Foundation

struct ExceptionStoragePaths: Sendable {
    let stateURL: URL
    let auditURL: URL

    static let live = ExceptionStoragePaths(
        stateURL: URL(fileURLWithPath: "/var/db/DiskEncrypter/active-exception.plist"),
        auditURL: URL(fileURLWithPath: "/Library/Logs/DiskEncrypter/exceptions.jsonl")
    )
}

/// The helper's exception state. A protocol so tests can make any call fail.
protocol ExceptionStateStoring: Sendable {
    func read() throws -> ActiveException?
    func write(_ active: ActiveException) throws
    func remove() throws
}

/// The helper's audit log. A protocol so tests can make any call fail.
protocol AuditAppending: Sendable {
    var logPath: String { get }
    func append(_ event: ExceptionAuditEvent) throws
    func readRecent(limit: Int) throws -> [ExceptionAuditEvent]
}

struct ProtectedExceptionStore: ExceptionStateStoring {
    let paths: ExceptionStoragePaths

    init(paths: ExceptionStoragePaths = .live) {
        self.paths = paths
    }

    func read() throws -> ActiveException? {
        guard FileManager.default.fileExists(atPath: paths.stateURL.path) else { return nil }
        return try PropertyListDecoder().decode(
            ActiveException.self,
            from: Data(contentsOf: paths.stateURL)
        )
    }

    func write(_ active: ActiveException) throws {
        try prepareDirectory(paths.stateURL.deletingLastPathComponent(), permissions: 0o700)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        let data = try encoder.encode(active)
        let temporaryURL = paths.stateURL.deletingLastPathComponent()
            .appendingPathComponent(".active-exception-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        guard FileManager.default.createFile(
            atPath: temporaryURL.path,
            contents: data,
            attributes: protectedAttributes(permissions: 0o600)
        ) else {
            throw ProtectedStoreError.couldNotCreateState
        }
        try FileManager.default.setAttributes(
            protectedAttributes(permissions: 0o600),
            ofItemAtPath: temporaryURL.path
        )
        guard rename(temporaryURL.path, paths.stateURL.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func remove() throws {
        guard FileManager.default.fileExists(atPath: paths.stateURL.path) else { return }
        try FileManager.default.removeItem(at: paths.stateURL)
    }

    private func prepareDirectory(_ url: URL, permissions: NSNumber) throws {
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: permissions]
        )
        try FileManager.default.setAttributes(
            protectedAttributes(permissions: permissions),
            ofItemAtPath: url.path
        )
    }

    private func protectedAttributes(permissions: NSNumber) -> [FileAttributeKey: Any] {
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: permissions]
        if geteuid() == 0 {
            attributes[.ownerAccountID] = 0
            attributes[.groupOwnerAccountID] = 0
        }
        return attributes
    }
}

enum ProtectedStoreError: LocalizedError {
    case couldNotCreateState
    var errorDescription: String? { "Could not create the protected active-exception state file." }
}

struct ProtectedAuditLog: AuditAppending {
    private static let maximumHistoryReadBytes: UInt64 = 2 * 1_024 * 1_024
    let paths: ExceptionStoragePaths
    var logPath: String { paths.auditURL.path }

    init(paths: ExceptionStoragePaths = .live) {
        self.paths = paths
    }

    func append(_ event: ExceptionAuditEvent) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        var line = try encoder.encode(event)
        line.append(0x0A)

        let handle = try openLog(flags: O_WRONLY | O_APPEND | O_CREAT)
        defer { try? handle.close() }
        try handle.write(contentsOf: line)
    }

    func readRecent(limit: Int) throws -> [ExceptionAuditEvent] {
        let boundedLimit = min(max(limit, 1), 1_000)
        let handle: FileHandle
        do {
            handle = try openLog(flags: O_RDONLY)
        } catch AuditLogError.notFound {
            return []
        }
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        let start = size > Self.maximumHistoryReadBytes
            ? size - Self.maximumHistoryReadBytes
            : 0
        try handle.seek(toOffset: start)
        guard var data = try handle.readToEnd(), !data.isEmpty else { return [] }

        if start > 0, let firstNewline = data.firstIndex(of: 0x0A) {
            data.removeSubrange(data.startIndex...firstNewline)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A, omittingEmptySubsequences: true)
            .suffix(boundedLimit)
            .compactMap { try? decoder.decode(ExceptionAuditEvent.self, from: Data($0)) }
    }

    // MARK: - Opening without following links

    /// The helper writes this log as root, so it never trusts the path: the
    /// folder and the file are opened without following a link, checked through
    /// their descriptors (real folder and single-link regular file, both owned
    /// by root), and permissions are set on the descriptors. A link, hard link
    /// or folder left there by anyone else cannot point the root helper at
    /// another file. /Library/Logs is root-only on current macOS; this is
    /// defence in depth.
    private func openLog(flags: Int32) throws -> FileHandle {
        let creating = flags & O_CREAT != 0
        let directory = try openDirectory(create: creating)
        defer { close(directory) }

        let name = paths.auditURL.lastPathComponent
        let descriptor = openat(directory, name, flags | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            if errno == ENOENT && !creating { throw AuditLogError.notFound }
            if errno == ELOOP { throw AuditLogError.unsafeLocation(paths.auditURL.path) }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        do {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard info.st_mode & S_IFMT == S_IFREG,
                  info.st_nlink == 1,
                  !Self.requireRoot || info.st_uid == 0
            else { throw AuditLogError.unsafeLocation(paths.auditURL.path) }
            if creating {
                try Self.protect(descriptor, permissions: 0o600)
            }
        } catch {
            close(descriptor)
            throw error
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// Opens the log folder, creating it when asked. It must be a real
    /// folder, not a link, and owned by root when the helper runs as root.
    /// A folder someone else made first is refused rather than taken over.
    private func openDirectory(create: Bool) throws -> Int32 {
        let url = paths.auditURL.deletingLastPathComponent()
        if create {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if mkdir(url.path, 0o750) != 0 && errno != EEXIST {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT && !create { throw AuditLogError.notFound }
            if errno == ELOOP || errno == ENOTDIR { throw AuditLogError.unsafeLocation(url.path) }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        do {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard info.st_mode & S_IFMT == S_IFDIR,
                  !Self.requireRoot || info.st_uid == 0
            else { throw AuditLogError.unsafeLocation(url.path) }
            if create {
                try Self.protect(descriptor, permissions: 0o750)
            }
        } catch {
            close(descriptor)
            throw error
        }
        return descriptor
    }

    private static var requireRoot: Bool { geteuid() == 0 }

    private static func protect(_ descriptor: Int32, permissions: mode_t) throws {
        if requireRoot, fchown(descriptor, 0, 0) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        if fchmod(descriptor, permissions) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

enum AuditLogError: LocalizedError {
    case notFound
    case unsafeLocation(String)

    var errorDescription: String? {
        switch self {
        case .notFound: "The protected exception audit log does not exist yet."
        case .unsafeLocation(let path): "The exception audit log at \(path) is a link, has extra links, or is not owned by root, so it was not used. An administrator should remove it; the helper creates it again."
        }
    }
}
