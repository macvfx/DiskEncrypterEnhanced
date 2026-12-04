import SwiftUI
import ServiceManagement

@main
struct DiskEncrypterAccessApp: App {
    @StateObject private var model = AccessModel()

    init() {
        guard CommandLine.arguments.contains("--unregister-helper-for-update") else { return }
        do {
            try SMAppService.daemon(plistName: HelperConstants.daemonPlistName).unregister()
            print("Privileged helper unregistered. The app bundle can now be replaced.")
            exit(EXIT_SUCCESS)
        } catch {
            fputs("Could not unregister privileged helper: \(error.localizedDescription)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }

    var body: some Scene {
        WindowGroup("Disk Encrypter Access") {
            ContentView(model: model)
                .frame(minWidth: 680, minHeight: 650)
        }
        .defaultSize(width: 720, height: 680)
        .windowResizability(.contentMinSize)
        .commands {
            DiskEncrypterAccessCommands(model: model)
        }

        Window("Exception History", id: AppWindowID.history) {
            ExceptionHistoryView(model: model)
        }
        .defaultSize(width: 840, height: 580)

        Window("Disk Encrypter Access Help", id: AppWindowID.help) {
            HelpView()
        }
        .defaultSize(width: 680, height: 620)

        Window("About Disk Encrypter Access", id: AppWindowID.about) {
            AboutView()
        }
        .windowResizability(.contentSize)
    }
}
