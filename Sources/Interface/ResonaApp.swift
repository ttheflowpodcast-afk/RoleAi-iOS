import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

@main
struct ResonaStudio: App {
    @State private var desk = Desk()
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("appearance") private var appearance = "system"
    var body: some Scene {
        WindowGroup {
            LibraryView(desk:desk)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .tint(.tide)
                .environment(\.locale,appLanguage == "system" ? Locale.current : Locale(identifier:appLanguage))
                .environment(\.layoutDirection,InterfaceLanguage.arabic ? .rightToLeft : .leftToRight)
                .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    Task { await Library.shared.clearMemory() }
                }
        }
    }
}

extension Color {
    static let tide = Color(uiColor:UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red:0.45,green:0.94,blue:0.80,alpha:1) :
            UIColor(red:0.0,green:0.41,blue:0.35,alpha:1)
    })
}

struct Ribbon: View {
    var body: some View {
        Canvas { context,size in
            for row in 0..<19 {
                let phase = CGFloat(row)/18
                var path = Path()
                for step in 0...240 {
                    let x = CGFloat(step)/240
                    let falloff = pow(sin(x * .pi),2)
                    let wave = sin(x*13 + phase*2.8) * cos(x*1.8+phase) + 0.54*sin(x*20-1.8*phase)
                    let y = 0.5 + falloff * (0.27*wave + (phase-0.5)*0.27)
                    let point = CGPoint(x:x*size.width,y:y*size.height)
                    if step == 0 { path.move(to:point) } else { path.addLine(to:point) }
                }
                context.stroke(path,with:.color(.tide.opacity(0.22+0.64*Double(phase))),lineWidth:1.15)
            }
        }
        .accessibilityHidden(true)
    }
}

struct ActionBar: View {
    let title: String
    let icon: String
    var perform: () -> Void
    var body: some View {
        Button(action:perform) {
            Label(title,systemImage:icon).font(.headline).frame(maxWidth:.infinity,minHeight:42)
        }.buttonStyle(.glassProminent).controlSize(.large)
    }
}

struct ProgressBar: View {
    var desk: Desk
    var body: some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:6) {
                Text(desk.stopping ? copyText("Stopping…","إيقاف…") : desk.status)
                    .font(.subheadline.weight(.medium)).monospacedDigit()
                if let value = desk.fraction, value > 0 { ProgressView(value:min(1,value)) }
                else { ProgressView().controlSize(.small) }
            }
            Spacer()
            Button { desk.cancel() } label: { Image(systemName:"stop.fill").frame(width:44,height:44) }
                .buttonStyle(.bordered).buttonBorderShape(.circle).disabled(desk.stopping)
                .accessibilityLabel(copyText("Stop","إيقاف"))
        }.padding(.leading,20).padding(.trailing,6).padding(.vertical,6).glassEffect(.regular,in:.rect(cornerRadius:30))
    }
}

struct ReportIssue: ViewModifier {
    @Bindable var desk: Desk
    func body(content: Content) -> some View {
        content.alert("Resona",isPresented:Binding(get:{desk.error != nil},set:{if !$0 { desk.error = nil }})) {
            Button(copyText("OK","حسنًا"),role:.cancel) { desk.error = nil }
        } message: { Text(desk.error ?? "") }
    }
}

