import SwiftUI
import UIKit
@preconcurrency import FirebaseCore
@preconcurrency import GoogleSignIn

@MainActor
final class RoleAiAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // A developer build without cloud configuration must still work offline.
        if FirebaseApp.app() == nil,
           let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
           let options = FirebaseOptions(contentsOfFile: path) {
            FirebaseApp.configure(options: options)
        }
        return true
    }
}

@main
struct RoleAiApp: App {
    @UIApplicationDelegateAdaptor(RoleAiAppDelegate.self) private var delegate
    @StateObject private var account = RoleAiAccount()

    init() { UserDefaults.standard.register(defaults: ["English": true]) }

    var body: some Scene {
        WindowGroup {
            RoleAiRoot()
                .environmentObject(account)
                .onOpenURL { url in _ = GIDSignIn.sharedInstance.handle(url) }
        }
    }
}
