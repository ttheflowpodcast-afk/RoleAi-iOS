// Run with RoleAi/XVCTransfer.swift as a Swift 6 script.
let batch = (1...5).map { URL(fileURLWithPath: "/provider/part\($0).zip") }
for input in [batch, [batch[2]], []] {
    var before = XVCTransfer()
    precondition(before.receive(input) == nil)
    precondition(before.receive([batch[4]]) == nil)
    precondition(before.close() == input)
    precondition(before.close() == nil)
    precondition(before.receive(input) == nil)
    var after = XVCTransfer()
    precondition(after.close() == nil)
    precondition(after.receive(input) == input)
    precondition(after.receive(input) == nil)
    precondition(after.close() == nil)
}
let fm = FileManager.default
let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let outside = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at: temp, withIntermediateDirectories: false)
defer { try? fm.removeItem(at: temp) }
try Data([1]).write(to: outside, options: .withoutOverwriting)
defer { try? fm.removeItem(at: outside) }
let copy = temp.appendingPathComponent("part1.zip")
let link = temp.appendingPathComponent("part2.zip")
try Data([2]).write(to: copy)
try fm.createSymbolicLink(at: link, withDestinationURL: outside)
XVCImportCopy.discard([copy, temp, link, outside])
precondition(!fm.fileExists(atPath: copy.path))
precondition(fm.fileExists(atPath: temp.path))
precondition(fm.fileExists(atPath: outside.path))
precondition(fm.fileExists(atPath: link.path))
print("X-VC single, multi, cancel, duplicate, late delivery and copy isolation passed")
