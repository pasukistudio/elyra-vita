import SwiftData
import SwiftUI

// MARK: - HabitEditing

/// Abhaken mit Hinweis, Ordnen und Löschen auf der Seite Gewohnheiten.
@MainActor
enum HabitEditing {
    /// Hakt ab oder nimmt zurück; nach dem Abhaken bietet der Hinweis „Rückgängig“ an.
    static func toggle(_ habit: Habit, on day: Date, message: String, in context: ModelContext) {
        guard let completions = try? HabitCompletionStore.completions(of: habit.id, in: context) else { return }
        HabitDayToggle.toggle(habit, on: day, completions: completions, in: context)
        guard isDone(habit, on: day, in: context) else { return VitaUndoToast.shared.hide() }
        VitaUndoToast.shared.show(message, systemImage: "checkmark.circle.fill") {
            // Inzwischen gelöscht oder schon zurückgenommen: nichts zu tun.
            guard habit.modelContext != nil, !habit.isDeleted, isDone(habit, on: day, in: context),
                  let current = try? HabitCompletionStore.completions(of: habit.id, in: context) else { return }
            HabitDayToggle.toggle(habit, on: day, completions: current, in: context)
        }
    }

    private static func isDone(_ habit: Habit, on day: Date, in context: ModelContext) -> Bool {
        guard let completions = try? HabitCompletionStore.completions(of: habit.id, in: context) else { return false }
        return HabitDayToggle.isDone(habit, on: day, completions: completions)
    }

    /// Alle Gewohnheiten in neuer Reihenfolge, nachdem in `group` gezogen wurde.
    /// Die Plätze der Gruppe bleiben, damit andere Gruppen nicht durcheinandergeraten.
    static func reordered(_ all: [Habit], group: [Habit], from source: IndexSet, to destination: Int) -> [Habit] {
        var moved = group
        moved.move(fromOffsets: source, toOffset: destination)
        let ids = Set(group.map(\.id))
        var next = moved.makeIterator()
        return all.map { ids.contains($0.id) ? next.next() ?? $0 : $0 }
    }

    /// Speichert die neue Reihenfolge. Die Uhrzeit bleibt der erste Schlüssel:
    /// Gewohnheiten mit verschiedenen Zeiten springen auf ihren Platz zurück.
    static func move(_ group: [Habit], in all: [Habit], from source: IndexSet, to destination: Int, context: ModelContext) {
        for (index, habit) in reordered(all, group: group, from: source, to: destination).enumerated()
            where habit.sortOrder != index {
            habit.sortOrder = index
            habit.updatedAt = .now
        }
        PersistenceErrorReporter.save(context, operation: "Reihenfolge ändern")
    }

    /// Löscht die Gewohnheit samt ihren Abschlüssen. Hat der Abgleich sie
    /// inzwischen entfernt, ist nichts mehr zu tun; wurde sie zusammengelegt,
    /// geht die gemeinsame.
    static func delete(_ habit: Habit, in context: ModelContext, defaults: UserDefaults = .standard) throws {
        guard let habit = try HabitMergeAliases.live(habit, in: context, defaults: defaults) else { return }
        for completion in try HabitCompletionStore.completions(of: habit.id, in: context) {
            context.delete(completion)
        }
        context.delete(habit)
        PersistenceErrorReporter.save(context, operation: "Habit löschen")
    }
}
