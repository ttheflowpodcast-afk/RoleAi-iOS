import Foundation
@preconcurrency import AVFoundation

/// Integration check for disposable macOS runners. No sample or generated
/// speech is committed to the repository or uploaded as an artifact.
@main struct SpeechToDub {
    static func main() async throws {
        guard ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
              !FileManager.default.fileExists(atPath:ModelVault.root.path) else {
            throw Problem("Requires a clean hosted runner")
        }
        let folder = URL(fileURLWithPath:CommandLine.arguments[1])
        let language = CommandLine.arguments[2]
        let library = Library.shared
        let vault = ModelVault.shared
        let renderer = MovieMaker()
        let input = folder.appendingPathComponent("Example.wav")
        let start = try await library.importMedia(input,from:language,to:"en",progress:{ _,_ in })
        print("Imported sample",start.duration,language)
        try await vault.install { _,_ in }
        let first = try await vault.status()
        guard first.ready, first.total == first.stored else { throw Problem("Installation failed") }
        print("Verified download", first.stored)
        var item = try await library.transcribe(start,progress:{ label,_ in print(label) },checkpoint:{ _ in })
        let source = item.lines.map(\.original).joined(separator:" ")
        print("SOURCE",language,source)
        guard !source.isEmpty, item.complete else { throw Problem("No transcription") }
        let combined = Line(start:0,end:item.duration,original:source)
        let translation = try await library.secondReading(combined,in:item)
        print("DIRECT TRANSLATION",translation)
        guard translation.lowercased().contains("coffee"), translation.lowercased().contains("morning") else {
            throw Problem("The translation lost a key meaning")
        }
        item.lines = [combined]
        try item.apply([combined.id:translation],expected:[combined.id])
        try await library.save(item)
        let output = try await renderer.render(item,bed:true,progress:{ label,_ in print(label) })
        let mix = AVURLAsset(url:output)
        let seconds = try await mix.load(.duration).seconds
        guard try await mix.load(.isPlayable), try await mix.loadTracks(withMediaType:.audio).count == 1,
              abs(seconds*1000-Double(item.duration)) < 160 else { throw Problem("Invalid M4A duration") }
        let unchanged = try await renderer.render(item,bed:true,progress:{ _,_ in fatalError("Unnecessary render") })
        guard output == unchanged else { throw Problem("Export cache invalidated") }
        print("DUB WITH ORIGINAL",output.pathExtension,seconds)
        let isolated = try await renderer.render(item,bed:false,progress:{ label,_ in print(label) })
        let dub = try await library.importMedia(isolated,from:"en",to:language,progress:{ _,_ in })
        let check = try await library.transcribe(dub,progress:{ _,_ in },checkpoint:{ _ in })
        let text = check.lines.map(\.original).joined(separator:" ").lowercased()
        print("DUB TRANSCRIPT",text)
        guard text.contains("coffee"), text.contains("morning") else { throw Problem("The dubbed speech lost key words") }
        let final = try await vault.status()
        guard final.ready, final.stored == first.stored else { throw Problem("Installed model files changed") }
        print("INSTALLED MODEL BYTES",final.stored,"LOADED COMPONENTS",await library.handles())
        try await library.delete(dub)
        try await library.delete(item)
        await library.clearMemory()
        try await vault.remove()
    }
}
