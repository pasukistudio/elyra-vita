import SwiftUI

/// Einheitliche Kopfzeile: rechts eine Aktion für die Seite, ganz rechts das Profil.
extension ContentView {
    /// Heute: Kalender, der Verlauf aller Werte, dann das Profil.
    @ToolbarContentBuilder
    var overviewToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { calendarButton }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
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

    /// Auf Heute, solange ein anderer Tag gewählt ist.
    var backToTodayButton: some View {
        Button("Zurück zu heute", systemImage: "arrow.uturn.backward") {
            withAnimation(.snappy) { selectedDate = .now }
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityIdentifier("overview.today")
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
}
