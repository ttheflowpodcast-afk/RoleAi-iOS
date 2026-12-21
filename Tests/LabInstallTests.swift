for module in ["Speaker","MeanStep"] {
    let url = URL(fileURLWithPath:"Downloads/RoleAi-"+module+"-v1.zip")
    let stage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:stage) }
    var latest = ""
    try ModelInstall.unpack(url,into:stage,isFolder:false) { latest = $0 }
    precondition(latest == "SHA-256 · 100%")
    let expected = module == "Speaker" ? SpeakerFiles.hashes : FlowFiles.hashes
    for key in expected.keys {
        precondition(FileManager.default.fileExists(atPath:stage.appendingPathComponent(key).path))
    }
    print(module,expected.count,"files verified")
}
let corrupt = URL(fileURLWithPath:"Downloads/wrong.zip")
if FileManager.default.fileExists(atPath:corrupt.path) {
    let stage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:stage) }
    do {
        try ModelInstall.unpack(corrupt,into:stage,isFolder:false) { _ in }
        fatalError("Accepted modified vector")
    } catch let issue as Issue {
        precondition(issue.message.contains("SpeakerPrintIn.f32"))
        print("Rejected corrupt vector")
    }
}
