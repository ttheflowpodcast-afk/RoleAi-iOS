import Foundation

/// Only a public iOS client identifier is allowed. Callback and API hosts
/// never come from a user-supplied URL.
struct GoogleRequest: Sendable {
    let client: String
    let scheme: String
    var redirect: String { scheme + ":/oauth2redirect" }

    init?(_ identifier: String) {
        let value = identifier.trimmingCharacters(in:.whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        guard value.count < 256, value.hasSuffix(suffix) else { return nil }
        let key = String(value.dropLast(suffix.count))
        let segments = key.split(separator:"-",maxSplits:1,omittingEmptySubsequences:false)
        guard segments.count == 2, !segments[0].isEmpty, segments[0].allSatisfy({ $0.isNumber && $0.isASCII }),
              !segments[1].isEmpty, segments[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        else { return nil }
        client = value
        scheme = "com.googleusercontent.apps." + key
    }

    func start(state:String, challenge:String) -> URL? {
        var url = URLComponents(string:"https://accounts.google.com/o/oauth2/v2/auth")
        url?.queryItems = [
            .init(name:"client_id",value:client), .init(name:"redirect_uri",value:redirect),
            .init(name:"scope",value:"openid email profile"), .init(name:"response_type",value:"code"),
            .init(name:"state",value:state), .init(name:"prompt",value:"select_account"),
            .init(name:"code_challenge",value:challenge), .init(name:"code_challenge_method",value:"S256")
        ]
        return url?.url
    }

    func code(_ callback: URL, state:String) -> String? {
        guard let parts = URLComponents(url:callback,resolvingAgainstBaseURL:false),
              parts.scheme == scheme, parts.host == nil, parts.path == "/oauth2redirect",
              parts.fragment == nil, let items = parts.queryItems, !state.isEmpty,
              !items.contains(where:{ $0.name == "error" }) else { return nil }
        let states = items.filter { $0.name == "state" }
        let codes = items.filter { $0.name == "code" }
        guard states.count == 1, states.first?.value == state, codes.count == 1,
              let code = codes.first?.value, !code.isEmpty else { return nil }
        return code
    }

    func tokenBody(code:String, verifier:String) -> Data {
        var parts = URLComponents()
        parts.queryItems = [
            .init(name:"client_id",value:client), .init(name:"code",value:code),
            .init(name:"code_verifier",value:verifier), .init(name:"redirect_uri",value:redirect),
            .init(name:"grant_type",value:"authorization_code")
        ]
        return Data((parts.percentEncodedQuery ?? "").replacingOccurrences(of:"+",with:"%2B").utf8)
    }
}

extension GoogleRequest {
    /// Only decode the public iOS OAuth fields. Do not save the plist or import
    /// the API key, project identifiers, storage, analytics, or messaging settings.
    static func configuration(_ data: Data, bundle: String) -> GoogleRequest? {
        struct Client: Decodable {
            let CLIENT_ID: String
            let BUNDLE_ID: String
            let REVERSED_CLIENT_ID: String?
            let IS_SIGNIN_ENABLED: Bool?
        }
        guard data.count <= 65536,
              let config = try? PropertyListDecoder().decode(Client.self,from:data),
              config.BUNDLE_ID == bundle, config.IS_SIGNIN_ENABLED != false,
              let result = GoogleRequest(config.CLIENT_ID),
              config.REVERSED_CLIENT_ID == nil || config.REVERSED_CLIENT_ID == result.scheme
        else { return nil }
        return result
    }
}
