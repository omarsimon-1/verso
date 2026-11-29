import Foundation

/// A local calendar day (YYYY-MM-DD), independent of UTC offsets.
public struct VersoDayKey: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init?(iso: String) {
        let parts = iso.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]),
              (1...12).contains(m),
              (1...31).contains(d)
        else { return nil }
        self.year = y
        self.month = m
        self.day = d
    }

    public init(date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = c.year ?? 1970
        self.month = c.month ?? 1
        self.day = c.day ?? 1
    }

    public static func today(calendar: Calendar = .current) -> VersoDayKey {
        VersoDayKey(date: Date(), calendar: calendar)
    }

    public var isoString: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var description: String { isoString }

    public var localDate: Date {
        var c = DateComponents()
        c.year = year
        c.month = month
        c.day = day
        c.hour = 12
        return Calendar.current.date(from: c) ?? Date()
    }

    public func adding(days: Int) -> VersoDayKey {
        guard let d = Calendar.current.date(byAdding: .day, value: days, to: localDate) else { return self }
        return VersoDayKey(date: d)
    }

    public func adding(months: Int) -> VersoDayKey {
        guard let d = Calendar.current.date(byAdding: .month, value: months, to: localDate) else { return self }
        return VersoDayKey(date: d)
    }

    public var firstOfMonth: VersoDayKey {
        VersoDayKey(year: year, month: month, day: 1)
    }

    /// 0 = Monday .. 6 = Sunday (matches chrono's `num_days_from_monday`).
    public var weekdayFromMonday: Int {
        let w = Calendar.current.component(.weekday, from: localDate) // 1 = Sun, 2 = Mon .. 7 = Sat
        return (w + 5) % 7
    }

    public var daysInMonth: Int {
        Calendar.current.range(of: .day, in: .month, for: localDate)?.count ?? 30
    }

    /// Formats as e.g. "Wednesday, November 11, 2026" (matching Linux `%A, %B %-d, %Y`).
    public var headerTitle: String {
        Self.headerFormatter.string(from: localDate)
    }

    /// Formats as e.g. "November 2026" (matching Linux `%B %Y`).
    public var monthYearTitle: String {
        Self.monthYearFormatter.string(from: localDate)
    }

    /// Formats as e.g. "November" (matching Linux `%B`).
    public var monthName: String {
        Self.monthFormatter.string(from: localDate)
    }

    /// Formats as e.g. "Wed Nov 11, 2026" (matching Linux `%a %b %-d, %Y`).
    public var shortDateTitle: String {
        Self.shortDateFormatter.string(from: localDate)
    }

    public static func < (lhs: VersoDayKey, rhs: VersoDayKey) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }

    private static let headerFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE, MMMM d, yyyy"
        return f
    }()

    private static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMMM yyyy"
        return f
    }()

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMMM"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE MMM d, yyyy"
        return f
    }()
}

public struct VersoMedia: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var file: String
    public var name: String
    public var video: Bool

    public var id: String { file }

    public init(file: String, name: String, video: Bool) {
        self.file = file
        self.name = name
        self.video = video
    }
}

public struct VersoEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var created: String
    public var text: String
    public var media: [VersoMedia]
    public var `private`: Bool

    public init(
        id: String = "",
        created: String = VersoEntry.formatLocalRFC3339(Date()),
        text: String = "",
        media: [VersoMedia] = [],
        private isPrivate: Bool = false
    ) {
        self.id = id
        self.created = created
        self.text = text
        self.media = media
        self.private = isPrivate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.created = try c.decode(String.self, forKey: .created)
        self.text = try c.decode(String.self, forKey: .text)
        self.media = try c.decodeIfPresent([VersoMedia].self, forKey: .media) ?? []
        self.private = try c.decodeIfPresent(Bool.self, forKey: .private) ?? false
    }

    public var dayKey: VersoDayKey {
        // RFC3339 starts with YYYY-MM-DD in the recorded local offset.
        if created.count >= 10, let key = VersoDayKey(iso: String(created.prefix(10))) {
            return key
        }
        return VersoDayKey(date: createdDate)
    }

    public var createdDate: Date {
        if let d = Self.parseRFC3339(created) {
            return d
        }
        return Date()
    }

    /// Formats as e.g. "7:40 AM" (matching Linux `%-I:%M %p`), using the time encoded in RFC3339.
    public var timeLabel: String {
        // Parse HH:MM directly from RFC3339 local time if available so offset is preserved faithfully.
        if let tIdx = created.firstIndex(of: "T") {
            let afterT = created[created.index(after: tIdx)...]
            if afterT.count >= 5 {
                let hhStr = afterT.prefix(2)
                let mmStr = afterT.dropFirst(3).prefix(2)
                if let h24 = Int(hhStr), let min = Int(mmStr), (0..<24).contains(h24), (0..<60).contains(min) {
                    let ampm = h24 < 12 ? "AM" : "PM"
                    let h12 = h24 % 12 == 0 ? 12 : h24 % 12
                    return String(format: "%d:%02d %@", h12, min, ampm)
                }
            }
        }
        return Self.timeFormatter.string(from: createdDate)
    }

    /// The small line above an entry: its time, and whether it is private.
    public var stampLabel: String {
        switch (id.isEmpty, self.private) {
        case (true, false): return ""
        case (true, true): return "private"
        case (false, false): return timeLabel
        case (false, true): return "\(timeLabel) · private"
        }
    }

    public static func makeEntryID(from date: Date = Date()) -> String {
        Self.idFormatter.string(from: date)
    }

    public static func formatLocalRFC3339(_ date: Date = Date()) -> String {
        Self.rfc3339Writer.string(from: date)
    }

    public static func parseRFC3339(_ s: String) -> Date? {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: s) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: s)
    }

    private static let idFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyyMMdd'T'HHmmssSSS"
        return f
    }()

    private static let rfc3339Writer: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "h:mm a"
        return f
    }()
}

