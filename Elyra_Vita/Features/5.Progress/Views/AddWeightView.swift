import OSLog
import PasukiUI
import SwiftData
import SwiftUI

// MARK: - AddWeightView

/// Erfasst eine Gewichtsmessung und zeigt die Messungen des ausgewählten Tages.
struct AddWeightView: View {
    // MARK: - Abhängigkeiten und Zustand

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \WeightEntry.date, order: .reverse)
    private var entries: [WeightEntry]

    @State var weightText = ""
    @State var editingEntry: WeightEntry?
    @State var entryToDelete: WeightEntry?
    @State private var pendingReplacementWeight: Double?
    @State private var errorMessage: String?
    @FocusState var weightFocused: Bool

    private let logger = Logger(
        subsystem: "de.pasukistudio.elyra-vita",
        category: "Weight"
    )

    let selectedDate: Date
    let accentColor: Color
    let entryToEdit: WeightEntry?

    // MARK: - Initialisierung

    init(selectedDate: Date, accentColor: Color, entryToEdit: WeightEntry? = nil) {
        self.selectedDate = selectedDate
        self.accentColor = accentColor
        self.entryToEdit = entryToEdit
        _editingEntry = State(initialValue: entryToEdit)
        _weightText = State(
            initialValue: entryToEdit?.weightKilograms.formatted(
                .number.locale(Locale(identifier: "de_DE"))
            ) ?? ""
        )
    }

    // MARK: - Ansicht

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VitaSpacing.cards) {
                    inputCard
                    dailyLogCard
                }
                .padding(VitaSpacing.page)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(VitaPalette.background)
            .task {
                if editingEntry == nil, weightText.isEmpty, let last = entries.first {
                    weightText = last.weightKilograms.formatted(
                        .number.precision(.fractionLength(0 ... 1)).locale(Locale(identifier: "de_DE"))
                    )
                }
                weightFocused = true
            }
            .navigationTitle(BookingDayTitle.title("Gewicht", for: selectedDate))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { finish() }
                }
            }
            .confirmationDialog(
                "Gewichtseintrag löschen?",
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
                Text("Diese Messung wird aus deinem Logbuch und aus der Synchronisierung entfernt.")
            }
            .confirmationDialog(
                "Gewicht ersetzen?",
                isPresented: Binding(
                    get: { pendingReplacementWeight != nil },
                    set: { isPresented in
                        if !isPresented {
                            pendingReplacementWeight = nil
                        }
                    }
                ),
                titleVisibility: .visible
            ) {
                Button("Gewicht ersetzen") {
                    replaceExistingWeight()
                }
                Button("Abbrechen", role: .cancel) {
                    pendingReplacementWeight = nil
                }
            } message: {
                Text("Für diesen Tag gibt es bereits eine Messung. Soll sie durch den neuen Wert ersetzt werden?")
            }
            .alert(
                "Gewicht konnte nicht gespeichert werden",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            errorMessage = nil
                        }
                    }
                )
            ) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Unbekannter Fehler")
            }
        }
    }

    // MARK: - Eingabe

    /// Große Eingabe wie im Prototyp: Wert in der Gewichtsfarbe, Minus und Plus
    /// in 0,1-kg-Schritten, darunter die letzte Messung und der Speichern-Knopf.
    private var inputCard: some View {
        VStack(spacing: VitaSpacing.large) {
            VitaSectionHeader(
                title: inputTitle,
                detail: lastMeasurementText,
                systemImage: "scalemass.fill",
                color: VitaPalette.weight
            )

            HStack(spacing: VitaSpacing.medium) {
                stepButton(-0.1, systemImage: "minus", label: "100 Gramm weniger")
                HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.xSmall) {
                    TextField("72,5", text: $weightText)
                        .keyboardType(.decimalPad)
                        .focused($weightFocused)
                        .font(.vitaHero)
                        .foregroundStyle(VitaPalette.weight.vitaReadable)
                        .multilineTextAlignment(.trailing)
                        .fixedSize()
                        .accessibilityLabel("Gewicht in Kilogramm")
                    Text("kg")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(VitaPalette.weight.vitaReadable)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { weightFocused = true }
                stepButton(0.1, systemImage: "plus", label: "100 Gramm mehr")
            }

            if let weightHint {
                Text(weightHint)
                    .font(.footnote)
                    .foregroundStyle(Color.red.vitaReadable)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                saveWeight()
            } label: {
                Text(saveTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.vitaProminent)
            .disabled(parsedWeight == nil)

            if editingEntry != nil {
                Button("Bearbeitung abbrechen") {
                    editingEntry = nil
                    weightText = ""
                    weightFocused = false
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .vitaCard()
    }

    /// Runder Knopf für ±0,1 kg; ausgehend vom Feld oder der letzten Messung.
    private func stepButton(_ delta: Double, systemImage: String, label: String) -> some View {
        Button {
            let base = parsedWeight ?? entries.first?.weightKilograms ?? 70
            let next = ((base + delta) * 10).rounded() / 10
            weightText = VitaFormat.decimal(min(max(next, 20), 400), upTo: 1)
        } label: {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .frame(width: 52, height: 52)
                .background(Color.secondary.opacity(0.12), in: Circle())
                .foregroundStyle(accentColor)
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .sensoryFeedback(.selection, trigger: weightText)
        .accessibilityLabel(label)
    }

    /// „Zuletzt 80,6 kg · 9. Dez.“
    private var lastMeasurementText: String? {
        guard let last = entries.first(where: { $0.id != editingEntry?.id }) else { return nil }
        let day = last.date.formatted(.dateTime.day().month(.abbreviated).locale(VitaFormat.locale))
        return "Zuletzt \(VitaFormat.kilograms(last.weightKilograms)) · \(day)"
    }

    private var saveTitle: String {
        if editingEntry != nil { return "Änderung speichern" }
        return entriesForSelectedDay.isEmpty ? "Gewicht speichern" : "Tageswert ersetzen"
    }

    // MARK: - Aktionen und Werte

    private var parsedWeight: Double? {
        InputLimits.weight(from: weightText)
    }

    private var weightHint: String? {
        let trimmed = weightText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, parsedWeight == nil else { return nil }
        return "Bitte ein Gewicht zwischen 20 und 400 kg eingeben."
    }

    var entriesForSelectedDay: [WeightEntry] {
        entries.filter {
            Calendar.current.isDate($0.date, inSameDayAs: selectedDate)
        }
    }

    private var inputTitle: String {
        // MARK: - Tagesregel sichtbar machen

        // Nach der ersten Messung wird keine zweite Messung angelegt,
        // sondern der bestehende Tageswert ersetzt.
        if editingEntry != nil {
            return "Messung bearbeiten"
        }
        if entriesForSelectedDay.isEmpty {
            return "Neue Messung"
        }
        return "Messung ersetzen"
    }

    /// "Fertig" speichert eine geänderte, gültige Eingabe, statt sie zu verwerfen.
    private func finish() {
        let trimmed = weightText.trimmingCharacters(in: .whitespaces)
        // Leer oder unverändert (zum Beispiel der vorbelegte letzte Wert): nichts zu speichern.
        if trimmed.isEmpty || trimmed == untouchedText { dismiss(); return }
        guard parsedWeight != nil else { weightFocused = true; return }
        if saveWeight() { dismiss() }
    }

    /// Text, mit dem das Feld beim Öffnen gefüllt wurde.
    private var untouchedText: String? {
        if let entry = editingEntry ?? entryToEdit {
            return entry.weightKilograms.formatted(.number.locale(Locale(identifier: "de_DE")))
        }
        return entries.first?.weightKilograms.formatted(
            .number.precision(.fractionLength(0 ... 1)).locale(Locale(identifier: "de_DE"))
        )
    }

    /// Speichert den eingegebenen Wert. Gibt true zurück, wenn gespeichert wurde; bei
    /// Rückfrage (Tageswert ersetzen) oder Fehler false.
    @discardableResult
    private func saveWeight() -> Bool {
        guard let parsedWeight else { return false }

        if let editingEntry {
            editingEntry.update(weightKilograms: parsedWeight)
            do {
                try modelContext.save()
                WeightHealthWriter.shared.scheduleWrite(editingEntry)
                self.editingEntry = nil
                weightText = ""
                weightFocused = false
                return true
            } catch {
                modelContext.rollback()
                logger.error("Gewicht konnte nicht aktualisiert werden: \(error.localizedDescription)")
                errorMessage = "Die Gewichtsmessung konnte nicht aktualisiert werden."
                return false
            }
        }

        // MARK: - Eine Messung pro Kalendertag

        // Bestehende Daten bleiben erhalten, aber neue Eingaben für denselben
        // Tag aktualisieren den Tageswert statt einen zweiten Datensatz zu
        // erzeugen. Der ursprüngliche Messzeitpunkt bleibt dabei erhalten.
        if !entriesForSelectedDay.isEmpty {
            pendingReplacementWeight = parsedWeight
            return false
        }

        let now = Date()
        let calendar = Calendar.current
        let entryDate = calendar.date(
            bySettingHour: calendar.component(.hour, from: now),
            minute: calendar.component(.minute, from: now),
            second: calendar.component(.second, from: now),
            of: selectedDate
        ) ?? selectedDate

        let newEntry = WeightEntry(date: entryDate, weightKilograms: parsedWeight)
        modelContext.insert(newEntry)

        do {
            try modelContext.save()
            WeightHealthWriter.shared.scheduleWrite(newEntry)
            weightText = ""
            weightFocused = false
            return true
        } catch {
            modelContext.rollback()
            logger.error("Gewicht konnte nicht gespeichert werden: \(error.localizedDescription)")
            errorMessage = "Die Gewichtsmessung konnte nicht gespeichert werden."
            return false
        }
    }

    private func replaceExistingWeight() {
        // MARK: - Ersetzung bestätigen

        guard let pendingReplacementWeight,
              let existingEntry = entriesForSelectedDay.first
        else { return }

        existingEntry.update(weightKilograms: pendingReplacementWeight)

        do {
            try modelContext.save()
            WeightHealthWriter.shared.scheduleWrite(existingEntry)
            self.pendingReplacementWeight = nil
            weightText = ""
            weightFocused = false
        } catch {
            modelContext.rollback()
            logger.error("Gewicht konnte nicht ersetzt werden: \(error.localizedDescription)")
            self.pendingReplacementWeight = nil
            errorMessage = "Die Gewichtsmessung konnte nicht gespeichert werden."
        }
    }

    // MARK: - Löschen

    private func deleteSelectedEntry() {
        guard let entryToDelete else { return }

        let removedID = entryToDelete.id
        modelContext.delete(entryToDelete)
        self.entryToDelete = nil

        do {
            try modelContext.save()
            WeightHealthWriter.shared.scheduleRemove(id: removedID)
        } catch {
            modelContext.rollback()
            logger.error("Gewicht konnte nicht gelöscht werden: \(error.localizedDescription)")
            errorMessage = "Der Gewichtseintrag konnte nicht gelöscht werden."
        }
    }
}

#Preview("AddWeightView") {
    AddWeightView(selectedDate: .now, accentColor: .teal)
        .modelContainer(for: [WeightEntry.self], inMemory: true)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
}
