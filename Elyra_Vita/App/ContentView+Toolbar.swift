import SwiftUI

/// Einheitliche Kopfzeile: rechts eine Aktion für die Seite, ganz rechts das Profil.
extension ContentView {
    /// Heute: der Verlauf aller Werte, dann das Profil.
    @ToolbarContentBuilder
    var overviewToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Verlauf") { navigation.show(.history) }
                .accessibilityIdentifier("toolbar.history")
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        profileToolbar
    }

    /// Mahlzeiten: Kalender und an anderen Tagen der Sprung zurück.
    @ToolbarContentBuilder
    var dayToolbar: some ToolbarContent {
        if !Calendar.current.isDateInToday(selectedDate) {
            ToolbarItem(placement: .topBarTrailing) { todayButton }
        }
        ToolbarItem(placement: .topBarTrailing) { calendarButton }
    }

    var todayButton: some View {
        Button("Heute") {
            withAnimation(.snappy) { selectedDate = .now }
        }
        .accessibilityLabel("Zu heute springen")
        .accessibilityIdentifier("toolbar.today")
    }

    /// Springt an einen beliebigen Tag.
    var calendarButton: some View {
        Button { showingDatePicker = true } label: {
            Image(systemName: "calendar")
        }
        .accessibilityLabel("Datum auswählen")
        .accessibilityIdentifier("toolbar.calendar")
    }

    /// Profil und Einstellungen, auf jedem Tab an derselben Stelle.
    @ToolbarContentBuilder
    var profileToolbar: some ToolbarContent {
        ProfileToolbarItem { showingSettings = true }
    }

    /// Gewohnheiten: Plus, ab zwei auch „Reihenfolge ändern“.
    @ToolbarContentBuilder
    var habitsToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if habitsEditMode.isEditing {
                Button("Fertig") {
                    withAnimation { habitsEditMode = .inactive }
                }
                .accessibilityIdentifier("toolbar.habits.done")
            } else {
                PlusToolbarButton(
                    title: "Neue Gewohnheit",
                    menuLabel: "Gewohnheit hinzufügen oder ordnen",
                    identifier: "toolbar.habits.add",
                    orderTitle: canReorderHabits ? "Reihenfolge ändern" : nil,
                    onOrder: { withAnimation { habitsEditMode = .active } },
                    onAdd: { showingNewHabit = true }
                )
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        profileToolbar
    }

    /// Aufgaben: Plus für eine Liste, ab zwei auch „Listen ordnen“.
    @ToolbarContentBuilder
    var tasksToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            PlusToolbarButton(
                title: "Neue Aufgabenliste",
                menuLabel: "Aufgabenliste hinzufügen oder ordnen",
                identifier: "toolbar.tasks.add",
                orderTitle: todoLists.count > 1 ? "Listen ordnen" : nil,
                onOrder: { showingTodoListOrder = true },
                onAdd: { showingNewTodoList = true }
            )
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        profileToolbar
    }

    @ToolbarContentBuilder
    var shoppingToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            PlusToolbarButton(
                title: "Neue Einkaufsliste",
                identifier: "toolbar.shopping.add",
                onAdd: { showingNewShoppingList = true }
            )
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        profileToolbar
    }

    /// Ordnen lohnt erst ab zwei aktiven Gewohnheiten.
    private var canReorderHabits: Bool {
        habits.filter { !$0.isArchived }.count > 1
    }
}

/// Plus in der Kopfzeile; gibt es etwas zu ordnen, wird daraus ein Menü.
private struct PlusToolbarButton: View {
    let title: String
    var menuLabel = ""
    let identifier: String
    var orderTitle: String?
    var onOrder: () -> Void = {}
    let onAdd: () -> Void

    var body: some View {
        if let orderTitle {
            Menu {
                Button(title, systemImage: "plus", action: onAdd)
                Button(orderTitle, systemImage: "arrow.up.arrow.down", action: onOrder)
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(menuLabel)
            .accessibilityIdentifier(identifier)
        } else {
            Button(action: onAdd) {
                Image(systemName: "plus")
            }
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
        }
    }
}