public struct VersoSearchHit: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let date: String
    public let time: String
    public let snippet: String

    public var dayKey: VersoDayKey? {
        VersoDayKey(iso: date)
    }
}

public struct VersoMdRun: Codable, Equatable, Sendable {
    public var text: String
    public var tags: [String]

    public init(text: String, tags: [String] = []) {
        self.text = text
        self.tags = tags
    }
}

public enum VersoMdLine: Equatable, Sendable {
    case privateMark
    case hr
    /// A question written by an agent ("Prompt me"), stored as `<!--prompt--> …`.
    case prompt(String)
    case text(block: String?, bullet: Bool, runs: [VersoMdRun])
}

extension VersoMdLine: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, block, bullet, runs, text
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "private_mark":
            self = .privateMark
        case "hr":
            self = .hr
        case "prompt":
            self = .prompt(try c.decodeIfPresent(String.self, forKey: .text) ?? "")
        default:
            let block = try c.decodeIfPresent(String.self, forKey: .block)
            let bullet = try c.decodeIfPresent(Bool.self, forKey: .bullet) ?? false
            let runs = try c.decodeIfPresent([VersoMdRun].self, forKey: .runs) ?? []
            self = .text(block: block, bullet: bullet, runs: runs)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .privateMark:
            try c.encode("private_mark", forKey: .kind)
        case .hr:
            try c.encode("hr", forKey: .kind)
        case let .prompt(text):
            try c.encode("prompt", forKey: .kind)
            try c.encode(text, forKey: .text)
        case let .text(block, bullet, runs):
            try c.encode("text", forKey: .kind)
            try c.encodeIfPresent(block, forKey: .block)
            try c.encode(bullet, forKey: .bullet)
            try c.encode(runs, forKey: .runs)
        }
    }
}

public struct VersoJournalStats: Equatable, Sendable {
    public let monthDays: Int
    public let monthWords: Int
    public let monthChars: Int
    public let totalDays: Int
    public let totalWords: Int
    public let totalChars: Int
    public let currentStreak: Int
    public let longestStreak: Int

    public static func compute(
        entries: [VersoEntry],
        month: VersoDayKey,
        today: VersoDayKey = .today()
    ) -> VersoJournalStats {
        var byDay: [VersoDayKey: [VersoEntry]] = [:]
        // Agent-written prompts are not the writer's words: an entry holding nothing
        // else does not count as a written day.
        for e in entries where e.hasAuthoredContent {
            byDay[e.dayKey, default: []].append(e)
        }
        let sortedDays = byDay.keys.sorted()

        var mDays = 0, mWords = 0, mChars = 0
        var totalWords = 0, totalChars = 0
        var longest = 0, run = 0
        var prev: VersoDayKey? = nil

        for d in sortedDays {
            let es = byDay[d] ?? []
            var w = 0
            var c = 0
            for e in es {
                let p = VersoText.plain(e.text)
                w += p.split(whereSeparator: { $0.isWhitespace }).count
                c += p.filter { $0 != "\n" }.count
            }
            totalWords += w
            totalChars += c
            if d.year == month.year && d.month == month.month {
                mDays += 1
                mWords += w
                mChars += c
            }
            if let p = prev, p.adding(days: 1) == d {
                run += 1
            } else {
                run = 1
            }
            longest = max(longest, run)
            prev = d
        }

        var streak = 0
        var cur: VersoDayKey = byDay[today] != nil ? today : today.adding(days: -1)
        while byDay[cur] != nil {
            streak += 1
            cur = cur.adding(days: -1)
        }

        return VersoJournalStats(
            monthDays: mDays,
            monthWords: mWords,
            monthChars: mChars,
            totalDays: byDay.count,
            totalWords: totalWords,
            totalChars: totalChars,
            currentStreak: streak,
            longestStreak: longest
        )
    }

    public static func thousands(_ n: Int) -> String {
        let chars = Array(String(n))
        var out = ""
        out.reserveCapacity(chars.count + chars.count / 3)
        for (i, c) in chars.enumerated() {
            if i > 0 && (chars.count - i) % 3 == 0 {
                out.append(",")
            }
            out.append(c)
        }
        return out
    }
}
