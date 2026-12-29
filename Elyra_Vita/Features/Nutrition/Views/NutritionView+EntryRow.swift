import SwiftUI

// MARK: - Mahlzeiten und Einträge

extension NutritionView {
    /// Kopf einer Mahlzeit: Symbol, Titel und Kalorien. Eingetragene Mahlzeiten
    /// haben ein sattes Feld, leere ein zartes.
    func mealHeader(_ meal: NutritionMealType, calories: Int?) -> some View {
        HStack(spacing: VitaSpacing.medium) {
            if calories != nil {
                VitaIconTile(systemImage: meal.icon, color: VitaPalette.calories)
            } else {
                VitaSymbolField(systemImage: meal.icon, color: VitaPalette.calories, size: 32)
            }
            VitaListTitle(title: meal.title)
            Spacer(minLength: VitaSpacing.small)
            if let calories {
                // Feste Farbe: Abschnittsköpfe dimmen hierarchische Stile zusätzlich.
                Text(VitaFormat.kcal(calories))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(VitaPalette.quietText)
                    .contentTransition(.numericText(value: Double(calories)))
                    .animation(.smooth, value: calories)
            }
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Letzte Zeile jeder Mahlzeit, auch wenn noch nichts eingetragen ist.
    func addRow(_ meal: NutritionMealType) -> some View {
        Button { onAddEntry(meal, false) } label: {
            Label("Eintragen", systemImage: "plus")
                .fontWeight(.medium)
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(meal.title) eintragen")
        .accessibilityIdentifier("nutrition.add.\(meal.rawValue)")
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
                    VitaCheckmark(isOn: isSelected, feedback: false)
                        .font(.title3)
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
                // Ohne Rolle: Sie nähme die Zeile schon vor der Rückfrage heraus, und die Liste stürzt ab.
                Button("Löschen", systemImage: "trash") {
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

    /// „60 g“, „1 Portion“ oder „2 Stück“, mit Marke dahinter.
    func entryDetail(_ entry: NutritionEntry) -> String {
        let amount = VitaFormat.amount(entry.amount)
        let unit = entry.unit == "portion" ? (entry.amount == 1 ? "Portion" : "Portionen") : displayUnit(for: entry.unit)
        let quantity = "\(amount) \(unit)"
        return entry.brand.isEmpty ? quantity : "\(quantity) · \(entry.brand)"
    }
}
