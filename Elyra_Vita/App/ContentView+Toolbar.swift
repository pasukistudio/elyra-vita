import SwiftUI

/// Einheitliche Kopfzeile: rechts eine Aktion für die Seite, ganz rechts das Profil.
extension ContentView {
    /// Heute und Tagebuch: Kalender zum Springen an einen beliebigen Tag.
    @ToolbarContentBuilder
    var overviewToolbar: some ToolbarContent {
        calendarItem
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        profileToolbar
    }

    @ToolbarContentBuilder
    private var calendarItem: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { showingDatePicker = true } label: {
                Image(systemName: "calendar")
            }
            .accessibilityLabel("Datum auswählen")
            .accessibilityIdentifier("toolbar.calendar")
        }
    }

    /// Tagebuch: dazu an anderen Tagen der Sprung zurück.
    @ToolbarContentBuilder
    var dayToolbar: some ToolbarContent {
        if !Calendar.current.isDateInToday(selectedDate) {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Heute") {
                    withAnimation(.snappy) { selectedDate = .now }
                }
                .accessibilityLabel("Zu heute springen")
                .accessibilityIdentifier("toolbar.today")
            }
        }
        calendarItem
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        profileToolbar
    }

    /// Profil und Einstellungen, auf jedem Tab an derselben Stelle.
    @ToolbarContentBuilder
    var profileToolbar: some ToolbarContent {
        ProfileToolbarItem { showingSettings = true }
    }

    /// Planen: Plus für den gewählten Bereich, dann das Profil.
    @ToolbarContentBuilder
    var planningToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if habitsEditMode.isEditing {
                Button("Fertig") {
                    withAnimation { habitsEditMode = .inactive }
                }
                .accessibilityIdentifier("toolbar.planning.done")
            } else if selectedPlanningArea == .habits, canReorderHabits {
                Menu {
                    Button(planningAddTitle, systemImage: "plus", action: addPlanningItem)
                    Button("Reihenfolge ändern", systemImage: "arrow.up.arrow.down") {
                        withAnimation { habitsEditMode = .active }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Gewohnheit hinzufügen oder ordnen")
                .accessibilityIdentifier("toolbar.planning.add")
            } else if selectedPlanningArea == .todos, todoLists.count > 1 {
                Menu {
                    Button(planningAddTitle, systemImage: "plus", action: addPlanningItem)
                    Button("Listen ordnen", systemImage: "arrow.up.arrow.down") {
                        showingTodoListOrder = true
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Aufgabenliste hinzufügen oder ordnen")
                .accessibilityIdentifier("toolbar.planning.add")
            } else {
                Button(action: addPlanningItem) {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(planningAddTitle)
                .accessibilityIdentifier("toolbar.planning.add")
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        profileToolbar
    }

    /// Ordnen lohnt erst ab zwei aktiven Gewohnheiten, wie bisher beim Bearbeiten-Knopf.
    var canReorderHabits: Bool {
        habits.filter { !$0.isArchived }.count > 1
    }

    var planningAddTitle: String {
        switch selectedPlanningArea {
        case .habits: "Neue Gewohnheit"
        case .shopping: "Neue Einkaufsliste"
        case .todos: "Neue Aufgabenliste"
        }
    }

    func addPlanningItem() {
        switch selectedPlanningArea {
        case .habits: showingNewHabit = true
        case .shopping: showingNewShoppingList = true
        case .todos: showingNewTodoList = true
        }
    }
}
