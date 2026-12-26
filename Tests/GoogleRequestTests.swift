let sample = GoogleRequest("12345-example.apps.googleusercontent.com")!
precondition(GoogleRequest("https://example.com") == nil)
precondition(GoogleRequest("123-bad/host.apps.googleusercontent.com") == nil)
precondition(sample.start(state:"abc",challenge:"xyz")?.host == "accounts.google.com")
let callback = sample.redirect + "?state=abc&code=hello%2Bworld"
precondition(sample.code(URL(string:callback)!,state:"abc") == "hello+world")
precondition(sample.code(URL(string:callback)!,state:"wrong") == nil)
for extra in ["&state=abc","&error=access_denied","&code=invalid","#fragment"] {
    precondition(sample.code(URL(string:callback + extra)!,state:"abc") == nil)
}
precondition(sample.code(URL(string:"other:/oauth2redirect?state=abc&code=a")!,state:"abc") == nil)
precondition(sample.code(URL(string:sample.scheme+":/wrong?state=abc&code=a")!,state:"abc") == nil)
let fields = String(decoding:sample.tokenBody(code:"a+b",verifier:"xyz"),as:UTF8.self)
precondition(fields.contains("code=a%2Bb") && !fields.contains("client_secret"))
print("OAuth request encoding, callback validation, cancellation and state checks passed")
