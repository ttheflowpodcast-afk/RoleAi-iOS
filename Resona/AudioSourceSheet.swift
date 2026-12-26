import SwiftUI

enum MediaDestination: String, Identifiable {
    case conversion, recording, reference
    var id: String { rawValue }
}

enum AudioSourceChoice {
    case browse, record, take(URL)
}

struct AudioSourceSheet: View {
    @ObservedObject var audio: AudioStudio
    let language: Language
    let destination: MediaDestination
    let choose: (AudioSourceChoice) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { choose(.browse) } label: {
                        HStack(spacing:14) {
                            ToolArtwork(id:2,size:28)
                            VStack(alignment:.leading,spacing:4) {
                                Text(language.text("Browse files")).font(.headline)
                                Text("WAV · M4A · MP3 · MOV · MP4")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .environment(\.layoutDirection,.leftToRight)
                            }
                        }.padding(.vertical,8)
                    }
                    Button { choose(.record) } label: {
                        HStack(spacing:14) {
                            ToolArtwork(id:0,size:28)
                            Text(language.text("Record now")).font(.headline)
                        }.padding(.vertical,8)
                    }
                }
                if destination != .recording && !audio.takes.isEmpty {
                    Section(language.text("Recordings")) {
                        ForEach(audio.takes,id:\.self) { url in
                            Button { choose(.take(url)) } label: {
                                HStack(spacing:14) {
                                    StudioMark(name:"waveform").foregroundStyle(.indigo)
                                    Text(audio.names[url.lastPathComponent] ?? url.deletingPathExtension().lastPathComponent)
                                        .lineLimit(2).truncationMode(.middle)
                                    Spacer()
                                    if let item = audio.info[url] {
                                        Text(ClipTimeline.time(item.duration)).font(.footnote.monospacedDigit())
                                            .foregroundStyle(.secondary).environment(\.layoutDirection,.leftToRight)
                                    }
                                }.frame(minHeight:46)
                            }
                        }
                    }
                }
            }
            .navigationTitle(language.text(destination == .reference ? "Reference voice" : "Choose audio"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(role:.cancel) { dismiss() } label: { Image(systemName:"xmark") }
                }
            }
        }
        .presentationDetents([.medium,.large])
        .presentationDragIndicator(.visible)
        .environment(\.layoutDirection,language.arabic ? .rightToLeft : .leftToRight)
    }
}
