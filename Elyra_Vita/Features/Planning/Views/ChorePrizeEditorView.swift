import SwiftUI

// MARK: - ChorePrizeLabel

/// „Preis: Pizza ausgeben“ auf der Karte „Dieser Monat“.
struct ChorePrizeLabel: View {
    @Environment(\.elyraAccentColor) private var accentColor
    let prize: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.small) {
            Image(systemName: "gift.fill")
                .font(.subheadline)
                .foregroundStyle(accentColor)
                .accessibilityHidden(true)
            Text("Preis: \(prize)")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - ChorePrizeEditorView

/// Preis für diesen oder den nächsten Monat festlegen, ändern oder entfernen.
/// Geht nur mit Internet; der Server prüft den Monat noch einmal.
struct ChorePrizeEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    let list: TodoList
    @State private var month: String
    @State private var text: String
    @State private var errorMessage: String?

    private let months: [String]
    private var prizes: ChorePrizes { ChorePrizes.shared }

    init(list: TodoList, now: Date = .now) {
        self.list = list
        let months = ChorePrizeRules.editableMonths(now: now)
        self.months = months
        let first = months.first ?? ChoreScoreboard.monthKey(for: now)
        _month = State(initialValue: first)
        _text = State(initialValue: ChorePrizes.shared.prize(list: list.id, month: first) ?? "")
    }

    private var stored: String? { prizes.prize(list: list.id, month: month) }
    private var normalized: String { ChorePrizeRules.normalized(text) }
    private var isTooLong: Bool { normalized.count > ChorePrizeRules.maxLength }
    private var hasChanges: Bool { normalized != (stored ?? "") }

    var body: some View {
        NavigationStack {
            Form {
                if months.count > 1 {
                    Section {
                        Picker("Monat", selection: $month) {
                            ForEach(Array(months.enumerated()), id: \.element) { index, key in
                                Text(index == 0 ? "Dieser Monat" : ChoreScoreFormat.title(key)).tag(key)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
                Section {
                    TextField("Zum Beispiel: Pizza ausgeben", text: $text, axis: .vertical)
                        .lineLimit(1 ... 3)
                        .focused($focused)
                        .submitLabel(.done)
                } header: {
                    Text("Preis für \(ChoreScoreFormat.title(month))")
                } footer: {
                    VStack(alignment: .leading, spacing: VitaSpacing.xSmall) {
                        if isTooLong {
                            Text("Höchstens \(ChorePrizeRules.maxLength) Zeichen, gerade sind es \(normalized.count).")
                                .foregroundStyle(.red)
                        }
                        Text("Freiwillig. Wer im Monat die meisten Punkte hat, bekommt ihn. Alle im Haushalt sehen den Preis und können ihn ändern, bis der Monat vorbei ist.")
                    }
                }
                if stored != nil {
                    Section {
                        Button("Preis entfernen", role: .destructive) {
                            Task { await save("") }
                        }
                        .disabled(prizes.isSaving)
                    }
                }
            }
            .navigationTitle("Preis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if prizes.isSaving {
                        ProgressView()
                    } else {
                        Button("Sichern") { Task { await save(text) } }
                            .disabled(!hasChanges || isTooLong)
                    }
                }
            }
            .onChange(of: month) { _, key in
                text = prizes.prize(list: list.id, month: key) ?? ""
            }
            .onAppear { focused = stored == nil }
            .alert("Preis nicht gesichert", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save(_ value: String) async {
        if let message = await prizes.save(value, list: list.id, month: month) {
            errorMessage = message
        } else {
            dismiss()
        }
    }
}
