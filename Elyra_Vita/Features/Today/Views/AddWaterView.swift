import SwiftData
import SwiftUI

// MARK: - AddWaterView

/// Erfasst schnelle oder frei eingegebene Wasserportionen und zeigt das
/// Trinkprotokoll des ausgewählten Tages an.
struct AddWaterView: View {
    // MARK: - Umgebung und Eingaben

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var customAmountText = ""
    @State private var editingEntry: WaterEntry?
    @State var entryToDelete: WaterEntry?
    @State private var deleteErrorMessage: String?
    @FocusState private var customAmountFocused: Bool

    /// Das Datum, für das der Eintrag und das Logbuch gelten.
    let selectedDate: Date

    @Query(sort: \WaterEntry.date, order: .reverse)
    private var waterEntries: [WaterEntry]

    /// Übergibt eine neue Menge an den Aufrufer, der sie speichert.
    let onAddWater: (Int) -> Void

    /// Die eigenen Favoriten wie auf Heute und auf der Uhr.
    private let quickAmounts = WaterFavorites.load()

    // MARK: - Initialisierung

    init(
        selectedDate: Date = .now,
        entryToEdit: WaterEntry? = nil,
        onAddWater: @escaping (Int) -> Void = { _ in }
    ) {
        self.selectedDate = selectedDate
        self.onAddWater = onAddWater
        _editingEntry = State(initialValue: entryToEdit)
        _customAmountText = State(
            initialValue: entryToEdit.map { String($0.amount) } ?? ""
        )
    }

    // MARK: - Ansicht

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VitaSpacing.small) {
                    if editingEntry == nil, !quickAmounts.isEmpty {
                        quickAddCard
                    }
                    customAmountCard
                    dailyLogCard
                }
                .padding(VitaSpacing.page)
            }
            .scrollIndicators(.hidden)
            .background(VitaPalette.background)
            .navigationTitle(BookingDayTitle.title("Wasser", for: selectedDate))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { finish() }
                }
            }
            .vitaDeleteConfirmation("Wassereintrag löschen?", item: $entryToDelete, confirmTitle: "Eintrag löschen") { entry in
                Text("\(VitaFormat.number(entry.amount)) ml um \(Text(entry.date, format: .dateTime.hour().minute())) wirklich löschen?")
            } delete: { _ in
                deleteSelectedEntry()
            }
            .vitaMessageAlert("Eintrag konnte nicht gelöscht werden", message: $deleteErrorMessage, fallback: "Unbekannter Fehler")
        }
    }

    // MARK: - Schnell hinzufügen

    private var quickAddCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VitaSectionHeader(title: "Schnell eintragen")

            VitaWaterButtons(amounts: quickAmounts, onAdd: addWater)
        }
        .vitaCard()
    }

    // MARK: - Eigene Menge

    private var customAmountCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VitaSectionHeader(
                title: editingEntry == nil ? "Andere Menge" : "Menge bearbeiten"
            )

            let isLarge = dynamicTypeSize.isAccessibilitySize
            let layout = isLarge ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                HStack(spacing: 12) {
                    TextField("z. B. 330", text: $customAmountText)
                        .keyboardType(.decimalPad)
                        .focused($customAmountFocused)
                        .submitLabel(.done)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .background(
                            VitaPalette.background,
                            in: RoundedRectangle(cornerRadius: VitaMetrics.innerRadius, style: .continuous)
                        )

                    Text("ml")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Button {
                    if editingEntry == nil {
                        addCustomAmount()
                    } else {
                        updateWaterEntry()
                    }
                } label: {
                    Text(editingEntry == nil ? "Eintragen" : "Sichern")
                }
                .buttonStyle(.vitaTone(.water, isWide: isLarge))
                .opacity(customAmount == nil ? 0.5 : 1)
                .disabled(customAmount == nil)
                .accessibilityLabel(
                    editingEntry == nil ? "Eigene Menge hinzufügen" : "Wassermenge speichern"
                )
            }

            if let amountHint {
                Text(amountHint)
                    .font(.footnote)
                    .foregroundStyle(Color.red.vitaReadable)
            }
        }
        .vitaCard()
    }

    // MARK: - Aktionen und Werte

    private var customAmount: Int? {
        InputLimits.waterAmount(from: customAmountText)
    }

    private var amountHint: String? {
        let trimmed = customAmountText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, customAmount == nil else { return nil }
        return "Bitte zwischen 1 und 5000 ml eingeben (1,5 steht für 1,5 Liter)."
    }

    var entriesForSelectedDay: [WaterEntry] {
        waterEntries.filter {
            Calendar.current.isDate($0.date, inSameDayAs: selectedDate)
        }
    }

    /// "Fertig" speichert eine noch nicht gebuchte, gültige Eingabe, statt sie zu verwerfen.
    private func finish() {
        let trimmed = customAmountText.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { dismiss(); return }
        guard customAmount != nil else {
            // Ungültig: das Blatt bleibt offen, der Hinweis unter dem Feld erklärt warum.
            customAmountFocused = true
            return
        }
        if editingEntry == nil {
            addCustomAmount()
        } else {
            // Schließt nach dem Speichern; bei einem Fehler bleibt das Blatt offen.
            updateWaterEntry()
        }
    }

    private func addCustomAmount() {
        guard let amount = customAmount else { return }
        addWater(amount)
    }

    private func addWater(_ amount: Int) {
        guard amount > 0 else { return }
        onAddWater(amount)
        customAmountText = ""
        customAmountFocused = false
        dismiss()
    }

    // MARK: - Bearbeiten

    /// Aktualisiert einen bestehenden Wasserwert inklusive Zeitstempel und schließt
    /// danach das Blatt. Ein Bearbeiten-Blatt hat keinen Empfänger für neue Mengen;
    /// bliebe es offen, gingen danach gewählte Schnellmengen verloren.
    private func updateWaterEntry() {
        guard let amount = customAmount, let editingEntry else { return }

        editingEntry.update(amount: amount)

        guard PersistenceErrorReporter.save(modelContext, operation: "Wassereintrag aktualisieren", onError: { _ in
            deleteErrorMessage = "Der Wassereintrag konnte nicht aktualisiert werden."
        }) else { return }
        WaterHealthWriter.shared.scheduleWrite(editingEntry)
        customAmountFocused = false
        dismiss()
    }

    // MARK: - Löschen

    /// Löscht den bestätigten Eintrag aus SwiftData.
    private func deleteSelectedEntry() {
        guard let entryToDelete else { return }

        let removedID = entryToDelete.id
        modelContext.delete(entryToDelete)
        self.entryToDelete = nil

        guard PersistenceErrorReporter.save(modelContext, operation: "Wassereintrag löschen", onError: { _ in
            deleteErrorMessage = "Der Wassereintrag konnte nicht gelöscht werden."
        }) else { return }
        WaterHealthWriter.shared.scheduleRemove(id: removedID)
    }
}

#Preview("AddWaterView") {
    AddWaterView()
        .modelContainer(for: [WaterEntry.self], inMemory: true)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
}
