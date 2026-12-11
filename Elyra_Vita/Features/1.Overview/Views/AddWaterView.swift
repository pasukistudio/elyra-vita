import OSLog
import PasukiUI
import SwiftData
import SwiftUI

// MARK: - AddWaterView

/// Erfasst schnelle oder frei eingegebene Wasserportionen und zeigt das
/// Trinkprotokoll des ausgewählten Tages an.
struct AddWaterView: View {
    // MARK: - Umgebung und Eingaben

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var customAmountText = ""
    @State private var editingEntry: WaterEntry?
    @State var entryToDelete: WaterEntry?
    @State private var deleteErrorMessage: String?
    @FocusState private var customAmountFocused: Bool

    private let logger = Logger(
        subsystem: "de.pasukistudio.elyra-vita",
        category: "WaterLog"
    )

    /// Das Datum, für das der Eintrag und das Logbuch gelten.
    let selectedDate: Date

    @Query(sort: \WaterEntry.date, order: .reverse)
    private var waterEntries: [WaterEntry]

    /// Akzentfarbe aus den App-Einstellungen.
    let accentColor: Color
    let entryToEdit: WaterEntry?

    /// Übergibt eine Menge an die spätere HealthKit-/SwiftData-Anbindung.
    let onAddWater: (Int) -> Void

    /// Häufige Portionsgrößen, die ohne Tastatureingabe hinzugefügt werden.
    private let quickAmounts = [250, 330, 500, 750]

    // MARK: - Initialisierung

    init(
        selectedDate: Date = .now,
        accentColor: Color = .blue,
        entryToEdit: WaterEntry? = nil,
        onAddWater: @escaping (Int) -> Void = { _ in }
    ) {
        self.selectedDate = selectedDate
        self.accentColor = accentColor
        self.entryToEdit = entryToEdit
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
                VStack(alignment: .leading, spacing: 16) {
                    if editingEntry == nil {
                        quickAddCard
                    }
                    customAmountCard
                    dailyLogCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 20)
            }
            .scrollIndicators(.hidden)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(BookingDayTitle.title("Wasser", for: selectedDate))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { finish() }
                }
            }
            .confirmationDialog(
                "Wassereintrag löschen?",
                isPresented: Binding(
                    get: { entryToDelete != nil },
                    set: { isPresented in
                        if !isPresented {
                            entryToDelete = nil
                        }
                    }
                ),
                titleVisibility: .visible
            ) {
                Button("Eintrag löschen", role: .destructive) {
                    deleteSelectedEntry()
                }
                Button("Abbrechen", role: .cancel) {
                    entryToDelete = nil
                }
            } message: {
                if let entryToDelete {
                    Text(formattedAmount(entryToDelete.amount))
                        + Text(" ml um ")
                        + Text(entryToDelete.date, format: .dateTime.hour().minute())
                        + Text(" wirklich löschen?")
                }
            }
            .alert(
                "Eintrag konnte nicht gelöscht werden",
                isPresented: Binding(
                    get: { deleteErrorMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            deleteErrorMessage = nil
                        }
                    }
                )
            ) {
                Button("OK") {
                    deleteErrorMessage = nil
                }
            } message: {
                Text(deleteErrorMessage ?? "Unbekannter Fehler")
            }
        }
    }

    // MARK: - Schnell hinzufügen

    private var quickAddCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Schnell hinzufügen", systemImage: "bolt.fill")

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ],
                spacing: 12
            ) {
                ForEach(quickAmounts, id: \.self) { amount in
                    Button { addWater(amount) } label: {
                        VStack(spacing: 7) {
                            Image(systemName: "drop.fill")
                                .font(.title3)
                            Text("+ " + formattedAmount(amount) + " ml")
                                .font(.body.weight(.semibold))
                        }
                        .foregroundStyle(accentColor)
                        .frame(maxWidth: .infinity, minHeight: 68)
                        .background(
                            accentColor.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(formattedAmount(amount)) Milliliter hinzufügen")
                }
            }
        }
        .appCard()
    }

    // MARK: - Eigene Menge

    private var customAmountCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle(
                editingEntry == nil ? "Eigene Menge" : "Menge bearbeiten",
                systemImage: "slider.horizontal.3"
            )

            HStack(spacing: 12) {
                TextField("z. B. 330", text: $customAmountText)
                    .keyboardType(.decimalPad)
                    .focused($customAmountFocused)
                    .submitLabel(.done)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .frame(height: 48)
                    .background(
                        Color(.tertiarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )

                Text("ml")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)

                Button {
                    if editingEntry == nil {
                        addCustomAmount()
                    } else {
                        updateWaterEntry()
                    }
                } label: {
                    Image(systemName: editingEntry == nil ? "plus" : "checkmark")
                        .font(.headline.weight(.bold))
                        .frame(width: 48, height: 48)
                        .foregroundStyle(accentColor)
                        .background(
                            accentColor.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(customAmount == nil)
                .accessibilityLabel(
                    editingEntry == nil ? "Eigene Menge hinzufügen" : "Wassermenge speichern"
                )
            }

            if let amountHint {
                Text(amountHint)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .appCard()
    }

    // MARK: - Aktionen und Werte

    func sectionTitle(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
    }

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
            updateWaterEntry()
            // Bei einem Fehler bleibt der Eintrag in Bearbeitung und das Blatt offen.
            if editingEntry == nil { dismiss() }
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

    /// Aktualisiert einen bestehenden Wasserwert inklusive Zeitstempel.
    private func updateWaterEntry() {
        guard let amount = customAmount, let editingEntry else { return }

        editingEntry.update(amount: amount)

        do {
            try modelContext.save()
            WaterHealthWriter.shared.scheduleWrite(editingEntry)
            self.editingEntry = nil
            customAmountText = ""
            customAmountFocused = false
        } catch {
            modelContext.rollback()
            logger.error("Wassereintrag konnte nicht aktualisiert werden: \(error.localizedDescription)")
            deleteErrorMessage = "Der Wassereintrag konnte nicht aktualisiert werden."
        }
    }

    // MARK: - Löschen

    /// Löscht den bestätigten Eintrag aus SwiftData.
    private func deleteSelectedEntry() {
        guard let entryToDelete else { return }

        let removedID = entryToDelete.id
        modelContext.delete(entryToDelete)
        self.entryToDelete = nil

        do {
            try modelContext.save()
            WaterHealthWriter.shared.scheduleRemove(id: removedID)
        } catch {
            modelContext.rollback()
            logger.error(
                "Wassereintrag konnte nicht gelöscht werden: \(error.localizedDescription)"
            )
            deleteErrorMessage = "Der Wassereintrag konnte nicht gelöscht werden."
        }
    }

    func formattedAmount(_ amount: Int) -> String {
        amount.formatted(.number.locale(Locale(identifier: "de_DE")))
    }
}

#Preview("AddWaterView") {
    AddWaterView(accentColor: .teal)
        .modelContainer(for: [WaterEntry.self], inMemory: true)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
}
