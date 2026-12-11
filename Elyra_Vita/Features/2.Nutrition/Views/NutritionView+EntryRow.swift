import SwiftUI

// MARK: - Mahlzeiten und Einträge

extension NutritionView {
    /// Kopf einer Mahlzeit: Symbolkachel, Titel, Kcal-Summe und Plus.
    /// Ohne Einträge entfällt die Summe, damit leere Mahlzeiten niedrig bleiben.
    func mealHeader(_ meal: NutritionMealType, calories: Int?) -> some View {
        HStack(spacing: VitaSpacing.medium) {
            VitaIconTile(systemImage: meal.icon, color: meal.color, size: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(meal.title)
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let calories {
                    // Feste Farben: Abschnittsköpfe dimmen hierarchische Stile zusätzlich.
                    Text(VitaFormat.kcal(calories))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .contentTransition(.numericText(value: Double(calories)))
                        .animation(.smooth, value: calories)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: VitaSpacing.small)
            Button { onAddEntry(meal, false) } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(accentColor.vitaReadable)
                    .frame(width: 34, height: 34)
                    .background(accentColor.opacity(0.15), in: Circle())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Zu \(meal.title) hinzufügen")
            .accessibilityIdentifier("nutrition.add.\(meal.rawValue)")
        }
        .textCase(nil)
        .padding(.bottom, VitaSpacing.xxSmall)
    }

    /// Echte Listenzeile: Tippen bearbeitet, nach links wischen löscht,
    /// nach rechts wischen markiert als Favorit. Gedrückt halten zeigt dieselben Aktionen.
    func entryRow(_ entry: NutritionEntry) -> some View {
        let isSelected = selectedEntryIDs.contains(ObjectIdentifier(entry))
        let favorite = isFavorite(entry)
        return Button {
            guard isSelectingEntries else {
                editingEntry = entry
                return
            }
            let id = ObjectIdentifier(entry)
            if isSelected {
                selectedEntryIDs.remove(id)
            } else {
                selectedEntryIDs.insert(id)
            }
        } label: {
            HStack(spacing: VitaSpacing.medium) {
                if isSelectingEntries {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? accentColor : .secondary)
                        .accessibilityHidden(true)
                }
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.xxSmall))
                    : AnyLayout(HStackLayout(spacing: VitaSpacing.medium))
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: VitaSpacing.xSmall) {
                            Text(entry.foodName)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            if favorite {
                                Image(systemName: "star.fill")
                                    .font(.caption)
                                    .foregroundStyle(VitaPalette.favorite)
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(entryDetail(entry))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !dynamicTypeSize.isAccessibilitySize {
                        Spacer(minLength: VitaSpacing.small)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: VitaSpacing.xxSmall) {
                        Text(VitaFormat.number(entry.calories))
                            .font(.body.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                        Text("kcal")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(entry.foodName), \(entryDetail(entry)), \(VitaFormat.kcal(entry.calories))"
                + (favorite ? ", Favorit" : "")
        )
        .accessibilityHint(isSelectingEntries ? "Auswählen" : "Bearbeiten")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !isSelectingEntries {
                Button("Löschen", systemImage: "trash", role: .destructive) {
                    deletingEntry = entry
                }
                .tint(.red)
            }
        }
        .swipeActions(edge: .leading) {
            if !isSelectingEntries {
                Button(
                    favorite ? "Kein Favorit" : "Favorit",
                    systemImage: favorite ? "star.slash" : "star"
                ) {
                    toggleFavorite(entry)
                }
                .tint(VitaPalette.favorite)
            }
        }
        .contextMenu {
            if !isSelectingEntries {
                Button(
                    favorite ? "Aus Favoriten entfernen" : "Als Favorit markieren",
                    systemImage: favorite ? "star.slash" : "star"
                ) {
                    toggleFavorite(entry)
                }
                Button("Bearbeiten", systemImage: "pencil") {
                    editingEntry = entry
                }
                Button("Löschen", systemImage: "trash", role: .destructive) {
                    deletingEntry = entry
                }
            }
        }
        // Am Eintrag verankert, damit die Rückfrage dort erscheint, wo gewischt wurde.
        .confirmationDialog(
            "Eintrag löschen?",
            isPresented: Binding(
                get: { deletingEntry === entry },
                set: {
                    if !$0, deletingEntry === entry {
                        deletingEntry = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("Löschen", role: .destructive) { deleteEntry() }
            Button("Abbrechen", role: .cancel) { deletingEntry = nil }
        } message: {
            Text(entry.foodName)
        }
    }

    /// „60 g“, „1 Portion(en)“ oder „2 Stück“, mit Marke dahinter.
    func entryDetail(_ entry: NutritionEntry) -> String {
        let amount = VitaFormat.decimal(entry.amount, upTo: 2)
        let unit = entry.unit == "portion" ? "Portion(en)" : displayUnit(for: entry.unit)
        let quantity = "\(amount) \(unit)"
        return entry.brand.isEmpty ? quantity : "\(quantity) · \(entry.brand)"
    }
}

// MARK: - Farben der Mahlzeiten

extension NutritionMealType {
    /// Farbe der Symbolkachel im Tagebuch.
    var color: Color {
        switch self {
        case .breakfast: .orange
        case .lunch: .yellow
        case .dinner: .indigo
        case .snack: .green
        }
    }
}
