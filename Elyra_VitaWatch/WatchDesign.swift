import SwiftUI
import UIKit

// Bausteine im Stil des iPhones (Optik 2.0). Die Uhr ist immer dunkel.

enum WatchDesign {
    static let cardRadius: CGFloat = 20
    /// Ruhige Kartenfläche ohne Rand und Schatten.
    static let card = Color(white: 0.13)
}

extension Color {
    /// Fläche für weiße Symbole: nur so weit abgedunkelt, dass Weiß darauf 3:1 erreicht.
    var watchSymbolFill: Color {
        Color(uiColor: VitaContrast.symbolFill(UIColor(self)))
    }
}

extension View {
    /// Zeile einer Liste als Karte.
    func watchCard() -> some View {
        listRowBackground(
            RoundedRectangle(cornerRadius: WatchDesign.cardRadius, style: .continuous)
                .fill(WatchDesign.card)
        )
    }
}

/// Farbige Kachel mit weißem Symbol, wie `VitaIconTile` auf dem iPhone.
struct WatchIconTile: View {
    let systemImage: String
    let color: Color
    @ScaledMetric private var size: CGFloat

    init(systemImage: String, color: Color, size: CGFloat = 28) {
        self.systemImage = systemImage
        self.color = color
        _size = ScaledMetric(wrappedValue: size, relativeTo: .headline)
    }

    var body: some View {
        let side = min(size, 36)
        Image(systemName: systemImage)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .padding(side * 0.22)
            .frame(width: side, height: side)
            .foregroundStyle(.white)
            .background(color.watchSymbolFill.gradient, in: RoundedRectangle(cornerRadius: side * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Fortschrittsring „x von y“.
struct WatchProgressRing: View {
    let done: Int
    let total: Int
    var color: Color = VitaPalette.habits
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: total > 0 ? min(Double(done) / Double(total), 1) : 0)
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth, value: done)
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}

/// Haken rechts in einer Zeile: erledigt in der Akzentfarbe.
struct WatchCheckmark: View {
    let isDone: Bool

    var body: some View {
        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
            .font(.body)
            .foregroundStyle(isDone ? Color.accentColor : Color.secondary)
            .contentTransition(.symbolEffect(.replace))
    }
}

/// Der Kreis rechts in einer Zeile als eigener Knopf: Nur er hakt ab, der Rest
/// der Zeile öffnet das Detail. Sichtbar klein wie bisher, die Trefferfläche
/// ist unsichtbar auf etwa 44 × 44 Punkte vergrößert.
struct WatchCheckButton: View {
    let isDone: Bool
    /// Titel der Zeile, damit VoiceOver den Kreis einzeln verständlich vorliest.
    let title: String
    /// Noch nicht abhakbar („ab So“): gedimmt, Tippen erklärt warum.
    var isDimmed = false
    /// Wartet aufs iPhone: Statt des Kreises pulsiert das iPhone, Tippen tut nichts.
    var isWaiting = false
    /// Was der Kreis tut, wenn es nicht aus `isDone` folgt (Haushalt: immer „Abhaken“).
    var verb: String?
    let action: () -> Void

    /// „Abhaken“ oder „Zurücknehmen“, für VoiceOver.
    var verbText: String { verb ?? (isDone ? "Zurücknehmen" : "Abhaken") }

    static let hitSize: CGFloat = 44
    /// So weit ragt die Fläche in den Kartenrand: Der Kreis bleibt, wo er war,
    /// und der Titel verliert auf kleinen Uhren weniger Platz.
    static let overhang: CGFloat = 12

    var body: some View {
        Button {
            if !isWaiting { action() }
        } label: {
            Group {
                if isWaiting {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .symbolEffect(.pulse)
                } else {
                    WatchCheckmark(isDone: isDone)
                        .symbolEffect(.bounce, value: isDone)
                        .opacity(isDimmed ? 0.5 : 1)
                }
            }
            // Rechts bündig wie bisher; die Fläche reicht nach links, in die Höhe
            // und ein Stück in den Kartenrand.
            .padding(.trailing, Self.overhang)
            .frame(width: Self.hitSize, alignment: .trailing)
            .frame(minHeight: Self.hitSize)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        // Schlichter Stil: Sonst macht die Liste die ganze Zeile zum Knopf.
        .buttonStyle(.plain)
        .padding(.trailing, -Self.overhang)
        .accessibilityLabel(isWaiting ? "Wartet aufs iPhone, \(title)" : "\(verbText), \(title)")
    }
}

/// Eine Zeile mit eigenem Kreis: Antippen der Zeile öffnet das Detail, der Kreis
/// hakt ab. Für VoiceOver ist die Zeile ein Element mit der Aktion „Abhaken“
/// bzw. „Zurücknehmen“, damit niemand erst ins Detail muss.
struct WatchCheckRow<Label: View>: View {
    let check: WatchCheckButton
    /// Wert für VoiceOver („offen“, „erledigt“ …).
    let accessibilityValue: String
    let open: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                label
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(check.title)
            .accessibilityValue(accessibilityValue)
            .accessibilityHint("Öffnet die Details")
            // Solange es aufs iPhone wartet, gibt es nichts abzuhaken.
            .accessibilityActions {
                if !check.isWaiting {
                    Button(check.verbText, action: check.action)
                }
            }
            check
        }
    }
}

/// Großer Knopf unten im Detail: „Abhaken“ oder „Zurücknehmen“.
struct WatchDetailCheckButton: View {
    let title: String
    let isDone: Bool
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: isDone ? "arrow.uturn.backward" : "checkmark")
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
        }
        // Zurücknehmen im normalen grauen Knopf; ein getöntes Grau sähe aus wie gesperrt.
        .tint(isDone ? nil : Color.accentColor)
        .disabled(isDisabled)
    }
}

