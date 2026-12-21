import SwiftUI

@main
struct RoleAiApp: App {
    init() { UserDefaults.standard.register(defaults: ["English": true]) }
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
