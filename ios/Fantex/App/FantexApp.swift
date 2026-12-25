import SwiftUI

@main
struct FantexApp: App {
    @State private var container = AppContainer()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(container.session)
                .environment(container.realtime)
                .environment(container.playback)
                .environment(container.router)
                .environment(container.friends)
                .environment(container.communities)
        }
    }
}
