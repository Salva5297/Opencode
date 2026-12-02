import SwiftUI

@main
struct OpencodeApp: App {
    @StateObject private var model = AppModel()

    init() {
        // The notification delegate has to be set and the background refresh
        // registered before the launch finishes; both are idempotent.
        PermissionNotifier.shared.configure(serverName: nil)
        BackgroundPermissionCheck.register()
        BackgroundPermissionCheck.schedule()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .task {
                    await model.bootstrap()
                }
        }
    }
}
