import SwiftUI

@main
struct ResonaApp: App {
    @AppStorage("OpticalWelcomeComplete") private var completed = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    init() { UserDefaults.standard.register(defaults:["Haptics":true, "Appearance":"dark", "H1Compute":"CPU + ANE"]) }
    var body: some Scene {
        WindowGroup {
            if completed {
                ContentView()
            } else {
                Welcome {
                    Touch.tap(0.85)
                    withAnimation(reduced ? nil : .easeOut(duration:0.36)) { completed = true }
                }
            }
        }
    }
}
