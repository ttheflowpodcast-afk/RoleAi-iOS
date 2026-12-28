import SwiftUI
import UIKit

@main
struct ResonaApp: App {
    @UIApplicationDelegateAdaptor(StudioOrientation.self) private var orientation
    @StateObject private var account = GoogleAccount()
    @AppStorage("ResonaEntry103") private var completed = false
    @AppStorage("Appearance") private var appearance = "system"
    @Environment(\.accessibilityReduceMotion) private var reduced

    init() {
        UserDefaults.standard.register(defaults:[
            "Haptics":true, "HapticScale":0.85, "H1Compute":"CPU + ANE"
        ])
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if completed {
                    ContentView().transition(.opacity)
                } else {
                    Welcome {
                        Touch.tap(0.85)
                        withAnimation(reduced ? nil : .easeOut(duration:0.26)) { completed = true }
                    }.transition(.opacity)
                }
            }
            .scrollEdgeEffectStyle(.soft,for:.vertical)
            .environmentObject(account)
            .background(WindowAppearance(choice:.window(completed:completed, preference:appearance)))
        }
    }
}

// Apply one trait override to the hosting window, including presented sheets.
// Returning to System clears the override even with Settings still onscreen.
private struct WindowAppearance: UIViewRepresentable {
    let choice: StudioAppearance

    final class Probe: UIView {
        var style: UIUserInterfaceStyle = .unspecified
        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }
        func apply() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        switch choice {
        case .system: probe.style = .unspecified
        case .light: probe.style = .light
        case .dark: probe.style = .dark
        }
        probe.apply()
    }
}