struct LibraryView: View {
    @Bindable var desk: Desk
    @State private var settings = false
    @State private var importing = false
    @State private var removing: Session?
    @AppStorage("source") private var source = "en"
    @AppStorage("target") private var target = "ar"
    @AppStorage("touch") private var touch = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationStack {
            Group {
                if desk.sessions.isEmpty {
                    ScrollView {
                        VStack(spacing:16) {
                            Ribbon().aspectRatio(1.8,contentMode:.fit).padding(.top,45)
                            Text(copyText("Translate a video","ترجم فيديو")).font(.largeTitle.bold())
                            Text(copyText("Review the dialogue, then dub it in your language.","راجع الحوار جملة بجملة، ثم دبلجه بلغتك."))
                                .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            if !desk.installed {
                                Button { settings = true } label: {
                                    Label(copyText("Set up Whisper","تجهيز Whisper"),systemImage:"arrow.down.circle")
                                        .font(.headline).padding(.horizontal,6).frame(minHeight:40)
                                }.buttonStyle(.glass).padding(.top,8)
                            }
                        }.padding(.horizontal,25)
                    }
                } else {
                    List {
                        Section {
                            ForEach(desk.sessions) { item in
                                Button {
                                    desk.result = nil
                                    desk.project = item
                                } label: {
                                    HStack(spacing:16) {
                                        Image(systemName:item.hasVideo ? "film.stack" : "waveform")
                                            .font(.title2).foregroundStyle(Color.tide).frame(width:48,height:56)
                                            .background(.quaternary,in:.rect(cornerRadius:12))
                                        VStack(alignment:.leading,spacing:6) {
                                            Text(item.title).font(.headline).lineLimit(1).foregroundStyle(.primary)
                                            Text(Line.clock(item.duration)+"  ·  "+Languages.name(item.source)+"  /  "+Languages.name(item.target))
                                                .font(.subheadline).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if item.ready { Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.tide) }
                                        else { Image(systemName:"chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary) }
                                    }.padding(.vertical,6).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .swipeActions { Button(role:.destructive) { removing = item } label: { Label(copyText("Delete","حذف"),systemImage:"trash") } }
                                .listRowBackground(Color.clear)
                            }
                        } header: { Text(copyText("On this device","على هذا الجهاز")) }
                    }.listStyle(.plain).scrollContentBackground(.hidden)
                }
            }
            .disabled(desk.busy)
            .background(scheme == .dark ? Color.black : Color(uiColor:.systemBackground))
            .navigationTitle("Resona")
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Button { settings = true } label: { Image(systemName:"slider.horizontal.3") }
                        .accessibilityLabel(copyText("Settings and models","الإعدادات والنماذج")).disabled(desk.busy)
                }
            }
            .safeAreaInset(edge:.bottom) {
                VStack(spacing:14) {
                    if desk.busy { ProgressBar(desk:desk) }
                    else {
                        LanguagePair(source:$source,target:$target)
                        ActionBar(title:copyText("Import video or audio","استيراد فيديو أو صوت"),icon:"plus") { importing = true }
                    }
                }.frame(maxWidth:600).padding(.horizontal,22).padding(.bottom,12)
            }
            .scrollEdgeEffectStyle(.soft,for:.vertical)
            .animation(reduced ? nil : .smooth(duration:0.22),value:desk.sessions.isEmpty)
        }
        .task { await desk.refresh() }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.movie,.audio]) { result in
            do { desk.create(try result.get(),source:source,target:target) }
            catch { desk.error = error.localizedDescription }
        }
        .confirmationDialog(copyText("Delete this project and its local media?","حذف المشروع ووسائطه المحلية؟"),isPresented:Binding(get:{removing != nil},set:{ if !$0 { removing = nil } }),titleVisibility:.visible,presenting:removing) { item in
            Button(copyText("Delete project","حذف المشروع"),role:.destructive) { desk.remove(item) }
        }
        .sheet(isPresented:$settings) { SettingsView(desk:desk) }
        .fullScreenCover(isPresented:Binding(get:{desk.project != nil},set:{ if !$0 { desk.project = nil } })) {
            Editor(desk:desk)
        }
        .modifier(ReportIssue(desk:desk))
        .sensoryFeedback(.success,trigger:desk.press) { _,_ in touch }
        .onAppear { try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback) }
    }
}

struct LanguagePair: View {
    @Binding var source: String
    @Binding var target: String
    func menu(_ title: String, value: Binding<String>, except: String, codes: [String]) -> some View {
        Menu {
            Picker(title,selection:value) {
                ForEach(codes.filter { $0 != except },id:\.self) { code in Text(Languages.name(code)).tag(code) }
            }
        } label: {
            HStack(spacing:5) {
                Text(Languages.name(value.wrappedValue)).font(.body.weight(.medium))
                Image(systemName:"chevron.up.chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
            }.frame(minHeight:44)
        }.tint(.primary).accessibilityLabel(title).accessibilityValue(Languages.name(value.wrappedValue))
    }
    var body: some View {
        HStack(spacing:20) {
            menu(copyText("Source language","لغة المصدر"),value:$source,except:target,codes:Languages.common+Languages.codes.filter{ !Languages.common.contains($0) })
            Button {
                let tmp = source; source = target; target = tmp
            } label: { Image(systemName:"arrow.left.arrow.right").frame(width:44,height:44) }
                .accessibilityLabel(copyText("Swap languages","تبديل اللغتين"))
            menu(copyText("Target language","لغة الترجمة"),value:$target,except:source,codes:Languages.codes)
        }.frame(maxWidth:.infinity)
    }
}
