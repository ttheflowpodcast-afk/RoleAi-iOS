import SwiftUI

@main
struct GuestApp: App {
    init() { UserDefaults.standard.register(defaults: ["English": true]) }
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
