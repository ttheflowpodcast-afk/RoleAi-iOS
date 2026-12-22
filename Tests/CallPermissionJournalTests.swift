func testJournal() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let url = base.appendingPathComponent("permission.pending")
    let journal = CallPermissionJournal(url: url)
    precondition(!journal.hasUnfinishedRequest)
    try journal.begin()
    precondition(CallPermissionJournal(url: url).hasUnfinishedRequest)
    journal.finish()
    precondition(!CallPermissionJournal(url: url).hasUnfinishedRequest)
    journal.finish()
}
try testJournal()
print("Call permission journal: passed")
