import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct CielPhotoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Ciel Photo") {
            HStack(spacing: 0) {
                MoonPanel().frame(width: 390)
                Rectangle().fill(Theme.stroke).frame(width: 1)
                MapPanel()
            }
            .environmentObject(model)
            .background(Theme.bg)
            .preferredColorScheme(.dark)
            .frame(minWidth: 1100, minHeight: 760)
            .task { await model.run() }
        }
        .defaultSize(width: 1360, height: 880)
        .windowToolbarStyle(.unified(showsTitle: true))
    }
}
