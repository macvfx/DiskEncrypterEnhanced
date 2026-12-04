import Foundation
import Security
import os

final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let manager: ExceptionManager
    /// Built once at start-up, while the helper's file still matches the
    /// running code. 0.1.2 looked up its own signature for every connection,
    /// and a helper whose file had been replaced by an app update then
    /// rejected every caller ("UNIX error exception: 8").
    private let appRequirement: String?

    init(manager: ExceptionManager, appRequirement: String?) {
        self.manager = manager
        self.appRequirement = appRequirement
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let uid = connection.effectiveUserIdentifier
        let pid = connection.processIdentifier
        // Stay on the version that is installed: an app update replaces this
        // file while the old process keeps running. The app retries. A helper
        // that owns an exception keeps serving instead: it is the one that
        // will restore protection, and the app must be able to see that.
        if ExecutableWatcher.shared.isReplaced, !manager.ownsException() {
            HelperLog.connections.notice("Rejected pid \(pid, privacy: .public): this helper was replaced by an update and is restarting")
            ExecutableWatcher.shared.exitIfReplaced(manager: manager)
            return false
        }
        guard geteuid() == 0 else {
            HelperLog.connections.error("Rejected pid \(pid, privacy: .public): the helper is not running as root")
            return false
        }
        guard AdminEligibility.isUserAdmin(uid: uid),
              let username = AdminEligibility.username(uid: uid)
        else {
            HelperLog.connections.error("Rejected pid \(pid, privacy: .public): uid \(uid, privacy: .public) is not an administrator")
            return false
        }
        guard let appRequirement else {
            HelperLog.connections.fault("Rejected pid \(pid, privacy: .public): the helper could not read its own Team ID at start-up")
            return false
        }

        // XPC checks the requirement against the caller's audit token and
        // drops any message from code that does not meet it.
        connection.setCodeSigningRequirement(appRequirement)
        connection.invalidationHandler = {
            HelperLog.connections.debug("Connection from pid \(pid, privacy: .public) ended")
        }
        connection.exportedInterface = NSXPCInterface(with: DiskEncrypterAccessHelperXPC.self)
        connection.exportedObject = HelperEndpoint(
            manager: manager,
            caller: AuthenticatedCaller(uid: uid, username: username)
        )
        connection.resume()
        return true
    }
}

private final class HelperEndpoint: NSObject, DiskEncrypterAccessHelperXPC {
    private let manager: ExceptionManager
    private let caller: AuthenticatedCaller

    init(manager: ExceptionManager, caller: AuthenticatedCaller) {
        self.manager = manager
        self.caller = caller
    }

    func snapshot(reply: @escaping (Data?, String?) -> Void) {
        manager.snapshot { result in Self.reply(result, to: reply) }
    }

    func auditHistory(limit: Int, reply: @escaping (Data?, String?) -> Void) {
        manager.auditHistory(limit: limit) { result in Self.reply(result, to: reply) }
    }

    func begin(requestData: Data, reply: @escaping (Data?, String?) -> Void) {
        do {
            let request = try Self.decoder.decode(ExceptionRequest.self, from: requestData)
            manager.begin(request: request, caller: caller) { result in Self.reply(result, to: reply) }
        } catch {
            reply(nil, "The exception request could not be decoded.")
        }
    }

    func revoke(requestID: String, reply: @escaping (Data?, String?) -> Void) {
        guard let id = UUID(uuidString: requestID) else {
            reply(nil, "The exception request identifier is invalid.")
            return
        }
        manager.revoke(requestID: id, caller: caller) { result in Self.reply(result, to: reply) }
    }

    private static func reply<Value: Encodable>(
        _ result: Result<Value, Error>,
        to callback: @escaping (Data?, String?) -> Void
    ) {
        switch result {
        case .success(let snapshot):
            do { callback(try encoder.encode(snapshot), nil) }
            catch { callback(nil, "The helper response could not be encoded.") }
        case .failure(let error):
            callback(nil, error.localizedDescription)
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

enum HelperLog {
    static let connections = Logger(subsystem: HelperConstants.machServiceName, category: "connections")
    static let lifecycle = Logger(subsystem: HelperConstants.machServiceName, category: "lifecycle")
}

enum CodeSignatureValidator {
    /// The helper's own Team ID. Read once at start-up only.
    static func ownTeamIdentifier() -> String? {
        var selfCode: SecCode?
        var status = SecCodeCopySelf([], &selfCode)
        guard status == errSecSuccess, let selfCode else {
            HelperLog.lifecycle.fault("SecCodeCopySelf failed: \(status, privacy: .public)")
            return nil
        }
        var staticCode: SecStaticCode?
        status = SecCodeCopyStaticCode(selfCode, [], &staticCode)
        guard status == errSecSuccess, let staticCode else {
            HelperLog.lifecycle.fault("SecCodeCopyStaticCode failed: \(status, privacy: .public)")
            return nil
        }
        var information: CFDictionary?
        status = SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: 1 << 1), &information)
        guard status == errSecSuccess,
              let team = (information as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              !team.isEmpty
        else {
            HelperLog.lifecycle.fault("Could not read the helper's Team ID: \(status, privacy: .public)")
            return nil
        }
        return team
    }
}

/// Notices when an app update replaces the helper's file, and exits between
/// requests so launchd (KeepAlive) starts the new helper. Never while it owns
/// an exception: a record in memory would be lost, and the old code can
/// still restore protection. It checks again on the next tick.
final class ExecutableWatcher: @unchecked Sendable {
    static let shared = ExecutableWatcher()

    private let path: String?
    private let original: FileIdentity?
    private var timer: DispatchSourceTimer?

    struct FileIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
        let modified: timespec

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.device == rhs.device && lhs.inode == rhs.inode
                && lhs.modified.tv_sec == rhs.modified.tv_sec
                && lhs.modified.tv_nsec == rhs.modified.tv_nsec
        }

        init?(path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
            modified = info.st_mtimespec
        }
    }

    private init() {
        path = Bundle.main.executableURL?.resolvingSymlinksInPath().path
        original = path.flatMap(FileIdentity.init(path:))
    }

    var isReplaced: Bool {
        guard let path, let original else { return false }
        return FileIdentity(path: path) != original
    }

    func start(manager: ExceptionManager) {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 30, repeating: 30)
        timer.setEventHandler { [weak self] in self?.exitIfReplaced(manager: manager) }
        timer.resume()
        self.timer = timer
    }

    func exitIfReplaced(manager: ExceptionManager) {
        guard isReplaced else { return }
        // Decide after the request in progress, on the state queue's terms
        guard HelperReplacementPolicy.shouldExit(replaced: true, ownsException: manager.ownsException()) else {
            if !loggedStaying {
                loggedStaying = true
                HelperLog.lifecycle.notice("Helper file was replaced by an update; staying until the exception ends")
            }
            return
        }
        manager.whenIdleWithoutException {
            HelperLog.lifecycle.notice("Helper file was replaced by an update; exiting so launchd starts the new helper")
            exit(0)
        }
    }

    private var loggedStaying = false

}
