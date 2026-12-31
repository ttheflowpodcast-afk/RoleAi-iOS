import AVKit
import SwiftUI
import Translation

struct Editor: View {
    @Bindable var desk: Desk
    @State private var selected: Line?
    @State private var settings = false
    @State private var sound = false
    @State private var player = AVPlayer()
    @State private var flagged = false
    @State private var showOptions = false
    @AppStorage("highQuality") private var high = true
    @AppStorage("originalAudio") private var bed = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        NavigationStack {
            if let item = desk.project {
                VStack(spacing:0) {
                    VideoPlayer(player:player)
                        .frame(height:height == .compact ? 98 : item.hasVideo ? 210 : 94)
                        .background(.black)
                    HStack(spacing:10) {
                        Text(Languages.name(item.source))
                        Image(systemName:"arrow.forward").font(.caption).foregroundStyle(.secondary)
                        Text(Languages.name(item.target)).foregroundStyle(Color.tide)
                        Spacer()
                        if !item.lines.isEmpty {
                            Button { flagged.toggle() } label: {
                                Label(String(item.lines.filter { $0.reviewReason != nil }.count),systemImage:flagged ? "flag.fill" : "flag")
                                    .font(.body.monospacedDigit()).frame(minWidth:44,minHeight:44)
                            }.accessibilityLabel(copyText("Review flagged lines","مراجعة الجمل المحدّدة"))
                        }
                    }.font(.headline).frame(minHeight:48).padding(.horizontal,20)
                    if item.lines.isEmpty {
                        ContentUnavailableView {
                            Label(copyText("Dialogue","الحوار"),systemImage:"text.quote")
                        } description: {
                            Text(desk.installed ? copyText("Start transcription to review the timed lines here.","ابدأ التفريغ لمراجعة الجمل وتوقيتها هنا.") :
                                    copyText("Set up the local transcription model first.","جهّز نموذج التفريغ المحلي أولًا."))
                        }
                    } else {
                        List(flagged ? item.lines.filter { $0.reviewReason != nil } : item.lines) { row in
                            lineView(row)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top:14,leading:20,bottom:14,trailing:20))
                        }
                        .listStyle(.plain)
                        .overlay {
                            if flagged && !item.lines.contains(where:{ $0.reviewReason != nil }) {
                                ContentUnavailableView(copyText("Review complete","اكتملت المراجعة"),systemImage:"checkmark")
                            }
                        }
                    }
                }
                .navigationTitle(item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) {
                        Button { player.pause(); desk.stopPreview(); desk.project = nil; desk.result = nil }
                        label: { Image(systemName:"xmark") }.disabled(desk.busy)
                            .accessibilityLabel(copyText("Close","إغلاق"))
                    }
                    ToolbarItem(placement:.topBarTrailing) {
                        Menu {
                            Button { showOptions = true } label: { Label(copyText("Languages and voice","اللغات والصوت"),systemImage:"waveform") }
                            Toggle(copyText("Keep original at low volume","إبقاء الأصل بصوت خافت"),isOn:$bed)
                            if !item.lines.isEmpty {
                                Button("SRT") { desk.captions(false) }
                                Button(copyText("Bilingual SRT","ترجمة ثنائية SRT")) { desk.captions(true) }
                            }
                            Button { settings = true } label: { Label(copyText("Settings","الإعدادات"),systemImage:"gearshape") }
                        } label: { Image(systemName:"ellipsis") }.disabled(desk.busy)
                    }
                }
                .safeAreaInset(edge:.bottom) { actions(item).frame(maxWidth:620).padding(.horizontal,20).padding(.bottom,8) }
                .scrollEdgeEffectStyle(.soft,for:.vertical)
                .onAppear { player.replaceCurrentItem(with:AVPlayerItem(url:item.url)) }
                .onDisappear { player.pause() }
                .onChange(of:bed) { desk.result = nil }
                .sheet(item:$selected) { row in
                    LineInspector(item:item,initial:row) { revised in desk.save(revised) }
                        .presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
                }
                .sheet(isPresented:$showOptions) { Options(item:item) { value in desk.save(value) } }
                .sheet(isPresented:$settings) { SettingsView(desk:desk) }
            }
        }
        .translationTask(desk.translation) { session in await desk.translate(with:session) }
        .modifier(ReportIssue(desk:desk))
    }

    private func lineView(_ row: Line) -> some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Button {
                    desk.stopPreview()
                    player.seek(to:time(row.start),toleranceBefore:.zero,toleranceAfter:.zero)
                    player.play()
                } label: {
                    Label(Line.clock(row.start),systemImage:"play.fill").font(.caption.monospacedDigit().weight(.medium))
                        .frame(minHeight:44).environment(\.layoutDirection,.leftToRight)
                }.buttonStyle(.borderless)
                if let reason = row.reviewReason {
                    Label(reason,systemImage:"flag.fill").font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                if !row.translated.isEmpty {
                    Button { player.pause(); desk.play(row) } label: {
                        Image(systemName:"speaker.wave.2").frame(width:44,height:44)
                    }.buttonStyle(.borderless).disabled(desk.busy)
                        .accessibilityLabel(copyText("Preview translated voice","معاينة صوت الترجمة"))
                }
            }
            Button { player.pause(); selected = row } label: {
                VStack(alignment:.leading,spacing:8) {
                    Text(row.original).font(row.translated.isEmpty ? .body : .subheadline)
                        .foregroundStyle(row.translated.isEmpty ? Color.primary : Color.secondary)
                        .frame(maxWidth:.infinity,alignment:.leading)
                    if !row.translated.isEmpty {
                        Text(row.translated).font(.body.weight(.medium)).lineSpacing(4)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .transition(.opacity)
                    }
                }.frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(desk.busy)
        }
        .animation(reduced ? nil : .smooth(duration:0.2),value:row.translated.isEmpty)
    }

    @ViewBuilder private func actions(_ item: Session) -> some View {
        if desk.busy { ProgressBar(desk:desk) }
        else if !item.complete {
            if !desk.installed {
                ActionBar(title:copyText("Set up Whisper","تجهيز Whisper"),icon:"arrow.down.circle") { settings = true }
            } else {
                let label = item.cursor > 0 ? copyText("Resume transcription","استئناف التفريغ") : copyText("Transcribe","تفريغ الكلام")
                ActionBar(title:label,icon:"waveform") { player.pause(); desk.recognize() }
            }
        } else if !item.ready {
            ActionBar(title:copyText("Translate","ترجمة الحوار"),icon:"translate") { player.pause(); desk.translate(high:high) }
        } else {
            HStack {
                ActionBar(title:copyText("Dub and export","دبلجة وتصدير"),icon:"waveform.badge.mic") { player.pause(); desk.export(bed) }
            }
        }
        if let result = desk.result, !desk.busy {
            ShareLink(item:result) {
                Label(copyText("Share","مشاركة")+" · "+result.pathExtension.uppercased(),systemImage:"square.and.arrow.up")
                    .frame(minHeight:44).frame(maxWidth:.infinity)
            }.buttonStyle(.glass)
        }
    }
}
