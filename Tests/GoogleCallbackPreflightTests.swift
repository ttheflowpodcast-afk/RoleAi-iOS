// Synthetic client ID; no real credentials are used in tests.
let client = "test-id.apps.googleusercontent.com"
let callback = "com.googleusercontent.apps.test-id"
precondition(GoogleCallbackPreflight.supports(clientID: client, urlSchemes: [callback]))
precondition(GoogleCallbackPreflight.supports(clientID: client, urlSchemes: ["unrelated", callback.uppercased()]))
precondition(!GoogleCallbackPreflight.supports(clientID: client, urlSchemes: []))
precondition(!GoogleCallbackPreflight.supports(clientID: client, urlSchemes: ["com.googleusercontent.apps.other"]))
precondition(!GoogleCallbackPreflight.supports(clientID: "", urlSchemes: [callback]))
precondition(!GoogleCallbackPreflight.supports(clientID: ".apps.googleusercontent.com", urlSchemes: [callback]))
print("Google callback preflight checks passed")
