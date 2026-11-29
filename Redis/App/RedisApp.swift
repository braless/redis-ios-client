import SwiftUI

@main
struct RedisApp: App {
    @StateObject private var store = RedisStore()

    var body: some Scene {
        WindowGroup {
            Group {
                if store.isConnected {
                    BrowserView()
                } else {
                    ConnectionView()
                }
            }
            .environmentObject(store)
            .accentColor(.red)
            .task {
                await store.autoConnectIfConfigured()
            }
        }
    }
}
