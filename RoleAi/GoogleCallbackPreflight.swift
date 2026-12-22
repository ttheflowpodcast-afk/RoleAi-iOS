import Foundation

/// GoogleSignIn raises an Objective-C exception when the installed app omits
/// the OAuth callback URL scheme. Check the actual installed Info.plist first,
/// including when a sideloading tool has re-packaged the app.
enum GoogleCallbackPreflight {
    static func supports(clientID: String, urlSchemes: [String]) -> Bool {
        let parts = clientID.split(separator: ".", omittingEmptySubsequences: false)
        guard clientID.hasSuffix(".apps.googleusercontent.com"),
              parts.count >= 4, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        let expected = parts.reversed().joined(separator: ".").lowercased()
        return urlSchemes.contains { $0.lowercased() == expected }
    }
}
