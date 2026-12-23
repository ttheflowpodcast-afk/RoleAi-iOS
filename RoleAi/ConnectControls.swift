import SwiftUI

struct ConnectControls: View {
    let english: Bool
    @Binding var enabled: Bool
    @Binding var host: String
    @Binding var consent: Bool
    let busy: Bool
    let test: () -> Void
    let pairingCode: String?
    let approved: Bool
    let status: String
    let diagnostic: String
    let confirm: () -> Void
    let cancel: () -> Void

    private func tr(_ ar: String, _ en: String) -> String { english ? en : ar }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:12) {
                Toggle(isOn:$enabled) {
                    Label("RoleAi Connect HQ",systemImage:"wifi").font(.headline)
                }
                if enabled {
                    Text(tr("شغّل المستقبل على أندرويد، ثم أدخل عنوانه. سيظهر رمز من 4 أرقام على الجهازين للمقارنة.",
                            "Start the Android receiver and enter its address. A four-digit code will appear on both devices."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    TextField(tr("عنوان مستقبل IPv4","Receiver IPv4 address"),text:$host)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .environment(\.layoutDirection,.leftToRight)
                    Toggle(tr("أملك إذن استخدام الصوت، وأخبر المستمعين بأنه مُحوّل.",
                              "I have permission to use the voice and will tell listeners it is converted."),isOn:$consent)
                        .font(.footnote)
                    Button(action:test) {
                        Label(tr("نغمة اختبار لمدة ثانيتين","Two-second test tone"),systemImage:"waveform.badge.checkmark")
                    }.buttonStyle(.glass).disabled(!consent || host.isEmpty)
                    Text(tr("تنتهي جلسة النغمة تلقائياً بعد ثانيتين؛ البث المباشر يستمر حتى إيقافه. PCM 48 kHz مشفّر. جودة النموذج الفعلية قد تكون أقل. لا ميكروفون افتراضي أو خادم.",
                            "The test session closes after two seconds; Live continues until stopped. Encrypted 48 kHz PCM transport; model bandwidth may be lower. No virtual mic or relay."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.disabled(busy)
            if enabled && !status.isEmpty {
                Text(status).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .accessibilityHint(tr("حالة الاتصال","Connection status"))
                if !diagnostic.isEmpty && !busy {
                    ShareLink(item:diagnostic) {
                        Label(tr("مشاركة تقرير الاتصال (دون بيانات خاصة)","Share connection report (no private data)"),systemImage:"square.and.arrow.up")
                    }.buttonStyle(.glass)
                }
            }
            if let pairingCode {
                VStack(alignment:.center,spacing:10) {
                    Text(tr("تحقق من الاقتران","Verify pairing")).font(.headline)
                    Text(pairingCode)
                        .font(.system(size:36,weight:.semibold,design:.monospaced))
                        .environment(\.layoutDirection,.leftToRight)
                        .accessibilityLabel(tr("رمز المقارنة ","Comparison code ")+pairingCode)
                    Text(tr("قارن الرقم مع الرقم على أندرويد، ثم أكّد على الهاتفين. لا تؤكّد إذا اختلف الرقم.",
                            "Compare the code on Android, then confirm on both phones. Do not confirm mismatched codes."))
                        .multilineTextAlignment(.center).font(.footnote)
                    if approved {
                        ProgressView(tr("في انتظار تأكيد أندرويد…","Waiting for Android confirmation…"))
                    } else {
                        Button(action:confirm) {
                            Label(tr("الرقمان متطابقان","Codes match"),systemImage:"checkmark.shield")
                                .frame(maxWidth:.infinity)
                        }.buttonStyle(.glassProminent)
                    }
                    Button(role:.cancel,action:cancel) {
                        Text(tr("إلغاء / الرقمان مختلفان","Cancel / codes differ"))
                    }.buttonStyle(.glass)
                }.frame(maxWidth:.infinity).padding(14)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
            } else if busy && enabled {
                Button(role:.cancel,action:cancel) {
                    Text(tr("إيقاف اتصال Connect","Stop Connect"))
                }.buttonStyle(.glass)
            }
        }.padding(16)
            .background(.thinMaterial,in:RoundedRectangle(cornerRadius:20))
            .onChange(of:enabled) { _,value in if !value { consent = false } }
    }
}
