import Foundation

/// Turns a spoken due date into a day. Never guesses: anything unclear gives nil, and anything loose is marked not exact.
public struct DateParser: Sendable {
    public struct Result: Equatable, Sendable { public let date: Date; public let exact: Bool }
    let meeting: Date
    let calendar: Calendar

    public init(meeting: Date, timeZone: TimeZone = .current) {
        var c = Calendar(identifier: .gregorian); c.timeZone = timeZone; c.firstWeekday = 2
        calendar = c; self.meeting = c.startOfDay(for: meeting)
    }

    private static let next = Set(["next", "agle", "agli", "agla", "अगले", "अगली", "अगला", "नेक्स्ट"]), this = Set(["this", "is", "isi", "इस", "इसी", "coming", "दिस", "कमिंग"])
    private static let week = Set(["week", "hafte", "hafta", "haftey", "हफ्ते", "हफ्ता", "सप्ताह", "वीक"].map(Normalizer.fold)), month = Set(["month", "mahine", "mahina", "महीने", "महीना", "मंथ"].map(Normalizer.fold))
    private static let days = Set(["din", "days", "day", "दिन", "दिनों", "डेज", "डे"]), weeks = week.union(["weeks", "हफ्तों", "वीक्स"])
    private static let end = Set(["end", "ant", "अंत", "एंड", "aakhir", "आखिर"]), after = Set(["after", "baad", "बाद", "आफ्टर"]), choice = Set(["or", "ya", "या", "ऑर"])
    private static let clock = Set(["baje", "बजे", "am", "pm", "एएम", "पीएम", "o", "clock"]), dayOfMonth = Set(["tarikh", "tareekh", "तारीख"])
    private static let filler = Set("""
        tak तक by until till on the of ko को se से ka का ke के ki की mein me में in within at ho hi ही sure end day eod evening morning shaam subah शाम सुबह night raat रात बाय टिल ऑन एंड डे मॉर्निंग इवनिंग ईओडी
        """.split(whereSeparator: \.isWhitespace).map { Normalizer.fold(String($0)) })

