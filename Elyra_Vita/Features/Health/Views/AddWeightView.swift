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

    let selectedDate: Date
    @Environment(\.elyraAccentColor) var accentColor
    let entryToEdit: WeightEntry?

    // MARK: - Initialisierung

    init(selectedDate: Date, entryToEdit: WeightEntry? = nil) {
        self.selectedDate = selectedDate
        self.entryToEdit = entryToEdit
        _editingEntry = State(initialValue: entryToEdit)
        _weightText = State(
            initialValue: entryToEdit?.weightKilograms.formatted(
                .number.locale(VitaFormat.locale)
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
                    weightText = VitaFormat.decimal(last.weightKilograms, upTo: 1)
                }
                // Mit vorbelegtem Wert reichen meist die Knöpfe ±0,1 kg. Die Tastatur
                // käme sonst beim Öffnen hoch, das Blatt springt, und ein schneller
                // Tipp auf „+“ landet auf einer Zifferntaste.
                if weightText.isEmpty { weightFocused = true }
            }
            .navigationTitle(BookingDayTitle.title("Gewicht", for: selectedDate))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { finish() }
                }
            }
            .vitaDeleteConfirmation("Gewichtseintrag löschen?", item: $entryToDelete, confirmTitle: "Eintrag löschen") { _ in
                Text("Diese Messung wird aus deinem Logbuch und aus der Synchronisierung entfernt.")
            } delete: { _ in
                deleteSelectedEntry()
            }
            .confirmationDialog(
                "Gewicht ersetzen?",
                isPresented: $pendingReplacementWeight.isPresent,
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
            .vitaMessageAlert("Gewicht konnte nicht gespeichert werden", message: $errorMessage, fallback: "Unbekannter Fehler")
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
                    TextField(placeholder, text: $weightText)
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

    /// „Zuletzt 80,6 kg · gestern“ bzw. „· 9. Dez.“
    private var lastMeasurementText: String? {
        guard let last = entries.first(where: { $0.id != editingEntry?.id }) else { return nil }
        return "Zuletzt \(VitaFormat.kilograms(last.weightKilograms)) · \(VitaFormat.relativeDay(last.date))"
    }

    /// Platzhalter im leeren Feld: die letzte Messung, sonst ein Beispiel.
    private var placeholder: String {
        entries.first.map { VitaFormat.decimal($0.weightKilograms, upTo: 1) } ?? "72,5"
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
        if trimmed.isEmpty { dismiss(); return }
        guard let parsedWeight else { weightFocused = true; return }
        // Der Tag hat diesen Wert schon: nichts zu speichern. Ein vorbelegter Wert von
        // einem anderen Tag wird dagegen gespeichert, auch wenn er unverändert blieb.
        if let existing = editingEntry ?? entriesForSelectedDay.first,
           abs(existing.weightKilograms - parsedWeight) < 0.0001 {
            dismiss()
            return
        }
        saveWeight()
    }

    /// Speichert den eingegebenen Wert und schließt das Blatt wie beim Wasser;
    /// unten erscheint „… · Rückgängig“. Bei Rückfrage (Tageswert ersetzen) oder
    /// Fehler bleibt es offen.
    private func saveWeight() {
        guard let parsedWeight else { return }

        if let editingEntry {
            let previous = editingEntry.weightKilograms
            editingEntry.update(weightKilograms: parsedWeight)
            guard PersistenceErrorReporter.save(modelContext, operation: "Gewicht aktualisieren", onError: { _ in
                errorMessage = "Die Gewichtsmessung konnte nicht aktualisiert werden."
            }) else { return }
            WeightHealthWriter.shared.scheduleWrite(editingEntry)
            WeightUndo.offerRestore(editingEntry, to: previous, in: modelContext)
            close()
            return
        }

        // MARK: - Eine Messung pro Kalendertag

        // Bestehende Daten bleiben erhalten, aber neue Eingaben für denselben
        // Tag aktualisieren den Tageswert statt einen zweiten Datensatz zu
        // erzeugen. Der ursprüngliche Messzeitpunkt bleibt dabei erhalten.
        if !entriesForSelectedDay.isEmpty {
            pendingReplacementWeight = parsedWeight
            return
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

        guard PersistenceErrorReporter.save(modelContext, operation: "Gewicht speichern", onError: { _ in
            errorMessage = "Die Gewichtsmessung konnte nicht gespeichert werden."
        }) else { return }
        WeightHealthWriter.shared.scheduleWrite(newEntry)
        WeightUndo.offerRemove(newEntry, in: modelContext)
        close()
    }

    private func close() {
        weightText = ""
        weightFocused = false
        dismiss()
    }

    private func replaceExistingWeight() {
        // MARK: - Ersetzung bestätigen

        guard let pendingReplacementWeight,
              let existingEntry = entriesForSelectedDay.first
        else { return }

        let previous = existingEntry.weightKilograms
        existingEntry.update(weightKilograms: pendingReplacementWeight)

        guard PersistenceErrorReporter.save(modelContext, operation: "Gewicht ersetzen", onError: { _ in
            self.pendingReplacementWeight = nil
            errorMessage = "Die Gewichtsmessung konnte nicht gespeichert werden."
        }) else { return }
        WeightHealthWriter.shared.scheduleWrite(existingEntry)
        self.pendingReplacementWeight = nil
        WeightUndo.offerRestore(existingEntry, to: previous, in: modelContext)
        close()
    }

    // MARK: - Löschen

    private func deleteSelectedEntry() {
        guard let entryToDelete else { return }

        let removedID = entryToDelete.id
        modelContext.delete(entryToDelete)
        self.entryToDelete = nil

        guard PersistenceErrorReporter.save(modelContext, operation: "Gewicht löschen", onError: { _ in
            errorMessage = "Der Gewichtseintrag konnte nicht gelöscht werden."
        }) else { return }
        WeightHealthWriter.shared.scheduleRemove(id: removedID)
    }
}

#Preview("AddWeightView") {
    AddWeightView(selectedDate: .now)
        .modelContainer(for: [WeightEntry.self], inMemory: true)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
}

