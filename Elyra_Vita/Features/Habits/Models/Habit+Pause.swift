import Foundation

// MARK: - Pause

/// Ein Pausenzeitraum einer Gewohnheit aus ganzen Kalendertagen, Anfang und
/// Ende eingeschlossen. Ohne Ende läuft die Pause, bis du sie beendest.
struct HabitPause: Equatable, Hashable, Sendable {
    /// Beginn des ersten Pausentags.
    var start: Date
    /// Beginn des letzten Pausentags; nil = offen.
    var end: Date?

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.startOfDay(for: date)
        guard day >= start else { return false }
        guard let end else { return true }
        return day <= end
    }
}

extension Habit {
    /// Wie weit eine Pause rückwirkend beginnen darf (Urlaub schon begonnen).
    static let pauseBackdateDays = 14

    // MARK: Text lesen und schreiben

    /// Liest "2026-12-20/2027-01-16;2027-03-01/". Ungültige Einträge werden
    /// übersprungen; überlappende oder angrenzende Zeiträume zusammengelegt.
    static func parsePauses(_ raw: String, calendar: Calendar = .current) -> [HabitPause] {
        let pauses = raw.split(separator: ";").compactMap { entry -> HabitPause? in
            let parts = entry.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, let start = pauseDay(from: parts[0], calendar: calendar) else { return nil }
            if parts[1].trimmingCharacters(in: .whitespaces).isEmpty {
                return HabitPause(start: start, end: nil)
            }
            guard let end = pauseDay(from: parts[1], calendar: calendar), end >= start else { return nil }
            return HabitPause(start: start, end: end)
        }
        return normalizedPauses(pauses, calendar: calendar)
    }

    /// Schreibt die Zeiträume sortiert und zusammengelegt; ohne Pause leer.
    static func encodePauses(_ pauses: [HabitPause], calendar: Calendar = .current) -> String {
        normalizedPauses(pauses, calendar: calendar)
            .map { "\(pauseDayText($0.start, calendar: calendar))/\($0.end.map { pauseDayText($0, calendar: calendar) } ?? "")" }
            .joined(separator: ";")
    }

    /// Sortiert nach Beginn und legt Zeiträume zusammen, die sich überlappen
    /// oder direkt aneinander anschließen. Ein offener Zeitraum schluckt alle späteren.
    static func normalizedPauses(_ pauses: [HabitPause], calendar: Calendar = .current) -> [HabitPause] {
        let cleaned = pauses.compactMap { pause -> HabitPause? in
            let start = calendar.startOfDay(for: pause.start)
            let end = pause.end.map { calendar.startOfDay(for: $0) }
            if let end, end < start { return nil }
            return HabitPause(start: start, end: end)
        }
        .sorted { $0.start < $1.start }

        var result: [HabitPause] = []
        for pause in cleaned {
            guard var last = result.last else {
                result.append(pause)
                continue
            }
            guard let lastEnd = last.end else { continue }
            let dayAfter = calendar.date(byAdding: .day, value: 1, to: lastEnd) ?? lastEnd
            if pause.start <= dayAfter {
                if let end = pause.end {
                    last.end = max(lastEnd, end)
                } else {
                    last.end = nil
                }
                result[result.count - 1] = last
            } else {
                result.append(pause)
            }
        }
        return result
    }

