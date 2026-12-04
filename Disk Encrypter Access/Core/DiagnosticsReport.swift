import Foundation

/// A plain-text report for troubleshooting the helper: versions, launchd's
/// view of the helper job, and recent log lines from the app, the helper and
/// the system services that start it. Collected with the same read-only
/// commands an administrator would run in Terminal. It holds no exception
/// reasons, but log lines can name disks and accounts, so the user chooses
/// where it is saved.
struct DiagnosticsReport {
    struct Context: Sendable {
        let appVersion: String
        let helperSummary: String
        let helperStatus: String
        let exceptionSummary: String
    }

    static let helperLabel = "com.macvfx.DiskEncrypterAccess.Helper"
    static let logWindow = "2h"
    static let logPredicate = """
        subsystem BEGINSWITH "com.macvfx.DiskEncrypterAccess" \
        OR (process == "smd" AND eventMessage CONTAINS[c] "DiskEncrypterAccess") \
        OR (process == "launchd" AND eventMessage CONTAINS[c] "DiskEncrypterAccess")
        """
    static let enforcementScript = "/Library/Application Support/Custom/DiskEncrypter_Enhanced.sh"
    static let enforcementLog = "/var/log/diskencrypter.log"

    let runner: any CommandRunning

    init(runner: any CommandRunning = ProcessCommandRunner(timeout: 120)) {
        self.runner = runner
    }

    func collect(_ context: Context, now: Date = Date()) -> String {
        var sections: [(String, String)] = []
        sections.append(("Summary", """
            Created: \(ISO8601DateFormatter().string(from: now))
            macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
            \(context.appVersion)
            Helper: \(context.helperSummary)
            Registration: \(context.helperStatus)
            Exception: \(context.exceptionSummary)
            Enforcement script: \(enforcementVersion())
            """))
        sections.append(("launchd job (\(Self.helperLabel))", launchdJob()))
        sections.append(("Log, last \(Self.logWindow)", output(of: "/usr/bin/log", [
            "show", "--last", Self.logWindow, "--info", "--style", "compact", "--predicate", Self.logPredicate,
        ])))
        sections.append(("DiskEncrypter enforcement log, last 60 lines", output(of: "/usr/bin/tail", [
            "-n", "60", Self.enforcementLog,
        ])))
        return sections
            .map { "== \($0.0) ==\n\($0.1.trimmingCharacters(in: .whitespacesAndNewlines))\n" }
            .joined(separator: "\n")
    }

    /// Only the lines that say whether launchd can start the helper.
    private func launchdJob() -> String {
        let full = output(of: "/bin/launchctl", ["print", "system/\(Self.helperLabel)"])
        let wanted = ["state =", "program =", "parent bundle", "last exit", "runs =", "pid =", "spawn", "BTM", "error"]
        let lines = full.split(separator: "\n").filter { line in
            wanted.contains { line.localizedCaseInsensitiveContains($0) }
        }
        return lines.isEmpty ? full : lines.joined(separator: "\n")
    }

    private func enforcementVersion() -> String {
        guard let text = try? String(contentsOfFile: Self.enforcementScript, encoding: .utf8) else {
            return "not installed or not readable"
        }
        let line = text.split(separator: "\n").first { $0.contains("log_info \"Version: ") }
        return line.map { String($0).replacingOccurrences(of: "log_info", with: "").trimmingCharacters(in: .whitespaces) }
            ?? "version not found"
    }

    private func output(of executable: String, _ arguments: [String]) -> String {
        do {
            let result = try runner.run(executable, arguments: arguments)
            let text = String(decoding: result.stdout, as: UTF8.self)
            let errors = String(decoding: result.stderr, as: UTF8.self)
            if result.status != 0 {
                return "(exit \(result.status)) \(errors.isEmpty ? text : errors)"
            }
            return text.isEmpty ? "(no output)" : text
        } catch {
            return "(could not run: \(error.localizedDescription))"
        }
    }
}
