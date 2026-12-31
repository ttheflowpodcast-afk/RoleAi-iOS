import SwiftUI

struct RenderStorage:View {
    @Bindable var p:MusicProject
    @State private var bytes:Int?
    @AppStorage("StudioRenderLimitGiB") private var limit = 1
    @State private var confirm = false

    var body:some View {
        let ar = p.language.arabic
        List {
            Section {
                if let bytes {
                    LabeledContent(ar ? "المساحة المستخدمة" : "Used",value:Int64(bytes).formatted(.byteCount(style:.file)))
                    if limit > 0 {
                        ProgressView(value:min(1,Double(bytes)/Double(StorageBudget.renderLimit(limit)))).tint(.teal)
                    }
                    Picker(ar ? "حد التخزين" : "Storage limit",selection:$limit) {
                        Text(ar ? "إيقاف التخزين الجديد" : "No new cache").tag(-1)
                        Text("512 MiB").tag(1)
                        Text(ar ? "حسب المساحة المتاحة" : "Available space").tag(0)
                        ForEach([2,4,8,16],id:\.self) { size in Text("\(size) GiB").tag(size) }
                    }
                } else { ProgressView() }
            } footer: {
                Text(ar ? "تبقى النتائج على الجهاز حتى تمسحها. عند بلوغ الحد أو انخفاض المساحة، تبقى النتائج الجديدة مؤقتة. احفظ المقاطع المهمة في المكتبة." :
                    "Renders stay on this device until cleared. New results are temporary at your limit or when space is low. Save important tracks to your library.")
            }
            Button(p.t("Clear rendered files"),role:.destructive) { confirm = true }
                .disabled(p.busy || p.audio.active != nil || (bytes ?? 0) == 0)
        }.studioScrollFade()
        .navigationTitle(p.t("Render cache"))
        .task {
            do { bytes = try await p.worker.bytesUsed() }
            catch { p.error = error.localizedDescription }
        }
        .confirmationDialog(p.t("Clear rendered files"),isPresented:$confirm) {
            Button(p.t("Clear rendered files"),role:.destructive) {
                Task {
                    do {
                        try await p.worker.purgeRenders()
                        p.results = [:];p.preview = nil;p.wave = [];p.states = [:];bytes = 0
                    } catch { p.error = error.localizedDescription }
                }
            }
        } message: {
            Text(ar ? "ستبقى النماذج والتسجيلات والمشاريع محفوظة." : "Models, recordings and projects will be kept.")
        }
    }
}
