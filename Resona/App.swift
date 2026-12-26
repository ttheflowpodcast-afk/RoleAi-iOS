import SwiftUI

@main
struct ResonaApp: App {
    @StateObject private var account = GoogleAccount()
    @AppStorage("ResonaEntry103") private var completed = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    init() { UserDefaults.standard.register(defaults:["Haptics":true,"HapticScale":0.85, "Appearance":"dark", "H1Compute":"CPU + ANE"]) }
    var body: some Scene {
        WindowGroup {
            if completed {
                ContentView().environmentObject(account)
            } else {
                Welcome {
                    Touch.tap(0.85)
                    withAnimation(reduced ? nil : .easeOut(duration:0.36)) { completed = true }
                }.environmentObject(account)
            }
        }
    }
}
