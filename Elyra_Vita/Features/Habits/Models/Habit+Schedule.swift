import Foundation

// MARK: - Planung: Uhrzeit je Wochentag und fester Tag im Monat

extension Habit {
    // MARK: Uhrzeit je Wochentag

    /// Liest "2=15:00,6=13:00" in Minuten seit Mitternacht je Wochentag
    /// (1 = Sonntag). Ungültige Einträge werden übersprungen.
    static func parseWeekdayTimes(_ raw: String) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for entry in raw.split(separator: ",") {
            let parts = entry.split(separator: "=")
            guard parts.count == 2,
                  let weekday = Int(parts[0].trimmingCharacters(in: .whitespaces)),
                  (1 ... 7).contains(weekday) else { continue }
            let clock = parts[1].split(separator: ":")
            guard clock.count == 2,
                  let hour = Int(clock[0]), let minute = Int(clock[1]),
                  (0 ... 23).contains(hour), (0 ... 59).contains(minute) else { continue }
            result[weekday] = hour * 60 + minute
        }
        return result
    }

    /// Schreibt nur Tage, deren Uhrzeit von der gemeinsamen abweicht. Ohne
    /// Abweichung bleibt der Text leer (= alle Tage zur gemeinsamen Uhrzeit).
    static func encodeWeekdayTimes(_ times: [Int: Int], defaultMinutes: Int) -> String {
        times
            .filter { (1 ... 7).contains($0.key) && (0 ..< 24 * 60).contains($0.value) && $0.value != defaultMinutes }
            .sorted { $0.key < $1.key }
            .map { String(format: "%d=%02d:%02d", $0.key, $0.value / 60, $0.value % 60) }
            .joined(separator: ",")
    }

    /// Eigene Uhrzeiten je Wochentag; leer ohne Abweichung.
    var weekdayTimes: [Int: Int] {
        Habit.parseWeekdayTimes(weekdayTimesRaw)
    }

    /// Gemeinsame Uhrzeit in Minuten seit Mitternacht.
    var defaultReminderMinutes: Int {
        reminderHour * 60 + reminderMinute
    }

    /// Uhrzeit am Wochentag (1 = Sonntag) in Minuten. Eigene Uhrzeiten gelten
    /// nur bei festen Wochentagen; sonst immer die gemeinsame Uhrzeit.
    func reminderMinutes(for weekday: Int) -> Int {
        guard recurrence == .selectedDays else { return defaultReminderMinutes }
        return weekdayTimes[weekday] ?? defaultReminderMinutes
    }

    /// Uhrzeit am Wochentag als Stunde und Minute.
    func time(for weekday: Int) -> DateComponents {
        let minutes = reminderMinutes(for: weekday)
        return DateComponents(hour: minutes / 60, minute: minutes % 60)
    }

    func reminderMinutes(on date: Date, calendar: Calendar = .current) -> Int {
        reminderMinutes(for: calendar.component(.weekday, from: date))
    }

    /// Uhrzeit am Tag, ohne Erinnerung nil.
    func reminderTimeOrNil(on date: Date, calendar: Calendar = .current) -> String? {
        hasReminder ? Habit.timeText(minutes: reminderMinutes(on: date, calendar: calendar)) : nil
    }

    /// Ob mindestens ein gewählter Tag eine eigene Uhrzeit hat.
    var hasPerDayTimes: Bool {
        recurrence == .selectedDays && hasReminder && selectedWeekdays.contains {
            reminderMinutes(for: $0) != defaultReminderMinutes
        }
    }

    /// Gewählte Wochentage (1 = Sonntag) in der Reihenfolge der Woche
    /// (beginnend mit `calendar.firstWeekday`).
    var selectedWeekdays: [Int] {
        Habit.weekdaysInWeekOrder().filter { selectedWeekdaysMask & (1 << ($0 - 1)) != 0 }
    }

    static func weekdaysInWeekOrder(calendar: Calendar = .current) -> [Int] {
        (0 ..< 7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    // MARK: Texte

    /// „15:00“ nach Einstellung des Geräts (immer im Kalender des Geräts, damit
    /// Zeitzone von Erzeugen und Anzeigen übereinstimmen).
    static func timeText(minutes: Int) -> String {
        let components = DateComponents(hour: minutes / 60, minute: minutes % 60)
        return Calendar.current.date(from: components)?.formatted(date: .omitted, time: .shortened) ?? ""
    }

    /// „Mo–Do“ für drei und mehr Tage in Folge, sonst „Mo, Mi“.
    static func weekdayRangeText(_ weekdays: [Int], calendar: Calendar = .current) -> String {
        let order = weekdaysInWeekOrder(calendar: calendar)
        let names = calendar.shortStandaloneWeekdaySymbols
        let positions = weekdays.compactMap { order.firstIndex(of: $0) }.sorted()
        guard let first = positions.first, let last = positions.last else { return "" }
        if positions.count > 2, last - first == positions.count - 1 {
            return "\(names[order[first] - 1])–\(names[order[last] - 1])"
        }
        return positions.map { names[order[$0] - 1] }.joined(separator: ", ")
    }

    /// Satz für feste Wochentage: „Mo–Do 15:00 · Fr 13:00“. Ohne Erinnerung nur die Tage.
    static func weekdayScheduleText(
        weekdays: [Int],
        minutes: (Int) -> Int,
        showsTime: Bool,
        calendar: Calendar = .current
    ) -> String {
        let order = weekdaysInWeekOrder(calendar: calendar)
        let sorted = weekdays.sorted { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
        guard showsTime else { return weekdayRangeText(sorted, calendar: calendar) }
        var groups: [(minutes: Int, days: [Int])] = []
        for day in sorted {
            let value = minutes(day)
            if let index = groups.firstIndex(where: { $0.minutes == value }) {
                groups[index].days.append(day)
            } else {
                groups.append((value, [day]))
            }
        }
        return groups
            .map { "\(weekdayRangeText($0.days, calendar: calendar)) \(timeText(minutes: $0.minutes))" }
            .joined(separator: " · ")
    }

    /// Tage und Uhrzeiten fester Wochentage, z. B. „Mo–Do 15:00 · Fr 13:00“.
    var weekdayScheduleText: String {
        Habit.weekdayScheduleText(
            weekdays: selectedWeekdays,
            minutes: { reminderMinutes(for: $0) },
            showsTime: hasReminder
        )
    }

    /// „Am 15.“ oder „Am Monatsende“.
    var monthDayText: String {
        Habit.monthDayText(monthDay)
    }

    static func monthDayText(_ monthDay: Int) -> String {
        monthDay <= 0 ? "Am Monatsende" : "Am \(monthDay)."
    }

    // MARK: Fester Tag im Monat

    /// Tag im Monat, an dem die Gewohnheit im Monat von `date` fällig ist.
    /// Tag 29 bis 31 fällt in kürzeren Monaten auf den letzten Tag.
    func scheduledMonthDay(inMonthOf date: Date, calendar: Calendar = .current) -> Int {
        let length = calendar.range(of: .day, in: .month, for: date)?.count ?? 28
        return monthDay <= 0 ? length : min(monthDay, length)
    }

    /// Ob `date` ein geplanter Tag ist (feste Wochentage oder fester Tag im
    /// Monat). Bei allen anderen Wiederholungen ist jeder Tag möglich.
    func isScheduledDay(_ date: Date, calendar: Calendar = .current) -> Bool {
        switch recurrence {
        case .selectedDays:
            let weekday = calendar.component(.weekday, from: date)
            return selectedWeekdaysMask & (1 << (weekday - 1)) != 0
        case .monthDay:
            return calendar.component(.day, from: date) == scheduledMonthDay(inMonthOf: date, calendar: calendar)
        case .daily, .weekly, .monthly:
            return true
        }
    }

    /// Wird auf der Uhr und im Tagesfortschritt wie eine Tagesaufgabe gezählt:
    /// täglich, feste Wochentage und fester Tag im Monat. Wochen- und
    /// Monatsziele mit freier Wahl des Tages nicht.
    var hasFixedDays: Bool {
        switch recurrence {
        case .daily, .selectedDays, .monthDay: true
        case .weekly, .monthly: false
        }
    }
}
