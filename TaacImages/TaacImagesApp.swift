import SwiftUI

@main
struct TaacImagesApp: App {
    @State private var model = AppModel.live()
    /// Unit tests are hosted by the app: they get an empty window, so nothing starts the engine.
    private let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        Window("TaacImage", id: "main") {
            if !isHostingTests {
                RootView()
                    .environment(model)
                    .preferredColorScheme(.dark)
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                        model.stop()
                    }
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1280, height: 832)

        Settings {
            SettingsView()
                .environment(model)
                .preferredColorScheme(.dark)
        }
    }
}
