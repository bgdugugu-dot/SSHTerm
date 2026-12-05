import SwiftUI

@main
struct SSHTermApp: App {
    @StateObject private var store = HostStore()

    var body: some Scene {
        WindowGroup {
            HostListView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}
