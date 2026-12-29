import SwiftUI

// Zeilen, Kreise und Zeitgeber der Uhr. Karten und Knöpfe: `WatchCards.swift`.
// Die Uhr ist immer dunkel und nutzt die dunklen Werte von `VitaTone`.

enum WatchDesign {
    static let cardRadius: CGFloat = 20
    /// Dichter als üblich, damit mehr Einträge ohne Drehen zu sehen sind.
    static let sectionSpacing: CGFloat = 4
    /// Ruhiger Knopf: heller als `VitaPalette.card`, damit er nicht wie eine Infokarte aussieht.
    static let quietButton = Color(light: 0x2C3A3C, dark: 0x2C3A3C)
}

extension View {
    /// Dichte Liste: mehr Einträge ohne Drehen, flache Zeilen ohne Leerraum.
    func watchDenseList() -> some View {
        listSectionSpacing(WatchDesign.sectionSpacing)
            .environment(\.defaultMinListRowHeight, 32)
    }

    /// Zeile einer Liste als Karte.
    func watchCard() -> some View {
        listRowBackground(
            RoundedRectangle(cornerRadius: WatchDesign.cardRadius)
                .fill(VitaPalette.card)
        )
    }
}

/// Haken rechts in einer Zeile: erledigt ist überall grün.
struct WatchCheckmark: View {
    let isDone: Bool

    var body: some View {
        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .symbolRenderingMode(isDone ? .palette : .monochrome)
            .foregroundStyle(isDone ? .white : VitaPalette.quietText, VitaTone.done.solid)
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
                        .foregroundStyle(VitaPalette.quietText)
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
                    .padding(.vertical, 6)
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

/// Großer Knopf unten im Detail: „Abhaken“ im Ton des Bereichs oder ruhig
/// „Zurücknehmen“.
struct WatchDetailCheckButton: View {
    let title: String
    let isDone: Bool
    let tone: VitaTone
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: isDone ? "arrow.uturn.backward" : "checkmark", action: action)
            .buttonStyle(.watch(isDone ? .quiet : .main(tone)))
            .disabled(isDisabled)
    }
}

/// Detailseite: alle Angaben auf einer ruhigen Karte, darunter der eine Knopf.
struct WatchDetailPage<Info: View, Action: View>: View {
    @ViewBuilder let info: Info
    @ViewBuilder let action: Action

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                WatchHeaderCard {
                    VStack(alignment: .leading, spacing: 6) { info }
                }
                action
            }
        }
    }
}

/// Kopf einer Detailseite: Symbolfeld und der ganze Name.
struct WatchDetailTitle<Symbol: View>: View {
    let title: String
    @ViewBuilder var symbol: Symbol

    var body: some View {
        HStack(spacing: 10) {
            symbol
            Text(title)
                .font(.headline)
                .lineLimit(5)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension WatchDetailTitle where Symbol == EmptyView {
    /// Ohne Symbol, wenn es bei jedem Eintrag dasselbe wäre: Die Breite gehört dem Namen.
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// Kopfzeile eines Abschnitts, auf allen Seiten gleich.
struct WatchSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(VitaPalette.quietText)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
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
