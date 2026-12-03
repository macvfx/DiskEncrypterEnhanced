import Foundation

let manager = ExceptionManager()
manager.start()

let teamIdentifier = CodeSignatureValidator.ownTeamIdentifier()
let delegate = HelperListenerDelegate(
    manager: manager,
    appRequirement: teamIdentifier.flatMap(HelperConstants.appCodeRequirement(teamIdentifier:))
)
ExecutableWatcher.shared.start(manager: manager)
HelperLog.lifecycle.notice("Helper started, team \(teamIdentifier ?? "unreadable", privacy: .public)")

let listener = NSXPCListener(machServiceName: HelperConstants.machServiceName)
listener.delegate = delegate
listener.resume()

withExtendedLifetime(delegate) {
    RunLoop.current.run()
}
