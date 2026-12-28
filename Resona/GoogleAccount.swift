import SwiftUI
import Combine
import AuthenticationServices
import UniformTypeIdentifiers
import CryptoKit
import Security

@MainActor
final class GoogleAccount: ObservableObject {
    struct Identity: Codable, Sendable {
        let email: String
        let name: String?
    }
    private struct Reply: Decodable {
        let access_token:String
        let token_type:String
    }
    private struct User: Decodable {
        let sub:String
        let email:String
        let email_verified:Bool
        let name:String?
    }
    private enum Failure: Error { case invalid }

    @Published private(set) var identity: Identity?
    @Published private(set) var working = false
    @Published var failed = false
    private let file = URL.applicationSupportDirectory.appendingPathComponent("ResonaIdentity.json")

    init() {
        if let data = try? Data(contentsOf:file) {
            identity = try? JSONDecoder().decode(Identity.self,from:data)
        }
    }

    func signOut() {
        do {
            if FileManager.default.fileExists(atPath:file.path) { try FileManager.default.removeItem(at:file) }
            identity = nil
        } catch { failed = true }
    }

    private func encoded(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of:"+",with:"-")
            .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }

    private func random() throws -> String {
        var bytes = [UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes) == errSecSuccess else { throw Failure.invalid }
        return encoded(Data(bytes))
    }

    private func read(_ request:URLRequest, session:URLSession) async throws -> Data {
        let (data,response) = try await session.data(for:request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host == request.url?.host else { throw Failure.invalid }
        return data
    }

    func signIn(_ client:GoogleRequest, web:WebAuthenticationSession) async -> Bool {
        guard !working else { return false }
        working = true
        defer { working = false }
        do {
            let state = try random()
            let verifier = try random()
            let challenge = encoded(Data(SHA256.hash(data:Data(verifier.utf8))))
            guard let url = client.start(state:state,challenge:challenge) else { throw Failure.invalid }
            let callback = try await web.authenticate(using:url,callback:.customScheme(client.scheme),
                                                       preferredBrowserSession:.ephemeral,additionalHeaderFields:[:])
            guard let code = client.code(callback,state:state) else { throw Failure.invalid }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForResource = 30
            configuration.urlCache = nil
            let session = URLSession(configuration:configuration)
            defer { session.invalidateAndCancel() }
            var exchange = URLRequest(url:URL(string:"https://oauth2.googleapis.com/token")!)
            exchange.httpMethod = "POST"
            exchange.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
            exchange.httpBody = client.tokenBody(code:code,verifier:verifier)
            let data = try await read(exchange,session:session)
            let token = try JSONDecoder().decode(Reply.self,from:data)
            guard token.token_type.lowercased() == "bearer", !token.access_token.isEmpty else { throw Failure.invalid }
            var info = URLRequest(url:URL(string:"https://openidconnect.googleapis.com/v1/userinfo")!)
            info.setValue("Bearer " + token.access_token,forHTTPHeaderField:"Authorization")
            let response = try await read(info,session:session)
            let person = try JSONDecoder().decode(User.self,from:response)
            guard person.email_verified, !person.email.isEmpty, !person.sub.isEmpty else { throw Failure.invalid }
            try Task.checkCancellation()
            // Only a local display profile is needed. Never persist tokens, the
            // authorization code or a browser session. No access to voice files.
            let profile = Identity(email:person.email,name:person.name)
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONEncoder().encode(profile).write(to:file,options:[.atomic,.completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var location = file
            try location.setResourceValues(values)
            identity = profile
            return true
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            return false
        } catch {
            failed = true
            return false
        }
    }
}

struct GoogleBadgeView: View {
    var body: some View {
        Image(.googleBadge)
            .renderingMode(.original)
            .frame(width:44,height:44)
            .environment(\.layoutDirection,.leftToRight)
            .accessibilityHidden(true)
    }
}

struct GoogleEntry: View {
    @Environment(\.colorScheme) private var scheme
    let language: Language
    var before: () -> Void = {}
    var success: () -> Void = {}
    @EnvironmentObject private var account: GoogleAccount
    @Environment(\.webAuthenticationSession) private var web
    @AppStorage("ResonaIOSClient") private var identifier = ""
    @State private var setup = false
    @State private var draft = ""
    @State private var retry = false
    @State private var picking = false
    @State private var invalidFile = false
    private var bundle: String { Bundle.main.bundleIdentifier ?? "org.resona.studio.ios" }
    private var client: GoogleRequest? {
        if let id = Bundle.main.object(forInfoDictionaryKey:"ResonaGoogleIOSClient") as? String,
           let bundled = GoogleRequest(id) { return bundled }
        return GoogleRequest(identifier)
    }
    private func connect() {
        guard !account.working else { return }
        before()
        Touch.tap(0.6)
        guard let client else { draft = identifier; setup = true; return }
        Task {
            if await account.signIn(client,web:web) { success() }
        }
    }

    var body: some View {
        Button(action:connect) {
            HStack(spacing:8) {
                ZStack {
                    if account.working { ProgressView() }
                    else { GoogleBadgeView().clipShape(Circle().inset(by:3)) }
                }.frame(width:44,height:44)
                Text(language.text("Sign in with Google"))
                    .lineLimit(1).minimumScaleFactor(0.72)
            }
            .padding(.leading,5).padding(.trailing,17)
            .font(.headline).frame(maxWidth:.infinity,minHeight:52)
            .foregroundStyle(.primary)
            .background(scheme == .dark ? Color(red:19/255,green:19/255,blue:20/255) : .white,in:Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(scheme == .dark ? 0.36 : 0.23)))
            .contentShape(Capsule())
        }.buttonStyle(CapturePress()).disabled(account.working)
        .sheet(isPresented:$setup,onDismiss:{
            if retry { retry = false; connect() }
        }) { configuration }
        .alert(language.text("Sign-in failed"),isPresented:$account.failed) {
            if Bundle.main.object(forInfoDictionaryKey:"ResonaGoogleIOSClient") == nil {
                Button(language.text("Configure Google")) { draft = identifier; setup = true }
            }
            Button(language.text("Done"),role:.cancel) {}
        } message: { Text(language.text("Check your connection and the Google iOS configuration, then try again.")) }
    }

    private func loadConfiguration(_ url: URL) async {
        let expected = bundle
        let config = await Task.detached(priority:.userInitiated) { () -> GoogleRequest? in
            let allowed = url.startAccessingSecurityScopedResource()
            defer { if allowed { url.stopAccessingSecurityScopedResource() } }
            guard let handle = try? FileHandle(forReadingFrom:url) else { return nil }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount:65537) else { return nil }
            return GoogleRequest.configuration(data,bundle:expected)
        }.value
        if let config {
            draft = config.client
            invalidFile = false
            Touch.tap(0.7)
        } else {
            draft = ""
            invalidFile = true
        }
    }

    private var configuration: some View {
        NavigationStack {
            Form {
                Section {
                    Text(language.text("This build needs the Google iOS client ID for this app. You can also get started without an account."))
                    Text(verbatim:bundle).font(.callout.monospaced())
                        .textSelection(.enabled).environment(\.layoutDirection,.leftToRight)
                    Button { picking = true } label: {
                        Label("GoogleService-Info.plist",systemImage:"folder")
                    }
                    if invalidFile {
                        Text(language.text("Use the Google file for this bundle ID."))
                            .font(.footnote).foregroundStyle(.red)
                    }
                    TextField("iOS OAuth Client ID",text:$draft)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .environment(\.layoutDirection,.leftToRight)
                } footer: { Text(language.text("Use only the public ID for this app. Never enter a password or client secret.")) }
                Button(language.text("Sign in with Google")) {
                    guard let value = GoogleRequest(draft) else { return }
                    identifier = value.client
                    retry = true
                    setup = false
                }.disabled(GoogleRequest(draft) == nil)
            }.studioScrollFade()
            .fileImporter(isPresented:$picking,allowedContentTypes:[.propertyList,.xml,.data]) { result in
                if case .success(let url) = result {
                    Task { @MainActor in await loadConfiguration(url) }
                }
            }
            .navigationTitle(language.text("Configure Google"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(language.text("Cancel")) { setup = false }
                }
            }
        }
        .environment(\.layoutDirection,language.arabic ? .rightToLeft : .leftToRight)
    }
}