    public func parse(_ phrase: String) -> Result? {
        // 15/3 or 15-3-2027. Not 2-3, which is "2-3 din mein".
        if let m = phrase.firstMatch(of: /\b(\d{1,2})(?:\/|[\-.](?=\d{1,2}[\-.]\d))(\d{1,2})(?:[\/\-.](\d{2,4}))?\b/) {
            return day(Int(m.1)!, month: Int(m.2)!, year: m.3.flatMap { Int($0) }.map { $0 < 100 ? $0 + 2000 : $0 }).map { Result(date: $0, exact: true) }
        }
        let t = Normalizer.tokens(phrase)
        func has(_ s: Set<String>) -> Bool { t.contains(where: s.contains) }
        let nums = Normalizer.numbers(t).filter { n in !(n.range.upperBound < t.count && Self.clock.contains(t[n.range.upperBound])) }
        let dayAfterTomorrow = zip(t, t.dropFirst()).contains { ["after", "आफ्टर"].contains($0) && Normalizer.offsets[$1] == 1 }
        if has(Self.choice) || (has(Self.after) && !dayAfterTomorrow) { return nil }

        var used = Set<Int>(), date: Date?, exact = true
        func use(_ s: Set<String>) { for (i, w) in t.enumerated() where s.contains(w) { used.insert(i) } }
        for n in Normalizer.numbers(t) where !nums.contains(where: { $0.range == n.range }) { used.formUnion(n.range) }
        use(Self.clock); use(Self.filler)

        let monthsSaid = t.indices.filter { Normalizer.month(t[$0]) != nil }, weekdaysSaid = t.indices.filter { Normalizer.weekday(t[$0]) != nil }
        let offsets = t.indices.filter { Normalizer.offsets[t[$0]] != nil }
        guard Set(weekdaysSaid.map { Normalizer.weekday(t[$0]) }).count <= 1, monthsSaid.count <= 1, offsets.count <= 1 else { return nil }

        if let m = monthsSaid.first {
            let year = nums.first { $0.value >= 2000 && $0.value < 2100 }, dayNumber = nums.filter { $0.value <= 31 && $0.value >= 1 }
            guard dayNumber.count == 1, let d = dayNumber.first else { return nil }
            date = day(Int(d.value), month: Normalizer.month(t[m])!, year: year.map { Int($0.value) })
            used.insert(m); used.formUnion(d.range); if let year { used.formUnion(year.range) }
            if let w = weekdaysSaid.first {   // "Friday 25 December" must agree with itself
                used.insert(w)
                if let x = date, calendar.component(.weekday, from: x) != Normalizer.weekday(t[w])! { exact = false }
            }
        } else if let o = offsets.first {
            date = add(dayAfterTomorrow ? 2 : Normalizer.offsets[t[o]]!); used.insert(o); use(["after", "आफ्टर"])
            if !weekdaysSaid.isEmpty { used.formUnion(weekdaysSaid); if calendar.component(.weekday, from: date!) != Normalizer.weekday(t[weekdaysSaid[0]])! { exact = false } }
        } else if let w = weekdaysSaid.first {
            let want = Normalizer.weekday(t[w])!, today = calendar.component(.weekday, from: meeting); used.insert(w)
            if has(Self.next) {
                date = add((want + 5) % 7 - (today + 5) % 7 + 7)          // that day in the next Monday–Sunday week
            } else {
                let ahead = (want - today + 7) % 7
                date = add(ahead == 0 && !has(Self.this) ? 7 : ahead)
            }
            use(Self.next); use(Self.this); use(Self.week)
        } else if let n = nums.first, nums.count == 1, n.value == n.value.rounded(), n.range.upperBound < t.count {
            let unit = t[n.range.upperBound], k = Int(n.value); used.formUnion(n.range); used.insert(n.range.upperBound)
            if Self.dayOfMonth.contains(unit) {
                let now = calendar.dateComponents([.year, .month, .day], from: meeting)
                let m = k >= now.day! ? now.month! : now.month! % 12 + 1
                date = day(k, month: m, year: nil)
            } else if Self.days.contains(unit), k <= 366 { date = add(k)
            } else if Self.weeks.contains(unit), k <= 52 { date = add(7 * k) }
        } else if has(Self.month), has(Self.end), !has(Self.next) {
            let first = calendar.date(from: calendar.dateComponents([.year, .month], from: meeting))!
            date = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: first); use(Self.month); use(Self.end); use(Self.this)
        } else if has(Self.week), has(Self.next) || has(Self.end) || has(Self.this) {
            // Which day a "week" ends on is open, so Friday is shown with a Check.
            let friday = 4 - (calendar.component(.weekday, from: meeting) + 5) % 7
            date = add(friday + (has(Self.next) || friday < 0 ? 7 : 0)); exact = false; use(Self.week); use(Self.next); use(Self.end); use(Self.this)
        } else if t == ["eod"] || t == ["end", "of", "day"] || t == ["end", "of", "the", "day"] { date = meeting }

        guard let date else { return nil }
        return Result(date: date, exact: exact && used.count == t.count)   // unexplained words mean the phrase says more than was understood
    }

    private func add(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: meeting)! }

    /// A day without a year is the next one to come. More than 10 months away means it was probably just missed, so no guess.
    private func day(_ d: Int, month m: Int, year: Int?) -> Date? {
        func make(_ y: Int) -> Date? {
            let c = DateComponents(year: y, month: m, day: d)
            guard c.isValidDate(in: calendar) else { return nil }
            return calendar.date(from: c)
        }
        if let year { return make(year) }
        let y = calendar.component(.year, from: meeting)
        guard let x = make(y).flatMap({ $0 >= meeting ? $0 : nil }) ?? make(y + 1), x.timeIntervalSince(meeting) < 305 * 86_400 else { return nil }
        return x
    }
}
