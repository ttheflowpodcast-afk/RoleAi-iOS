import Foundation

enum DubReviewRules {
    static let markingLanguages = Set("af am ar az be bg bn bs ca ckb cs cy da de el en eo es et eu fa fi fo fr ga gl gu ha he hi hr hu hy id is it ja jv ka kk kn ko ky lb lt lv mk ml mn mr ms mt ne nl no or pa pl ps pt ro ru rw sd si sk sl so sq sr su sv sw ta te tg tl tr tt ug uk ur uz vi xh yo zh zu".split(separator: " ").map(String.init))

    static func addition(label: Int, probability: Float, word: String, next: String?,
                         locale: String) -> String {
        guard probability.isFinite, probability >= 0.97, probability <= 1,
              word.count > 1, word.allSatisfy(\.isLetter),
              !word.allSatisfy(\.isUppercase) else { return "" }
        let lang = DubRecognition.language(locale)
        guard markingLanguages.contains(lang) else { return "" }
        if label == 1 && next == nil {
            if ["ja","zh"].contains(lang) { return "。" }
            if ["hi","bn"].contains(lang) { return "।" }
            return "."
        }
        guard label == 2, let next, next.count > 1, next.allSatisfy(\.isLetter) else { return "" }
        if ["ar","fa","ur","ckb","ps","sd","ug"].contains(lang) { return "،" }
        return ["zh","ja"].contains(lang) ? "，" : ","
    }

    static func proposal(_ value: String, for text: String) -> String? {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != text, clean != "=", !clean.contains("<|"),
              !clean.contains("\n"), !clean.contains("<think>"),
              clean.count <= max(30, text.count * 2), clean.count * 3 >= text.count else { return nil }
        return clean
    }

    static func mark(_ cue: inout DubCue, value: String, target: Bool) {
        let before = target ? cue.translation : cue.source
        guard !value.isEmpty, value != before else { return }
        let rows = before.components(separatedBy: "\n"), changes = value.components(separatedBy: "\n")
        guard rows.count == changes.count else { return }
        for (oldRow, newRow) in zip(rows, changes) {
            let old = oldRow.split(separator: " "), new = newRow.split(separator: " ")
            guard old.count == new.count else { return }
            for (word, replacement) in zip(old, new) where word != replacement {
                guard word.count > 1, word.allSatisfy(\.isLetter),
                      let mark = replacement.last, ".،,。，।".contains(mark),
                      replacement.dropLast() == word else { return }
            }
        }
        cue.remember()
        if target {
            cue.translation = value
            cue.proofTranslation = nil
        } else {
            cue.source = value
            cue.proofSource = nil
        }
    }
}
