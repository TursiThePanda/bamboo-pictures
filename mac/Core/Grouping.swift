import Foundation

/// Groups by the wall clock time at the place where a picture was taken, stored as ms as if it were UTC.
/// The same keys and titles as ../src/Grouping.cpp.
enum Grouping: String, Sendable, CaseIterable {
    case none, hour, day, week, month, year
    case folder     // has no key and title here, the library knows them

    struct Day: Equatable {
        var number: Int     // days since 1 January 1970
        var year: Int, month: Int, day: Int
        var weekday: Int { ((number + 3) % 7 + 7) % 7 + 1 }     // Monday = 1

        init(number: Int) {
            // Days to a date in the Gregorian calendar, without Calendar: it runs for every picture.
            self.number = number
            let z = number + 719_468
            let era = (z >= 0 ? z : z - 146_096) / 146_097
            let doe = z - era * 146_097
            let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
            let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
            let mp = (5 * doy + 2) / 153
            day = doy - (153 * mp + 2) / 5 + 1
            month = mp < 10 ? mp + 3 : mp - 9
            year = yoe + era * 400 + (month <= 2 ? 1 : 0)
        }

        /// ISO: the week belongs to the year of its Thursday.
        var week: Int {
            let thursday = Day(number: number - weekday + 4)
            var first = thursday.number
            while Day(number: first - 7).year == thursday.year { first -= 7 }
            return (thursday.number - first) / 7 + 1
        }
        func text(_ w: Words.Dates) -> String { Words.fill(w.day, [String(day), (w.inside ?? w.months)[month - 1], String(year)]) }
        var text: String { text(Words.shared.dates) }
        var monthText: String { let w = Words.shared.dates; return Words.fill(w.month, [w.months[month - 1], String(year)]) }
        /// Words that a search finds: in the language of the app and in English.
        var searchText: String { let e = "\(iso) \(text(Words.Dates()))"; return Words.shared.language == "en" ? e : "\(e) \(text) \(monthText)" }
        var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }
    }

    private static let dayLength = 86_400_000

    static func day(_ taken: Int) -> Day { Day(number: Int((Double(taken) / Double(dayLength)).rounded(.down))) }
    private static func minutes(_ taken: Int) -> Int { ((taken % dayLength + dayLength) % dayLength) / 60_000 }

    /// Two pictures belong together when they have the same key.
    func key(_ taken: Int) -> Int {
        if self == .none { return 0 }
        let d = Self.day(taken)
        switch self {
        case .none, .folder: return 0
        case .hour: return d.number * 24 + Self.minutes(taken) / 60
        case .day: return d.number
        case .week: return d.number - (d.weekday - 1)
        case .month: return d.year * 12 + d.month
        case .year: return d.year
        }
    }

    func title(_ taken: Int) -> String {
        let d = Self.day(taken)
        switch self {
        case .none, .folder: return ""
        case .hour: return Words.fill(Words.shared.dates.hour, [d.text, String(Self.minutes(taken) / 60)])
        case .day: return d.text
        case .week:
            let monday = Day(number: d.number - (d.weekday - 1))
            return Words.fill(Words.shared.dates.week, [String(d.week), monday.text, Day(number: monday.number + 6).text])
        case .month: return d.monthText
        case .year: return String(d.year)
        }
    }

    static func dateTimeText(_ taken: Int) -> String {
        let m = minutes(taken)
        return day(taken).text + String(format: ", %d:%02d", m / 60, m % 60)
    }

    /// A moment as the wall clock of this Mac shows it, in ms as if it were UTC.
    static func wallClock(_ ms: Int, zone: TimeZone = .current) -> Int {
        ms + zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(ms) / 1000)) * 1000
    }

    /// "yyyy:MM:dd HH:mm:ss" as cameras write it; nil when it is not a date.
    static func exif(_ text: String) -> Int? {
        let n = text.prefix(19).split(whereSeparator: { ": -T".contains($0) }).map { Int($0) }
        guard n.count == 6, let y = n[0], let mo = n[1], let d = n[2], let h = n[3], let mi = n[4], let s = n[5],
              y >= 1826, y < 10_000, (1...12).contains(mo), (1...31).contains(d), (0...23).contains(h), (0...59).contains(mi), (0...60).contains(s) else { return nil }
        let yy = mo <= 2 ? y - 1 : y, era = yy / 400, yoe = yy - era * 400
        let doy = (153 * (mo > 2 ? mo - 3 : mo + 9) + 2) / 5 + d - 1
        let number = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
        guard Day(number: number).day == d else { return nil }  // 31 February
        return number * dayLength + ((h * 60 + mi) * 60 + s) * 1000
    }
}
