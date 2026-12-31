import Foundation

struct Problem: LocalizedError, Sendable {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

enum InterfaceLanguage {
    static var arabic: Bool {
        switch UserDefaults.standard.string(forKey:"appLanguage") {
        case "en": false
        case "ar": true
        default: Locale.preferredLanguages.first?.hasPrefix("ar") == true
        }
    }
}

func copyText(_ english: String, _ arabic: String) -> String {
    InterfaceLanguage.arabic ? arabic : english
}

enum Languages {
    static let codes = "en zh de es ru ko fr ja pt tr pl ca nl ar sv it id hi fi vi he uk el ms cs ro da hu ta no th ur hr bg lt la mi ml cy sk te fa lv bn sr az sl kn et mk br eu is hy ne mn bs kk sq sw gl mr pa si km sn yo so af oc ka be tg sd gu am yi lo uz fo ht ps tk nn mt sa lb my bo tl mg as tt haw ln ha ba jw su yue".split(separator: " ").map(String.init)
    static let common = ["ar","en","fr","es","zh","ja","ko","de","it","pt","tr","hi","ru","uk","nl","fa","ur","id","vi","th","pl","sv"]
    static func name(_ code: String) -> String {
        Locale(identifier:InterfaceLanguage.arabic ? "ar" : "en").localizedString(forLanguageCode: code)?.localizedCapitalized ?? code.uppercased()
    }
    static func speechCode(_ code: String) -> String {
        ["en":"en-US","ar":"ar-SA","fr":"fr-FR","zh":"zh-CN","es":"es-ES","pt":"pt-BR","ja":"ja-JP","ko":"ko-KR","de":"de-DE","it":"it-IT"][code] ?? code
    }
}

struct Line: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var start: Int
    var end: Int
    var original: String
    var translated = ""
    var uncertain = false
    var reviewed = false

    var reviewReason: String? {
        guard !reviewed else { return nil }
        if uncertain { return copyText("Check the recording", "راجع التسجيل") }
        if translated.isEmpty { return nil }
        if Self.numbers(original) != Self.numbers(translated) {
            return copyText("Check numbers", "تحقّق من الأرقام")
        }
        if translated.count * 1000 > (end-start) * 23 {
            return copyText("Long for this scene", "النص طويل على المشهد")
        }
        return nil
    }
    static func numbers(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isNumber }).map { token in
            token.map { $0.wholeNumberValue.map(String.init) ?? String($0) }.joined()
        }.sorted()
    }
    static func clock(_ ms: Int, precise: Bool = false) -> String {
        let s = max(0, ms)/1000
        if precise { return String(format:"%02d:%02d:%02d,%03d", s/3600, s/60%60, s%60, max(0,ms)%1000) }
        return String(format:"%02d:%02d",s/60,s%60)
    }
}

struct Session: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var media: String
    var duration: Int
    var hasVideo: Bool
    var source: String
    var target: String
    var voice = ""
    var lines = [Line]()
    var cursor = 0
    var created = Date()
    var folder: URL { Self.root.appendingPathComponent(id.uuidString,isDirectory:true) }
    var url: URL { folder.appendingPathComponent(media) }
    static var root: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Sessions", isDirectory:true)
    }
    var ready: Bool { !lines.isEmpty && lines.allSatisfy { !$0.translated.isEmpty } }
    var complete: Bool { cursor >= duration && duration > 0 }

    mutating func apply(_ responses: [UUID:String], expected: Set<UUID>) throws {
        guard Set(responses.keys) == expected, responses.values.allSatisfy({ !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }),
              expected.isSubset(of: Set(lines.filter { $0.translated.isEmpty }.map(\.id))) else {
            throw Problem(copyText("Incomplete batch. Resume translation.", "الدفعة غير مكتملة. استأنف الترجمة."))
        }
        for i in lines.indices {
            if let translated = responses[lines[i].id] { lines[i].translated = translated.trimmingCharacters(in:.whitespacesAndNewlines) }
        }
    }

    func captions(bilingual: Bool) -> String {
        lines.enumerated().map { index, line in
            let text = line.translated.isEmpty ? line.original : (bilingual ? line.original + "\n" : "") + line.translated
            return "\(index+1)\n\(Line.clock(line.start,precise:true)) --> \(Line.clock(line.end,precise:true))\n\(text)\n"
        }.joined(separator:"\n")
    }
}
