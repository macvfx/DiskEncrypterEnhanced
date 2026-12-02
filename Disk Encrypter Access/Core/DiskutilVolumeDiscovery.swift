import Darwin
import Foundation

enum VolumeDiscoveryError: LocalizedError {
    case commandFailed(String)
    case invalidPropertyList

    var errorDescription: String? {
        switch self {
        case .commandFailed(let message): message
        case .invalidPropertyList: "diskutil returned data that could not be read."
        }
    }
}

struct CommandOutput {
    let status: Int32
    let stdout: Data
    let stderr: Data
}

protocol CommandRunning: Sendable {
    func run(_ executable: String, arguments: [String]) throws -> CommandOutput
}

struct CommandTimedOut: LocalizedError {
    let command: String
    let seconds: Int
    var errorDescription: String? {
        "\(command) did not finish within \(seconds) seconds and was stopped. The disk may be busy or not responding."
    }
}

/// Runs a command with a time limit (SEC-09). Output is read while the command
/// runs, so a command that writes a lot cannot fill its pipe and stall.
struct ProcessCommandRunner: CommandRunning {
    var timeout: TimeInterval = 60

    func run(_ executable: String, arguments: [String]) throws -> CommandOutput {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = stdout
        process.standardError = stderr

        let collected = CollectedOutput()
        let readers = DispatchGroup()
        for (pipe, isError) in [(stdout, false), (stderr, true)] {
            readers.enter()
            DispatchQueue.global().async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                collected.store(data, isError: isError)
                readers.leave()
            }
        }

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()

        if exited.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if exited.wait(timeout: .now() + 5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 5)
            }
            _ = readers.wait(timeout: .now() + 5)
            let name = ([URL(fileURLWithPath: executable).lastPathComponent] + arguments.prefix(1)).joined(separator: " ")
            throw CommandTimedOut(command: name, seconds: Int(timeout))
        }
        _ = readers.wait(timeout: .now() + 10)
        return CommandOutput(
            status: process.terminationStatus,
            stdout: collected.stdout,
            stderr: collected.stderr
        )
    }
}

private final class CollectedOutput: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var stdout = Data()
    private(set) var stderr = Data()

    func store(_ data: Data, isError: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if isError { stderr = data } else { stdout = data }
    }
}

struct DiskutilVolumeDiscovery: Sendable {
    private let runner: any CommandRunning

    init(runner: any CommandRunning = ProcessCommandRunner()) {
        self.runner = runner
    }

    func mountedUnencryptedExternalVolumes() async throws -> [ExternalVolume] {
        try await Task.detached(priority: .userInitiated) {
            try mountedUnencryptedExternalVolumesSync()
        }.value
    }

    func mountedUnencryptedExternalVolumesSync() throws -> [ExternalVolume] {
            // All disks, not only "external": a card in a built-in SD card slot is
            // internal to diskutil. parseVolumeInfo decides what is eligible.
            let listing = try runner.run("/usr/sbin/diskutil", arguments: ["list", "-plist"])
            guard listing.status == 0 else {
                throw VolumeDiscoveryError.commandFailed(Self.message(from: listing.stderr))
            }
            guard let root = try PropertyListSerialization.propertyList(
                from: listing.stdout,
                options: [],
                format: nil
            ) as? [String: Any],
                  let identifiers = root["AllDisks"] as? [String] else {
                throw VolumeDiscoveryError.invalidPropertyList
            }

            return try identifiers.compactMap { identifier in
                let output = try runner.run("/usr/sbin/diskutil", arguments: ["info", "-plist", identifier])
                guard output.status == 0,
                      let info = try? PropertyListSerialization.propertyList(
                        from: output.stdout,
                        options: [],
                        format: nil
                      ) as? [String: Any]
                else { return nil }
                return Self.parseVolumeInfo(info, identifier: identifier)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func parseVolumeInfo(_ info: [String: Any], identifier: String) -> ExternalVolume? {
        guard isRemovableOrExternal(info),
              bool(info["WholeDisk"]) == false,
              (info["BusProtocol"] as? String) != "Disk Image",
              let mountPoint = info["MountPoint"] as? String,
              mountPoint.hasPrefix("/Volumes/"),
              let name = info["VolumeName"] as? String,
              !name.isEmpty,
              let fileSystem = (info["FilesystemName"] ?? info["FilesystemType"]) as? String,
              !isEncrypted(info)
        else { return nil }

        let uuid = nonempty(info["VolumeUUID"] as? String)
        let parent = (info["ParentWholeDisk"] as? String) ?? identifier
        let size = (info["TotalSize"] as? NSNumber)?.int64Value
            ?? (info["Size"] as? NSNumber)?.int64Value
            ?? 0
        let writable = bool(info["Writable"]) ?? true

        return ExternalVolume(
            bsdName: identifier,
            parentWholeDisk: parent,
            name: name,
            volumeUUID: uuid,
            fileSystem: fileSystem,
            mountPoint: mountPoint,
            size: size,
            isReadOnly: !writable
        )
    }

    /// External disks and removable media, such as a card in a built-in SD card
    /// slot, which diskutil reports as internal. The Mac's own drive is neither.
    /// The helper uses the same rule, so the app never offers a volume the
    /// helper would refuse.
    static func isRemovableOrExternal(_ info: [String: Any]) -> Bool {
        if let value = bool(info["RemovableMediaOrExternalDevice"]) { return value }
        // Older diskutil output without that key
        return bool(info["Internal"]) == false || bool(info["RemovableMedia"]) == true
    }

    private static func isEncrypted(_ info: [String: Any]) -> Bool {
        ["FileVault", "Encrypted", "Encryption"].contains { bool(info[$0]) == true }
    }

    private static func bool(_ value: Any?) -> Bool? {
        (value as? NSNumber)?.boolValue
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    private static func message(from data: Data) -> String {
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text! : "diskutil failed."
    }
}
