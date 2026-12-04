import Darwin
import Foundation
import ServiceManagement

enum HelperStatus: Equatable, Sendable {
    /// Not asked yet: the window has just opened
    case checking
    case notInstalled
    case requiresApproval
    case unavailable(String)
    case ready
}

protocol PrivilegedExceptionServicing: Sendable {
    func status() async -> HelperStatus
    func register() async throws
    /// Unregister and register again, so launchd runs the helper bundled in
    /// this copy of the app rather than one registered by an older copy.
    func reregister() async throws
    func openApprovalSettings() async
    func snapshot() async throws -> HelperSnapshot
    func auditHistory(limit: Int) async throws -> [ExceptionAuditEvent]
    func begin(_ request: ExceptionRequest) async throws -> HelperSnapshot
    func revoke(requestID: UUID) async throws -> HelperSnapshot
}

final class XPCPrivilegedExceptionService: PrivilegedExceptionServicing, @unchecked Sendable {
    private let daemon = SMAppService.daemon(plistName: HelperConstants.daemonPlistName)

    func status() async -> HelperStatus {
        if let bundleError = bundledComponentError() {
            return .unavailable(bundleError)
        }
        return switch daemon.status {
        case .enabled: .ready
        case .requiresApproval: .requiresApproval
        case .notRegistered: .notInstalled
        case .notFound:
            // Some systems report notFound before the embedded daemon has
            // ever been registered. The bundle was verified above, so allow
            // registration and surface the detailed error from register().
            .notInstalled
        @unknown default: .unavailable("The privileged helper returned an unknown status.")
        }
    }

    func register() async throws {
        if let bundleError = bundledComponentError() {
            throw PrivilegedServiceError.registrationFailed(bundleError)
        }
        do {
            try daemon.register()
        } catch {
            throw Self.registrationError(from: error as NSError)
        }
    }

    func reregister() async throws {
        if let bundleError = bundledComponentError() {
            throw PrivilegedServiceError.registrationFailed(bundleError)
        }
        do {
            try await daemon.unregister()
        } catch {
            // Not registered is fine: register below either way
        }
        // macOS finishes removing the old job after unregister() returns. A
        // register() sent before then can be dropped without an error (0.1.5
        // testing: the helper was left unregistered). Wait for the removal,
        // then register and check that it took, a few times if needed.
        // 0.2.0 testing: the status can stay "enabled" well past 5 seconds,
        // and a register sent then is lost. AccessModel checks afterwards.
        await waitForStatus(timeout: 15) { $0 != .enabled }
        let plan = RegistrationRetry()
        for attempt in 1...plan.attempts {
            do {
                try daemon.register()
            } catch {
                throw Self.registrationError(from: error as NSError)
            }
            await waitForStatus(timeout: plan.settleSeconds) { $0 != .notRegistered && $0 != .notFound }
            if plan.isDone(after: daemon.status) { return }
            if attempt < plan.attempts {
                try? await Task.sleep(nanoseconds: UInt64(plan.pauseSeconds * 1_000_000_000))
            }
        }
        throw PrivilegedServiceError.registrationFailed(
            "macOS did not keep the helper registered. Click Register Privileged Helper, or see Troubleshooting in the README."
        )
    }

    /// Polls the daemon's status until the condition holds or time runs out.
    private func waitForStatus(timeout: TimeInterval, until condition: (SMAppService.Status) -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(daemon.status), Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    func openApprovalSettings() async {
        SMAppService.openSystemSettingsLoginItems()
    }

    // Time limits (SEC-09). The helper handles requests one at a time, and
    // starting or ending an exception runs several diskutil commands, each
    // limited to 60 seconds, so a status request may wait behind one.
    static let statusTimeout: TimeInterval = 120
    static let changeTimeout: TimeInterval = 300

    func snapshot() async throws -> HelperSnapshot {
        try await call(timeout: Self.statusTimeout) { proxy, reply in proxy.snapshot(reply: reply) }
    }

    func auditHistory(limit: Int = 500) async throws -> [ExceptionAuditEvent] {
        try await call(timeout: Self.statusTimeout) { proxy, reply in proxy.auditHistory(limit: limit, reply: reply) }
    }

    func begin(_ request: ExceptionRequest) async throws -> HelperSnapshot {
        let data = try Self.encoder.encode(request)
        return try await call(timeout: Self.changeTimeout) { proxy, reply in proxy.begin(requestData: data, reply: reply) }
    }

    func revoke(requestID: UUID) async throws -> HelperSnapshot {
        try await call(timeout: Self.changeTimeout) { proxy, reply in proxy.revoke(requestID: requestID.uuidString, reply: reply) }
    }

    private func bundledComponentError() -> String? {
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let plist = contents
            .appendingPathComponent("Library/LaunchDaemons", isDirectory: true)
            .appendingPathComponent(HelperConstants.daemonPlistName)
        let helper = contents
            .appendingPathComponent("Library/LaunchServices", isDirectory: true)
            .appendingPathComponent(HelperConstants.machServiceName)
        guard FileManager.default.fileExists(atPath: plist.path) else {
            return "The installed app is missing its bundled LaunchDaemon plist. Recopy the complete app to /Applications."
        }
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            return "The installed app is missing its bundled privileged helper executable. Recopy the complete app to /Applications."
        }
        return nil
    }

