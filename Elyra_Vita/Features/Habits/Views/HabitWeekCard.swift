import SwiftUI

// MARK: - HabitWeekCard

/// Kopfkarte der Gewohnheiten: Stand von heute, längste Serie und die letzten
/// sieben Tage. Ein ganz geschaffter Tag ist ein voller Kreis mit Haken.
struct HabitWeekCard: View {
    let week: [HabitProgress.Day]
    let streakText: String?
    @ScaledMetric(relativeTo: .footnote) private var circleSize: CGFloat = 38

    var body: some View {
        VitaHeaderCard(tone: .habits) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(week.last?.title ?? "")
                        .font(.title2.bold())
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    if let subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(VitaPalette.quietText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("habits.progress")
                HStack(spacing: 0) {
                    ForEach(week) { day($0, isToday: $0 == week.last) }
                }
                .padding(.horizontal, -5)
                .padding(.top, 18)
                // Sieben Spalten: Größer passt es nicht, VoiceOver liest jeden Tag vor.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
            .animation(.smooth, value: week)
        }
    }

    private var subtitle: String? {
        if let streakText { return streakText }
        return (week.last?.total ?? 0) > 0 ? "Hake heute ab, um eine Serie zu starten." : nil
    }

    private func day(_ day: HabitProgress.Day, isToday: Bool) -> some View {
        let tone = VitaTone.done
        let side = min(circleSize, 42)
        return VStack(spacing: 7) {
            Text(isToday ? "Heute" : day.date.formatted(.dateTime.weekday(.abbreviated).locale(Self.locale)))
                .font(.caption.weight(isToday ? .bold : .medium))
                .foregroundStyle(isToday ? Color.primary : VitaPalette.quietText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            ZStack {
                if day.allDone {
                    Circle().fill(tone.solid)
                    Image(systemName: "checkmark")
                        .font(.footnote.bold())
                        .foregroundStyle(.white)
                } else {
                    Circle().fill(VitaPalette.card)
                    // Ohne Ring: An dem Tag war nichts dran.
                    if day.total > 0 {
                        Circle().inset(by: 2).stroke(tone.solid.opacity(0.22), lineWidth: 4)
                        Circle().inset(by: 2)
                            .trim(from: 0, to: day.fraction)
                            .stroke(tone.solid, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    Text(day.date.formatted(.dateTime.day(.defaultDigits).locale(Self.locale)).replacing(".", with: ""))
                        .font(.footnote.weight(isToday ? .bold : .medium))
                        .foregroundStyle(day.total > 0 ? Color.primary : VitaPalette.quietText)
                }
            }
            .frame(width: side, height: side)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isToday ? "Heute" : day.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Self.locale)))
        .accessibilityValue(day.total == 0 ? "nichts fällig" : "\(day.done) von \(day.total) geschafft")
    }

    private static let locale = Locale(identifier: "de_DE")
}
