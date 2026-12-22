import SwiftUI
import UIKit
import Combine
@preconcurrency import FirebaseCore
@preconcurrency import FirebaseAuth
@preconcurrency import GoogleSignIn
import GoogleSignInSwift

/// Firebase Auth is used only for optional account identity. Audio, models and
/// recordings never leave the existing on-device studio pipeline.
@MainActor
final class RoleAiAccount: ObservableObject {
    struct Profile: Equatable {
        let name: String
        let email: String?
    }

    @Published private(set) var profile: Profile?
    @Published private(set) var busy = false
    @Published private(set) var configured = false
    @Published private(set) var loaded = false
    @Published var failure: String?
    @Published private(set) var hasChosen: Bool = UserDefaults.standard.bool(forKey: "OptionalAccountChoiceV1")

    private var authListener: AuthStateDidChangeListenerHandle?

    func start() {
        guard !loaded else { return }
        loaded = true
        guard FirebaseApp.app() != nil,
              FirebaseApp.app()?.options.clientID != nil else { return }
        configured = true
        let auth = Auth.auth()
        show(auth.currentUser)
        authListener = auth.addStateDidChangeListener { [weak self] _, user in
            let value = user.map { Profile(name: $0.displayName ?? "", email: $0.email) }
            Task { @MainActor [weak self] in self?.profile = value }
        }
    }

    private func show(_ user: User?) {
        profile = user.map { Profile(name: $0.displayName ?? "", email: $0.email) }
    }

    func continueAsGuest() {
        guard !busy else { return }
        hasChosen = true
        UserDefaults.standard.set(true, forKey: "OptionalAccountChoiceV1")
        failure = nil
    }

    func signIn(english: Bool) async {
        guard !busy else { return }
        guard configured, let clientID = FirebaseApp.app()?.options.clientID else {
            failure = english ? "Google sign-in is unavailable in this build. You can continue as a guest." : "تسجيل Google غير متاح في هذه النسخة. يمكنك المتابعة كضيف."
            return
        }
        let callbackSchemes = (Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        guard GoogleCallbackPreflight.supports(clientID: clientID, urlSchemes: callbackSchemes) else {
            failure = english
                ? "This installed build is missing its Google sign-in callback. Reinstall an intact IPA or continue as a guest."
                : "تفتقد هذه النسخة المثبتة رابط العودة من تسجيل Google. أعد تثبيت IPA سليمًا أو تابع كضيف."
            return
        }
        guard let presenter = Self.presentingController() else {
            failure = english ? "Please try again." : "يرجى المحاولة مجددًا."
            return
        }

        busy = true
        failure = nil
        defer { busy = false }
        do {
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            guard let token = result.user.idToken?.tokenString else {
                failure = english ? "Google did not return a sign-in token. Please try again." : "لم يُرجع Google رمز تسجيل الدخول. حاول مجددًا."
                return
            }
            let credential = GoogleAuthProvider.credential(withIDToken: token, accessToken: result.user.accessToken.tokenString)
            let response = try await Auth.auth().signIn(with: credential)
            show(response.user)
            hasChosen = true
            UserDefaults.standard.set(true, forKey: "OptionalAccountChoiceV1")
        } catch {
            let nsError = error as NSError
            // Google's SDK cancellation is not a failure.
            if nsError.domain == "com.google.GIDSignIn" && nsError.code == -5 { return }
            // Do not expose raw OAuth errors, tokens, or account identifiers.
            failure = english ? "Unable to sign in. Check your internet connection and try again, or continue as a guest." : "تعذّر تسجيل الدخول. تحقق من الإنترنت وأعد المحاولة، أو تابع كضيف."
        }
    }

    func signOut(english: Bool) {
        guard configured, !busy else { return }
        failure = nil
        do {
            try Auth.auth().signOut()
            GIDSignIn.sharedInstance.signOut()
            profile = nil
            continueAsGuest()
        } catch {
            failure = english ? "Unable to sign out. Please try again." : "تعذّر تسجيل الخروج. حاول مجددًا."
        }
    }

    /// Delete only the Firebase account, never the on-device studio files.
    func deleteAccount(english: Bool) async {
        guard configured, !busy, let user = Auth.auth().currentUser else { return }
        busy = true
        failure = nil
        defer { busy = false }
        do {
            try await user.delete()
            GIDSignIn.sharedInstance.signOut()
            profile = nil
            hasChosen = true
            UserDefaults.standard.set(true, forKey: "OptionalAccountChoiceV1")
        } catch {
            failure = english ? "Account deletion failed. Sign out, sign back in, and try again." : "تعذّر حذف الحساب. سجّل الخروج ثم الدخول مجددًا وحاول مرة أخرى."
        }
    }

    private static func presentingController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = scenes.filter({ $0.activationState == .foregroundActive })
            .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return nil }
        var current = root
        while let next = current.presentedViewController, !next.isBeingDismissed { current = next }
        return current
    }
}

