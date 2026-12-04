import AppKit

/// Tells the model when mounted volumes change, so the list updates without
/// clicking Refresh: a volume mounted, unmounted (ejected or pulled) or
/// renamed, the Mac woke from sleep, or the app came to the front (a
/// fallback for anything missed while it was in the background).
///
/// One per app, whatever the number of windows: `start` does nothing once
/// it is running.
@MainActor
final class VolumeChangeMonitor {
    static let shared = VolumeChangeMonitor()

    private var observations: [(NotificationCenter, NSObjectProtocol)] = []

    func start(model: AccessModel) {
        guard observations.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter

        observe(workspace, NSWorkspace.didMountNotification) { [weak model] _ in
            model?.volumesMayHaveChanged()
        }
        observe(workspace, NSWorkspace.didRenameVolumeNotification) { [weak model] _ in
            model?.volumesMayHaveChanged()
        }
        observe(workspace, NSWorkspace.didUnmountNotification) { [weak model] path in
            guard let model else { return }
            if let path {
                model.volumeDidUnmount(mountPoint: path)
            } else {
                model.volumesMayHaveChanged()
            }
        }
        observe(workspace, NSWorkspace.didWakeNotification) { [weak model] _ in
            model?.volumesMayHaveChanged()
        }
        observe(NotificationCenter.default, NSApplication.didBecomeActiveNotification) { [weak model] _ in
            model?.volumesMayHaveChanged()
        }
    }

    func stop() {
        for (center, token) in observations { center.removeObserver(token) }
        observations.removeAll()
    }

    /// Calls `handler` on the main actor with the volume's path, when the
    /// notification names one.
    private func observe(
        _ center: NotificationCenter,
        _ name: Notification.Name,
        handler: @escaping @MainActor (String?) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { notification in
            let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            let path = url?.path
            MainActor.assumeIsolated { handler(path) }
        }
        observations.append((center, token))
    }
}
