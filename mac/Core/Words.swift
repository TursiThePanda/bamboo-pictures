import Foundation

/// Texts of the app in its language. The English text is the key; case does not matter in it. The tables are in ../../i18n and
/// the Qt version reads the same ones (../../src/Words.cpp).
struct Words: Sendable {
    struct Dates: Codable, Sendable {
        var day = "%1 %2 %3", month = "%1 %2", hour = "%1, %2:00", week = "Week %1, %2 to %3"
        var months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        /// As they stand inside of a date, where that differs.
        var inside: [String]?
    }
    struct Table: Codable, Sendable { var dates: Dates; var plurals: [String: [String]]; var texts: [String: String] }

    static let languages: [(code: String, name: String)] = [("en", "English"), ("cs", "Čeština"), ("de", "Deutsch"), ("fr", "Français"), ("pl", "Polski"), ("es", "Español"), ("it", "Italiano")]
    /// Both are set before the first text is asked for. Tests do not follow the language of the system.
    nonisolated(unsafe) static var forced: String?
    nonisolated(unsafe) static var folder = Bundle.main.resourceURL?.appendingPathComponent("Languages")
    static let shared = Words(forced ?? Bundle.main.preferredLocalizations.first ?? "en", in: folder)

    let language: String
    let dates: Dates
    private let texts: [String: String], plurals: [String: [String]], english: [String: [String]]

    init(_ language: String, in folder: URL?) {
        func table(_ l: String) -> Table? { folder.flatMap { try? JSONDecoder().decode(Table.self, from: Data(contentsOf: $0.appendingPathComponent(l + ".json"))) } }
        func low<T>(_ d: [String: T]?) -> [String: T] { Dictionary((d ?? [:]).map { ($0.key.lowercased(), $0.value) }) { a, _ in a } }
        let own = language == "en" ? nil : table(language)
        self.language = own == nil ? "en" : language
        dates = own?.dates ?? Dates()
        texts = low(own?.texts); plurals = low(own?.plurals); english = low(table("en")?.plurals)
    }
    func text(_ s: String) -> String { texts[s.lowercased()] ?? s }
    func knows(_ s: String) -> Bool { texts[s.lowercased()] != nil || plurals[s.lowercased()] != nil }
    func text(_ s: String, count n: Int) -> String {
        let k = s.lowercased()
        let form: String
        if let p = plurals[k] { form = p[min(Self.form(n, language), p.count - 1)] }
        else if let p = english[k] { form = p[n == 1 ? 0 : 1] }
        else { form = s }
        return form.replacingOccurrences(of: "%n", with: String(n))
    }
    /// 0 for one, 1 for more; Czech and Polish have a form for a few and one for many.
    static func form(_ n: Int, _ language: String) -> Int {
        switch language {
        case "cs": return n == 1 ? 0 : (2...4).contains(n) ? 1 : 2
        case "pl": return n == 1 ? 0 : (2...4).contains(n % 10) && !(12...14).contains(n % 100) ? 1 : 2
        case "fr": return n < 2 ? 0 : 1
        default: return n == 1 ? 0 : 1
        }
    }
    static func fill(_ s: String, _ parts: [String]) -> String {
        // From left to right, so a name with "%1" in it stays as it is.
        var out = "", rest = s[...]
        while let i = rest.firstIndex(of: "%") {
            out += rest[..<i]
            let j = rest.index(after: i)
            if j < rest.endIndex, let n = rest[j].wholeNumberValue, parts.indices.contains(n - 1) { out += parts[n - 1]; rest = rest[rest.index(after: j)...] } else { out += "%"; rest = rest[j...] }
        }
        return out + rest
    }
}

/// The text in the language of the app; %1, %2… are filled with the parts.
func tr(_ s: String, _ parts: String...) -> String { parts.isEmpty ? Words.shared.text(s) : Words.fill(Words.shared.text(s), parts) }
/// With a number, %n, which chooses the form.
func trn(_ s: String, _ n: Int, _ parts: String...) -> String { Words.fill(Words.shared.text(s, count: n), parts) }