struct RoleAiRoot: View {
    @EnvironmentObject private var account: RoleAiAccount
    @AppStorage("Appearance") private var appearance = "system"
    @AppStorage("English") private var english = true

    var body: some View {
        Group {
            if account.loaded && (account.hasChosen || account.profile != nil) {
                ContentView()
            } else {
                AccountWelcome()
            }
        }
        .preferredColorScheme(appearance == "system" ? nil : appearance == "dark" ? .dark : .light)
        .environment(\.layoutDirection, english ? .leftToRight : .rightToLeft)
        .task { account.start() }
    }
}

private struct AccountWelcome: View {
    @EnvironmentObject private var account: RoleAiAccount
    @AppStorage("English") private var english = true
    @Environment(\.colorScheme) private var scheme
    private func tr(_ ar: String, _ en: String) -> String { english ? en : ar }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                Spacer(minLength: 28)
                Image(systemName: "waveform")
                    .font(.system(size: 58, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 112, height: 112)
                    .glassEffect(.regular, in: .rect(cornerRadius: 30))
                    .accessibilityHidden(true)
                VStack(spacing: 10) {
                    Text("RoleAi").font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text(tr("مرحبًا بك في استوديو الصوت","Your voice studio"))
                        .font(.title2.weight(.semibold))
                    Text(tr("حساب Google اختياري. التسجيلات والمعالجة تبقى على جهازك.", "Google sign-in is optional. Your recordings and voice processing stay on your device."))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: 18) {
                    GoogleSignInButton(scheme: scheme == .dark ? .dark : .light, style: .wide) {
                        Task { @MainActor in await account.signIn(english: english) }
                    }
                    .frame(height: 48)
                    .disabled(!account.loaded || account.busy)
                    .accessibilityLabel(tr("تسجيل الدخول باستخدام Google", "Sign in with Google"))
                    if account.busy { ProgressView().accessibilityLabel(tr("جارٍ تسجيل الدخول", "Signing in")) }
                    Button(tr("تخطي · المتابعة كضيف", "Skip · Continue as guest")) {
                        account.continueAsGuest()
                    }
                    .buttonStyle(.glass)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .disabled(account.busy)
                    if let error = account.failure {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .frame(maxWidth: 340)
                Button(english ? "العربية" : "English") { english.toggle() }
                    .font(.footnote.weight(.medium))
                    .disabled(account.busy)
                Spacer(minLength: 28)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemBackground))
    }
}

struct RoleAiAccountSettings: View {
    @EnvironmentObject private var account: RoleAiAccount
    @Environment(\.colorScheme) private var scheme
    let english: Bool
    @State private var confirmDelete = false
    private func tr(_ ar: String, _ en: String) -> String { english ? en : ar }

    var body: some View {
        Section(tr("الحساب", "Account")) {
            if let profile = account.profile {
                VStack(alignment: .leading, spacing: 4) {
                    Label(profile.name.isEmpty ? tr("حساب Google", "Google account") : profile.name, systemImage: "person.crop.circle.fill")
                    if let email = profile.email { Text(email).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                Button(tr("تسجيل الخروج", "Sign out")) { account.signOut(english: english) }
                    .disabled(account.busy)
                Button(tr("حذف الحساب", "Delete account"), role: .destructive) { confirmDelete = true }
                    .disabled(account.busy)
            } else {
                Text(tr("تستخدم التطبيق كضيف.", "You are using RoleAi as a guest."))
                    .foregroundStyle(.secondary)
                GoogleSignInButton(scheme: scheme == .dark ? .dark : .light, style: .wide) {
                    Task { @MainActor in await account.signIn(english: english) }
                }
                .frame(height: 44)
                .disabled(account.busy)
                .accessibilityLabel(tr("تسجيل الدخول باستخدام Google", "Sign in with Google"))
            }
            if account.busy { ProgressView() }
            if let error = account.failure { Text(error).font(.footnote).foregroundStyle(.secondary) }
            Text(tr("الحساب اختياري. لا يتم رفع ملفات الصوت أو مزامنتها.", "Your account is optional. Audio files are not uploaded or synced."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .confirmationDialog(tr("حذف حساب RoleAi؟", "Delete your RoleAi account?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(tr("حذف نهائيًا", "Delete permanently"), role: .destructive) {
                Task { @MainActor in await account.deleteAccount(english: english) }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("سيُحذف حساب Firebase فقط؛ تبقى التسجيلات المحلية.", "Only the Firebase account will be deleted; local recordings will remain."))
        }
    }
}
