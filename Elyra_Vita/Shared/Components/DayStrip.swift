import PasukiUI
import SwiftUI

// MARK: - DayStrip

/// Tagesstreifen unter dem Titel: sieben Tage bis heute zum Antippen, so ist
/// gestern immer einen Tipp entfernt. Wischen zeigt die Woche davor. Bei sehr großer Schrift passen sieben Tage nicht
/// nebeneinander; dann erscheint die schmale Navigation „‹ Tag ›“.
/// Auf den gewählten Tag wird gebucht, Tage nach heute fehlen deshalb.
struct DayStrip: View {
    @Binding var selectedDate: Date
    /// Kurzer Name des gewählten Tags („Heute“, „Gestern“ …) für die schmale Form.
    let title: String
    @Environment(\.elyraAccentColor) private var accentColor
    let onPickDate: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let locale = Locale(identifier: "de_DE")

    private var calendar: Calendar { .current }

    /// Sieben Tage mit dem gewählten: die letzten bis heute oder ein Block davor.
    nonisolated static func days(showing selected: Date, now: Date = .now, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        let distance = calendar.dateComponents([.day], from: calendar.startOfDay(for: selected), to: today).day ?? 0
        let last = -(max(0, distance) / 7) * 7
        return (last - 6 ... last).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            PasukiDateNavigationControl(
                title: title,
                labels: .init(
                    previous: "Vorheriger Tag",
                    selection: "Datum auswählen",
                    next: "Nächster Tag"
                ),
                onPrevious: { move(by: -1) },
                onSelect: onPickDate,
                onNext: { move(by: 1) },
                canGoNext: !calendar.isDateInToday(selectedDate) && BookingLimit.allows(day: selectedDate)
            )
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 4) {
                ForEach(Self.days(showing: selectedDate), id: \.self) { day in
                    dayButton(day)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 30)
                    .onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        move(by: value.translation.width > 0 ? -7 : 7)
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tag auswählen")
            .accessibilityAction(named: "Vorherige Woche") { move(by: -7) }
            .accessibilityAction(named: "Nächste Woche") { move(by: 7) }
            .accessibilityIdentifier("dayStrip")
        }
    }

    private func dayButton(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
        let isToday = calendar.isDateInToday(day)
        let weekday = day.formatted(.dateTime.weekday(.abbreviated).locale(Self.locale))
            .replacingOccurrences(of: ".", with: "")

        return Button {
            select(day)
        } label: {
            // Schrift auf dem gewählten Tag folgt dem Kontrast der Akzentfarbe:
            // Weiß auf dunklen, fast Schwarz auf hellen Farben (z. B. Türkis im Dunkelmodus).
            VStack(spacing: 2) {
                Text(weekday)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? AnyShapeStyle(accentColor.vitaOnColor) : AnyShapeStyle(.secondary))
                Text(day.formatted(.dateTime.day()))
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isSelected ? accentColor.vitaOnColor : (isToday ? accentColor.vitaReadable : Color.primary))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 2)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: VitaMetrics.innerRadius, style: .continuous)
                        .fill(accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityName(for: day, isToday: isToday))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessibilityName(for day: Date, isToday: Bool) -> String {
        let name = day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Self.locale))
        return isToday ? "Heute, \(name)" : name
    }

    /// Wechselt den Tag und behält die Uhrzeit, wie die bisherige Tagesnavigation.
    private func select(_ day: Date) {
        let difference = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: selectedDate),
            to: calendar.startOfDay(for: day)
        ).day ?? 0
        move(by: difference)
    }

    /// Nach vorn höchstens bis heute: Wischen zur nächsten Woche landet auf heute.
    private func move(by days: Int) {
        guard days != 0, let next = calendar.date(byAdding: .day, value: days, to: selectedDate) else { return }
        let date = BookingLimit.clamped(day: next, calendar: calendar)
        guard !calendar.isDate(date, inSameDayAs: selectedDate) else { return }
        withAnimation(.snappy) {
            selectedDate = date
        }
    }
}

#Preview("Tagesstreifen") {
    @Previewable @State var date = Date()
    DayStrip(selectedDate: $date, title: "Heute", onPickDate: {})
        .padding()
}