// MARK: - WeightUndo

/// „Rückgängig“ nach dem Speichern: eine neue Messung wird wieder entfernt,
/// eine ersetzte bekommt ihren alten Wert zurück, auch in Apple Health.
@MainActor
enum WeightUndo {
    static func offerRemove(_ entry: WeightEntry, in context: ModelContext) {
        VitaUndoToast.shared.show(
            BookingDayTitle.title("\(VitaFormat.kilograms(entry.weightKilograms)) gespeichert", for: entry.date),
            systemImage: "scalemass.fill",
            color: VitaPalette.weight,
            announcement: "\(VitaFormat.kilograms(entry.weightKilograms)) gespeichert"
        ) {
            guard entry.modelContext != nil, !entry.isDeleted else { return }
            let id = entry.id
            context.delete(entry)
            guard PersistenceErrorReporter.save(context, operation: "Gewicht zurücknehmen") else { return }
            WeightHealthWriter.shared.scheduleRemove(id: id)
        }
    }

    static func offerRestore(_ entry: WeightEntry, to previous: Double, in context: ModelContext) {
        guard abs(previous - entry.weightKilograms) > 0.0001 else { return }
        VitaUndoToast.shared.show(
            "\(VitaFormat.kilograms(entry.weightKilograms)) statt \(VitaFormat.kilograms(previous))",
            systemImage: "scalemass.fill",
            color: VitaPalette.weight,
            announcement: "Gewicht auf \(VitaFormat.kilograms(entry.weightKilograms)) geändert"
        ) {
            guard entry.modelContext != nil, !entry.isDeleted else { return }
            entry.update(weightKilograms: previous)
            guard PersistenceErrorReporter.save(context, operation: "Gewicht zurücknehmen") else { return }
            WeightHealthWriter.shared.scheduleWrite(entry)
        }
    }
}