    static func registrationError(from error: NSError) -> PrivilegedServiceError {
        let operationNotPermitted = error.code == Int(EPERM)
        let serviceManagementPermission = error.domain == "SMAppServiceErrorDomain"
            && operationNotPermitted
        let posixPermission = error.domain == NSPOSIXErrorDomain
            && operationNotPermitted
        if serviceManagementPermission || posixPermission {
            return .approvalRequired
        }
        return .registrationFailed(
            "\(error.localizedDescription) [\(error.domain) code \(error.code)]"
        )
    }

    private func call<Value: Decodable>(
        timeout: TimeInterval,
        _ operation: @escaping (DiskEncrypterAccessHelperXPC, @escaping (Data?, String?) -> Void) -> Void
    ) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let once = ReplyOnce<Value>(continuation)
            let connection = NSXPCConnection(
                machServiceName: HelperConstants.machServiceName,
                options: .privileged
            )
            // A helper that never replies must not leave the app waiting forever
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.resume(.failure(PrivilegedServiceError.timedOut(Int(timeout))))
                connection.invalidate()
            }
            connection.remoteObjectInterface = NSXPCInterface(with: DiskEncrypterAccessHelperXPC.self)
            connection.invalidationHandler = {
                once.resume(.failure(PrivilegedServiceError.connectionLost))
            }
            connection.interruptionHandler = {
                once.resume(.failure(PrivilegedServiceError.connectionLost))
            }
            connection.resume()

            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
                once.resume(.failure(PrivilegedServiceError.helperFailed(error.localizedDescription)))
                connection.invalidate()
            }) as? DiskEncrypterAccessHelperXPC else {
                once.resume(.failure(PrivilegedServiceError.connectionLost))
                connection.invalidate()
                return
            }

            operation(proxy) { data, message in
                defer { connection.invalidate() }
                if let message {
                    once.resume(.failure(PrivilegedServiceError.helperFailed(message)))
                    return
                }
                guard let data else {
                    once.resume(.failure(PrivilegedServiceError.invalidReply))
                    return
                }
                do {
                    once.resume(.success(try Self.decoder.decode(Value.self, from: data)))
                } catch {
                    once.resume(.failure(PrivilegedServiceError.invalidReply))
                }
            }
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

private final class ReplyOnce<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?

    init(_ continuation: CheckedContinuation<Value, Error>) {
        self.continuation = continuation
    }

    func resume(_ result: Result<Value, Error>) {
        lock.lock()
        guard let continuation else {
            lock.unlock()
            return
        }
        self.continuation = nil
        lock.unlock()
        continuation.resume(with: result)
    }
}

/// How hard reregister() tries before giving up.
struct RegistrationRetry {
    var attempts = 3
    var settleSeconds: TimeInterval = 2
    var pauseSeconds: TimeInterval = 1

    /// Registered, or waiting for an administrator's approval, both count:
    /// only "not registered" means macOS dropped the request.
    func isDone(after status: SMAppService.Status) -> Bool {
        status == .enabled || status == .requiresApproval
    }
}

enum PrivilegedServiceError: LocalizedError {
    case approvalRequired
    case registrationFailed(String)
    case connectionLost
    case helperFailed(String)
    case invalidReply
    case timedOut(Int)

    /// The helper refused or dropped the connection, as opposed to answering
    /// with an error or being slow.
    var isUnreachable: Bool {
        switch self {
        case .connectionLost: true
        case .helperFailed(let detail): detail.localizedCaseInsensitiveContains("connection")
        default: false
        }
    }

    var isTimeout: Bool {
        if case .timedOut = self { true } else { false }
    }

    var errorDescription: String? {
        switch self {
        case .approvalRequired:
            "Administrator approval is required in System Settings > General > Login Items & Extensions."
        case .registrationFailed(let detail): "Could not register the privileged helper: \(detail)"
        case .connectionLost: "The privileged helper is not running or the connection was interrupted."
        case .helperFailed(let detail): detail
        case .invalidReply: "The privileged helper returned an invalid response."
        case .timedOut(let seconds):
            "The privileged helper did not answer within \(seconds) seconds. The disk may be busy: eject it, reconnect it and try again."
        }
    }
}
