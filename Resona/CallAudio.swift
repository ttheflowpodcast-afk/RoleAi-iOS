import SwiftUI
import AVFoundation
import Accessibility
import Combine
import UIKit

// Only successful local renders are eligible, regardless of how a take is renamed.
enum CallClips {
    private static let key = "RenderedTakesV1"

    static func all() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func mark(_ url: URL, converted: Bool) {
        var entries = all()
        if converted { entries.insert(url.lastPathComponent) }
        else { entries.remove(url.lastPathComponent) }
        UserDefaults.standard.set(entries.sorted(), forKey: key)
    }
}

@MainActor
final class CallPlayback: ObservableObject {
    private let session = AVAudioSession.sharedInstance()
    private var player: AVAudioPlayer?
    private let permissionJournal = CallPermissionJournal.installed()
    @Published private(set) var interruptedRequest = CallPermissionJournal.installed().hasUnfinishedRequest
    @Published private(set) var permission = AVAudioApplication.shared.microphoneInjectionPermission
    @Published private(set) var available = AVAudioSession.sharedInstance().isMicrophoneInjectionAvailable
    @Published private(set) var requesting = false
    @Published private(set) var playing = false
    @Published private(set) var progress = 0.0
    @Published var failure: String?

    func refresh() {
        // Do not query the permission subsystem again while its UI is pending.
        guard !requesting, UIApplication.shared.applicationState == .active else { return }
        permission = AVAudioApplication.shared.microphoneInjectionPermission
        available = session.isMicrophoneInjectionAvailable
        if interruptedRequest && (permission == .granted || permission == .denied) {
            permissionJournal.finish()
            interruptedRequest = false
        }
        guard let player else { return }
        guard available, permission == .granted, player.isPlaying else {
            stop()
            return
        }
        progress = player.currentTime / max(0.001, player.duration)
    }

    func request(english: Bool, explicitRetry: Bool = false) async {
        refresh()
        let decision = CallPermissionPreflight.decide(
            isActive: UIApplication.shared.applicationState == .active,
            isRequesting: requesting,
            isGranted: permission == .granted,
            isUndetermined: permission == .undetermined,
            purpose: Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneInjectionUsageDescription") as? String,
            previousRequestInterrupted: interruptedRequest,
            explicitRetry: explicitRetry
        )
        switch decision {
        case .ignore:
            return
        case .inactive:
            failure = english ? "Return to Resona and try again." : "ارجع إلى Resona ثم أعد المحاولة."
        case .missingPurpose:
            // TCC terminates the process if this description is missing. A
            // sideloading tool may change the actual installed Info.plist.
            failure = english
                ? "This installed build is missing the call audio permission description. Reinstall an intact IPA; do not request access until then."
                : "تفتقد هذه النسخة المثبتة وصف إذن الصوت في المكالمات. أعد تثبيت IPA سليمًا قبل طلب الإذن."
        case .openSettings:
            await openSettings(english: english)
        case .interrupted:
            await openSettings(english: english)
        case .request:
            // Record an unfinished request before calling iOS. If it terminates
            // the process, the next launch offers the system settings instead
            // of repeating the same call automatically.
            do { try permissionJournal.begin() }
            catch {
                failure = english ? "Unable to prepare a safe permission request. Use system settings instead." : "تعذّر تجهيز طلب إذن آمن. استخدم إعدادات النظام بدلًا منه."
                return
            }
            requesting = true
            failure = nil
            defer { requesting = false; refresh() }
            // Use the native async API shown in Apple's sample rather than a
            // custom continuation/callback across queues.
            permission = await AVAudioApplication.requestMicrophoneInjectionPermission()
            permissionJournal.finish()
            interruptedRequest = false
        }
    }

    func openSettings(english: Bool) async {
        guard !requesting, UIApplication.shared.applicationState == .active else { return }
        requesting = true
        failure = nil
        defer { requesting = false; refresh() }
        do { try await AccessibilitySettings.openSettings(for: .allowAppsToAddAudioToCalls) }
        catch {
            failure = english
                ? "Open Settings → Accessibility → Audio & Visual → Add Audio in Calls manually."
                : "افتح الإعدادات ← تسهيلات الاستخدام ← الصوت والمرئيات ← إضافة الصوت في المكالمات يدويًا."
        }
    }

    func play(_ url: URL, english: Bool) {
        refresh()
        guard !playing, available, permission == .granted,
              UIApplication.shared.applicationState == .active,
              CallClips.all().contains(url.lastPathComponent) else { return }
        do {
            let clip = try AVAudioPlayer(contentsOf: url)
            player = clip
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            try session.setPreferredMicrophoneInjectionMode(.spokenAudio)
            guard session.isMicrophoneInjectionAvailable, clip.play() else {
                throw Issue(english ? "Cannot play into this call." : "تعذّر تشغيل المقطع في هذه المكالمة.")
            }
            failure = nil
            playing = true
        } catch {
            stop()
            failure = error.localizedDescription
        }
    }

