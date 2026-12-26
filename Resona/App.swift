import SwiftUI

@main
struct ResonaApp: App {
    init() { UserDefaults.standard.register(defaults: ["English": true]) }
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
