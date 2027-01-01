import SwiftUI

@main
struct PosApp: App {
    @StateObject private var environment = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            RegisterView()
                .environmentObject(environment)
        }
    }
}
