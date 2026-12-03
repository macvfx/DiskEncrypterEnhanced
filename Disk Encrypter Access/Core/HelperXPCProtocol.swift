import Foundation

enum HelperConstants {
    static let machServiceName = "com.macvfx.DiskEncrypterAccess.Helper"
    static let daemonPlistName = "com.macvfx.DiskEncrypterAccess.Helper.plist"
    static let appBundleIdentifier = "com.macvfx.DiskEncrypterAccess"
    static let minimumReasonLength = 10
    static let maximumDurationMinutes = 60

    /// Code requirement the app must meet to talk to the helper: this app's
    /// identifier, signed with a Developer ID or Apple certificate from the
    /// helper's own team. Checked by XPC on every message, from the
    /// connection's audit token, so it cannot be fooled by a reused PID.
    static func appCodeRequirement(teamIdentifier: String) -> String? {
        guard !teamIdentifier.isEmpty,
              teamIdentifier.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { return nil }
        return "identifier \"\(appBundleIdentifier)\" and anchor apple generic "
            + "and certificate leaf[subject.OU] = \"\(teamIdentifier)\""
    }
}

@objc protocol DiskEncrypterAccessHelperXPC {
    func snapshot(reply: @escaping (Data?, String?) -> Void)
    func auditHistory(limit: Int, reply: @escaping (Data?, String?) -> Void)
    func begin(requestData: Data, reply: @escaping (Data?, String?) -> Void)
    func revoke(requestID: String, reply: @escaping (Data?, String?) -> Void)
}