    func stop() {
        guard let clip = player else { return }
        clip.stop()
        player = nil
        playing = false
        progress = 0
        do { try session.setPreferredMicrophoneInjectionMode(.none) }
        catch { failure = error.localizedDescription }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct CallAudioView: View {
    @ObservedObject var audio: AudioStudio
    let english: Bool
    @StateObject private var call = CallPlayback()
    @Environment(\.scenePhase) private var phase
    @State private var selection: URL?
    @State private var confirm = false
    @State private var consent = false
    @State private var confirmPermissionRetry = false
    private let timer = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()

    private func tr(_ ar: String, _ en: String) -> String { english ? Language.chosen.text(en) : ar }
    private func title(_ url: URL) -> String {
        audio.names[url.lastPathComponent] ?? url.deletingPathExtension().lastPathComponent
    }

    private var clips: [URL] {
        let saved = CallClips.all()
        return audio.takes.filter { saved.contains($0.lastPathComponent) }
    }

    private var access: String {
        switch call.permission {
        case .granted: return tr("مسموح", "Allowed")
        case .denied: return tr("الإذن مرفوض", "Access denied")
        case .serviceDisabled: return tr("الخدمة متوقفة", "Service off")
        case .undetermined: return tr("يتطلب إذنًا", "Permission needed")
        @unknown default: return tr("غير متاح", "Unavailable")
        }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent(tr("إذن النظام", "System permission"), value: access)
                if call.permission != .granted {
                    // Settings is the safe first choice for a device whose
                    // permission prompt may have been interrupted or crashed.
                    Button(tr("فتح إعدادات إذن المكالمات", "Open call permission settings")) {
                        Task { await call.openSettings(english: english) }
                    }.disabled(call.requesting)
                    if call.permission == .undetermined {
                        if call.interruptedRequest {
                            Text(tr("لم يكتمل طلب الإذن السابق. تحقق من إعدادات النظام أولًا.", "The previous permission request did not complete. Check system settings first."))
                                .font(.footnote).foregroundStyle(.secondary)
                            Button(tr("إعادة محاولة طلب الإذن", "Retry permission request")) {
                                confirmPermissionRetry = true
                            }.disabled(call.requesting)
                        } else {
                            Button(tr("طلب الإذن من iOS", "Request iOS permission")) {
                                Task { await call.request(english: english) }
                            }.disabled(call.requesting)
                        }
                    }
                    if call.requesting {
                        ProgressView(tr("جارٍ التحقق من الإذن", "Checking permission"))
                    }
                }
                Label(call.available ? tr("مكالمة مدعومة", "Compatible call") :
                        tr("لا توجد مكالمة مدعومة", "No compatible call"),
                      systemImage: call.available ? "phone.fill" : "phone.down")
                    .foregroundStyle(call.available ? Color.green : Color.secondary)
            } footer: {
                Text(tr("فعّل «إضافة الصوت في المكالمات» ضمن تسهيلات الاستخدام، الصوت والمرئيات. يسمع الطرفان المقطع مع صوت الميكروفون.",
                        "Enable Add Audio in Calls under Accessibility → Audio & Visual. Both sides hear the clip alongside microphone audio."))
            }
            Section(tr("المقاطع المحوّلة", "Converted clips")) {
                if clips.isEmpty {
                    Text(tr("اختر شخصية وحوّل تسجيلًا أولًا. تظهر هنا التحويلات الجديدة فقط.",
                            "Select a voice and convert a recording first. Only new renders appear here."))
                }
                ForEach(clips, id: \.self) { url in
                    Button {
                        selection = url
                    } label: {
                        HStack {
                            Image(systemName: selection == url ? "checkmark.circle.fill" : "circle")
                            Text(title(url)).foregroundStyle(.primary)
                            Spacer()
                            if let info = audio.info[url] {
                                Text(String(format:"%.1f s",info.duration)).foregroundStyle(.secondary)
                            }
                        }
                    }.disabled(call.playing)
                }
            }
            if call.playing {
                Section {
                    ProgressView(value: call.progress)
                    Button(role: .destructive) { call.stop() } label: {
                        Label(tr("إيقاف الإرسال","Stop sharing"), systemImage: "stop.fill")
                    }
                }
            } else if selection != nil {
                Section {
                    Toggle(tr("لدي إذن استخدام الصوت وأبلغت المشاركين بالتحويل.",
                              "I have permission to use this voice and have told participants it is synthesized."), isOn: $consent)
                    Button { confirm = true } label: {
                        Label(tr("تشغيل في المكالمة", "Play into call"), systemImage: "phone.badge.waveform")
                    }
                    .disabled(!call.available || call.permission != .granted || !consent)
                }
            }
            if let error = call.failure { Text(error).foregroundStyle(.red) }
        }.studioScrollFade()
        .navigationTitle(tr("الصوت في المكالمات", "Call audio"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(selection.map(title) ?? "", isPresented: $confirm, titleVisibility: .visible) {
            Button(tr("تشغيل مرة واحدة للطرفين", "Play once for both sides")) {
                if let selection, consent, clips.contains(selection) {
                    call.play(selection, english: english)
                }
            }
        }
        .alert(tr("إعادة محاولة الإذن؟", "Retry permission?"), isPresented: $confirmPermissionRetry) {
            Button(tr("إعادة المحاولة", "Retry")) {
                Task { await call.request(english: english, explicitRetry: true) }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("قد ينهي iOS التطبيق مرة أخرى إذا كانت المشكلة في النظام أو التوقيع. يمكنك استخدام إعدادات النظام بدلًا من ذلك.", "iOS may close the app again if the issue is in the system or signing. You can use system settings instead."))
        }
        .onAppear { audio.stop(); call.refresh() }
        .onReceive(timer) { _ in if call.playing { call.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.microphoneInjectionCapabilitiesChangeNotification).receive(on: DispatchQueue.main)) { note in
            if note.userInfo?[AVAudioSessionMicrophoneInjectionIsAvailableKey] as? Bool == false {
                call.stop()
                consent = false
                confirm = false
            }
            call.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { _ in call.stop() }
        .onChange(of: phase) { _, next in
            if next == .active { call.refresh() }
            else { call.stop(); consent = false; confirm = false }
        }
        .onDisappear { call.stop() }
    }
}
