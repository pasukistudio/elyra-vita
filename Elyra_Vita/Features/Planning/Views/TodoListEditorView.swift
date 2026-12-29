import SwiftData
import SwiftUI

struct TodoListEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    private let list: TodoList?
    /// Gleich nach dem Anlegen, noch vor dem Teilen: Die Seite zeigt die neue Liste.
    private let onCreated: (UUID) -> Void
    @State private var name: String
    @State private var countsPoints: Bool
    @FocusState private var nameFocused: Bool

    /// Neue Liste: gleich im Haushalt teilen und Punkte zählen (nur mit Haushalt).
    @State private var household = HouseholdService.shared
    @State private var sharedHouseholdID: UUID?
    @State private var isSharing = false
    @State private var shareError: String?

    init(list: TodoList? = nil, onCreated: @escaping (UUID) -> Void = { _ in }) {
        self.list = list
        self.onCreated = onCreated
        _name = State(initialValue: list?.name ?? "")
        _countsPoints = State(initialValue: list?.countsPoints ?? false)
    }

    /// Punkte gibt es nur in geteilten Listen, und erst, wenn der Server sie kennt.
    private var offersPoints: Bool {
        guard let list else { return false }
        return list.countsPoints || (SharedLists.isShared(list.id) && SyncCoordinator.shared.pointsAvailable)
    }

    /// Beim Anlegen: angemeldet und mindestens ein Haushalt da.
    private var offersHousehold: Bool {
        list == nil && BackendClient.isSignedIn && !household.households.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name der Aufgabenliste", text: $name)
                    .focused($nameFocused)

                if offersHousehold {
                    householdSection
                }

                if offersPoints {
                    Section {
                        Toggle("Punkte zählen", systemImage: "star.circle", isOn: $countsPoints)
                    } footer: {
                        Text(countsPoints
                            ? "Wiederkehrende Aufgaben bringen Punkte. Wer zuerst abhakt, bekommt sie; alle im Haushalt sehen, wer was erledigt hat."
                            : "Für wiederkehrende Aufgaben im Haushalt, etwa „jeden Samstag Wäsche“. Wer zuerst abhakt, bekommt die Punkte.")
                    }
                }
            }
            .navigationTitle("Aufgabenliste")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { nameFocused = list == nil }
            .task {
                guard list == nil, BackendClient.isSignedIn else { return }
                await household.load()
            }
            .vitaGuardsUnsavedChanges(tracking: [AnyHashable(name), AnyHashable(countsPoints)]) { dismiss() }
            .disabled(isSharing)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if isSharing {
                        ProgressView()
                    } else {
                        Button(list == nil ? "Anlegen" : "Speichern") { save() }
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .alert("Liste teilen", isPresented: Binding(get: { shareError != nil }, set: { if !$0 { shareError = nil } })) {
                Button("OK", role: .cancel) { dismiss() }
            } message: {
                Text(shareError ?? "")
            }
        }
    }

    /// „Für mich“ oder „Im Haushalt mit Punkten“; so braucht es keinen Umweg über
    /// Teilen und Bearbeiten.
    private var householdSection: some View {
        Section {
            Picker("Liste", selection: $sharedHouseholdID) {
                Text("Nur für mich").tag(UUID?.none)
                ForEach(household.households) { item in
                    Text(household.households.count == 1
                        ? "Im Haushalt mit Punkten"
                        : "\(item.name) mit Punkten")
                        .tag(UUID?.some(item.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } footer: {
            Text(sharedHouseholdID == nil
                ? "Nur du siehst die Liste. Teilen kannst du sie später."
                : "Alle im Haushalt sehen die Liste. Wiederkehrende Aufgaben bringen Punkte; wer zuerst abhakt, bekommt sie.")
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        if let list {
            list.update(name: trimmedName)
            if offersPoints, list.countsPoints != countsPoints {
                list.countsPoints = countsPoints
                list.updatedAt = .now
            }
            if PersistenceErrorReporter.save(modelContext, operation: "To-do-Liste speichern") {
                Task { await ChoreReminders.refresh(in: modelContext) }
                dismiss()
            }
            return
        }

        // Das Teilen kopiert die Liste samt „Punkte zählen“ in den Haushalt.
        let newList = TodoList(name: trimmedName)
        let target = offersHousehold ? sharedHouseholdID : nil
        if target != nil { newList.countsPoints = true }
        modelContext.insert(newList)
        guard PersistenceErrorReporter.save(modelContext, operation: "To-do-Liste speichern") else { return }
        onCreated(newList.id)
        guard let target else {
            Task { await ChoreReminders.refresh(in: modelContext) }
            dismiss()
            return
        }
        isSharing = true
        Task {
            let shared = await household.share(.todo, listID: newList.id, into: target)
            isSharing = false
            if shared {
                await ChoreReminders.refresh(in: modelContext)
                dismiss()
            } else {
                // Bleibt eine persönliche Liste; ohne Haushalt keine Punkte.
                if newList.modelContext != nil, !newList.isDeleted {
                    newList.countsPoints = false
                    newList.updatedAt = .now
                    PersistenceErrorReporter.save(modelContext, operation: "To-do-Liste speichern")
                }
                shareError = (household.errorMessage ?? "Das Teilen hat nicht geklappt.")
                    + " Die Liste ist bei dir angelegt; teilen kannst du sie später."
            }
        }
    }
}