    private static func pauseDay(from text: Substring, calendar: Calendar) -> Date? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1 ... 9999).contains(year), (1 ... 12).contains(month), (1 ... 31).contains(day),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day))
        else { return nil }
        // 31. Februar und ähnliche Tage gibt es nicht.
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }

    private static func pauseDayText(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    // MARK: Abfragen

    /// Alle Pausen, sortiert und zusammengelegt.
    func pauses(calendar: Calendar = .current) -> [HabitPause] {
        pausesRaw.isEmpty ? [] : Habit.parsePauses(pausesRaw, calendar: calendar)
    }

    /// Ob die Gewohnheit an diesem Tag pausiert ist.
    func isPaused(on date: Date, calendar: Calendar = .current) -> Bool {
        pause(on: date, calendar: calendar) != nil
    }

    /// Die Pause, die diesen Tag enthält.
    func pause(on date: Date, calendar: Calendar = .current) -> HabitPause? {
        guard !pausesRaw.isEmpty else { return nil }
        return pauses(calendar: calendar).first { $0.contains(date, calendar: calendar) }
    }

    /// Die laufende Pause oder, ohne sie, die nächste geplante. Diese eine
    /// Pause zeigt und ändert das Bearbeiten-Blatt; frühere bleiben, wie sie sind.
    func currentOrUpcomingPause(from date: Date = .now, calendar: Calendar = .current) -> HabitPause? {
        guard !pausesRaw.isEmpty else { return nil }
        let today = calendar.startOfDay(for: date)
        return pauses(calendar: calendar).first { pause in
            pause.end.map { $0 >= today } ?? true
        }
    }

    /// Ob ab heute eine Pause läuft oder geplant ist. Dann plant die App
    /// einzelne Erinnerungen statt wiederkehrender.
    func hasPause(from date: Date, calendar: Calendar = .current) -> Bool {
        currentOrUpcomingPause(from: date, calendar: calendar) != nil
    }

    /// Frühester erlaubter Beginn einer neuen Pause.
    static func earliestPauseStart(today: Date = .now, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: today)
        return calendar.date(byAdding: .day, value: -pauseBackdateDays, to: start) ?? start
    }

    // MARK: Ändern

    /// Fügt eine Pause hinzu; Überschneidungen mit bestehenden werden zusammengelegt.
    func addPause(_ pause: HabitPause, calendar: Calendar = .current) {
        let encoded = Habit.encodePauses(pauses(calendar: calendar) + [pause], calendar: calendar)
        guard encoded != pausesRaw else { return }
        pausesRaw = encoded
        updatedAt = .now
    }

    /// Ersetzt die laufende oder nächste Pause (siehe `currentOrUpcomingPause`).
    /// Mit nil endet eine laufende Pause gestern, damit die vergangenen
    /// Pausentage die Serie weiter schützen; eine geplante fällt weg.
    func setPause(_ pause: HabitPause?, today: Date = .now, calendar: Calendar = .current) {
        var list = pauses(calendar: calendar)
        let day = calendar.startOfDay(for: today)
        if let old = currentOrUpcomingPause(from: day, calendar: calendar) {
            list.removeAll { $0 == old }
            if pause == nil, old.start < day, let yesterday = calendar.date(byAdding: .day, value: -1, to: day) {
                list.append(HabitPause(start: old.start, end: yesterday))
            }
        }
        if let pause {
            list.append(pause)
        }
        let encoded = Habit.encodePauses(list, calendar: calendar)
        guard encoded != pausesRaw else { return }
        pausesRaw = encoded
        updatedAt = .now
    }

    /// Beendet eine heute laufende Pause: Ab heute ist die Gewohnheit wieder
    /// fällig. Vergangene Pausentage und spätere geplante Pausen bleiben.
    func endPause(today: Date = .now, calendar: Calendar = .current) {
        guard isPaused(on: today, calendar: calendar) else { return }
        setPause(nil, today: today, calendar: calendar)
    }

    // MARK: Wochen- und Monatsziele

    /// Ziel im Wochen- oder Monatszeitraum von `date`. Bei teilweiser Pause
    /// anteilig kleiner (aufgerundet, mindestens 1); nil, wenn der ganze
    /// Zeitraum pausiert ist. Für andere Wiederholungen das gespeicherte Ziel.
    func periodTarget(on date: Date, calendar: Calendar = .current) -> Int? {
        let target = max(targetCount, 1)
        let component: Calendar.Component
        switch recurrence {
        case .weekly: component = .weekOfYear
        case .monthly: component = .month
        case .daily, .selectedDays, .monthDay: return target
        }
        let list = pauses(calendar: calendar)
        guard !list.isEmpty, let interval = calendar.dateInterval(of: component, for: date) else { return target }
        var total = 0
        var active = 0
        var cursor = calendar.startOfDay(for: interval.start)
        while cursor < interval.end {
            total += 1
            if !list.contains(where: { $0.contains(cursor, calendar: calendar) }) { active += 1 }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        guard total > 0, active < total else { return target }
        guard active > 0 else { return nil }
        return max(1, Int((Double(target * active) / Double(total)).rounded(.up)))
    }

    // MARK: Texte

    /// „Pausiert bis 16. Jan.“ oder „Pausiert“ bei offenem Ende; nil ohne Pause an dem Tag.
    func pauseText(on date: Date, calendar: Calendar = .current) -> String? {
        guard let pause = pause(on: date, calendar: calendar) else { return nil }
        guard let end = pause.end else { return "Pausiert" }
        return "Pausiert bis \(Habit.pauseDateText(end, relativeTo: date, calendar: calendar))"
    }

    /// „16. Jan.“; mit Jahreszahl erst, wenn das Datum mehr als ein halbes Jahr entfernt ist.
    static func pauseDateText(_ date: Date, relativeTo reference: Date = .now, calendar: Calendar = .current) -> String {
        let distance = abs(calendar.dateComponents([.day], from: reference, to: date).day ?? 0)
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: reference) || distance < 180
        let style = Date.FormatStyle(date: .omitted, time: .omitted, timeZone: calendar.timeZone)
            .day()
            .month(.abbreviated)
        return sameYear ? date.formatted(style) : date.formatted(style.year())
    }
}