// MARK: - Abgehakt kurz stehen lassen

/// Ansagen für VoiceOver, solange eine abgehakte Zeile noch steht.
enum WatchCheckAnnouncement {
    /// Gleich nach dem Haken: Die Zeile steht noch, ein Tipp nimmt zurück.
    static func checked(_ title: String) {
        AccessibilityNotification.Announcement("„\(title)“ abgehakt. Zurücknehmen möglich.").post()
    }
}

/// Lässt gehaltene Zeilen (`WatchCheckHold`) nach Ablauf der Zeit weiterrücken.
/// Ansicht verlassen (auch ins Detail) oder Uhr abgelegt: Alles steht sofort
/// an seinem Platz; abgehakt bleibt abgehakt.
private struct WatchCheckHoldTimer<Place>: ViewModifier {
    @Binding var hold: WatchCheckHold<Place>
    /// Zeilen, die noch aufs iPhone warten: Sie bleiben stehen, bis es antwortet.
    let keeping: () -> Set<UUID>
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .task(id: hold.until) {
                guard let until = hold.until else { return }
                // Etwas Luft, damit die Zeit sicher um ist.
                let wait = until.timeIntervalSinceNow + 0.05
                if wait > 0 {
                    do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                }
                // Weniger Bewegung: Die Zeilen springen, statt zu gleiten.
                withAnimation(reduceMotion ? nil : .snappy) {
                    _ = hold.expire(now: .now, keeping: keeping())
                }
            }
            .onDisappear { hold.releaseAll() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { hold.releaseAll() }
            }
    }
}

extension View {
    /// Zeitgeber für kurz stehen bleibende abgehakte Zeilen. An die Liste
    /// hängen, nicht an Zeilen (die verschwinden schon beim Blättern).
    func watchCheckHold<Place>(
        _ hold: Binding<WatchCheckHold<Place>>, keeping: @escaping () -> Set<UUID> = { [] }
    ) -> some View {
        modifier(WatchCheckHoldTimer(hold: hold, keeping: keeping))
    }
}
