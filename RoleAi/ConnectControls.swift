import SwiftUI

struct ConnectControls: View {
    let english: Bool
    @Binding var enabled: Bool
    @Binding var host: String
    @Binding var key: String
    @Binding var consent: Bool
    let busy: Bool
    let test: () -> Void

    private func tr(_ ar: String, _ en: String) -> String { english ? en : ar }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn:$enabled) {
                Label("RoleAi Connect", systemImage:"wifi").font(.headline)
            }
            if enabled {
                Text(tr("على أندرويد شغّل المستقبل، ثم أدخل عنوانه ورمز الاقتران.",
                        "Start the Android receiver, then enter its address and pairing key."))
                    .font(.subheadline).foregroundStyle(.secondary)
                TextField(tr("عنوان مستقبل IPv4","Receiver IPv4 address"),text:$host)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .environment(\.layoutDirection,.leftToRight)
                    .accessibilityLabel(tr("عنوان مستقبل IPv4","Receiver IPv4 address"))
                SecureField(tr("رمز الاقتران (32 خانة)","Pairing key (32 hex digits)"),text:$key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .environment(\.layoutDirection,.leftToRight)
                    .accessibilityLabel(tr("رمز الاقتران","Pairing key"))
                Toggle(tr("أملك إذن استخدام الصوت، وأخبر المستمعين بأنه مُحوّل.",
                          "I have permission to use the voice and will tell listeners it is converted."),isOn:$consent)
                    .font(.footnote)
                Button(action:test) {
                    Label(tr("إرسال نغمة اختبار","Send test tone"), systemImage:"waveform.badge.checkmark")
                }.buttonStyle(.glass).disabled(!consent || host.isEmpty || key.isEmpty)
                Text(tr("اتصال محلي مشفّر، دون حفظ أو خادم. الاستقبال لا ينشئ ميكروفونًا افتراضيًا لواتساب.",
                        "Encrypted local audio, no storage or relay. Receiving audio does not create a WhatsApp virtual microphone."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(16)
            .background(.thinMaterial,in:RoundedRectangle(cornerRadius:20))
            .disabled(busy)
            .onChange(of:enabled) { _, value in if !value { consent = false; key = "" } }
    }
}
