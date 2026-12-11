import SwiftData
import SwiftUI

struct TodoTaskEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    private let list: TodoList
    private let task: TodoTask?
    @State private var title: String
    @State private var note: String
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var priority: Int
    @FocusState private var titleFocused: Bool
    @Environment(\.elyraAccentColor) private var accentColor

    /// Schnellwahl für die Fälligkeit; „Datum“ öffnet den Kalender.
    private enum DueChoice: String, CaseIterable, Identifiable {
        case none, today, tomorrow, nextWeek, date
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: "Ohne"
            case .today: "Heute"
            case .tomorrow: "Morgen"
            case .nextWeek: "Nächste Woche"
            case .date: "Datum"
            }
        }
    }

    private var selectedChoice: DueChoice {
        guard hasDueDate else { return .none }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let day = calendar.startOfDay(for: dueDate)
        switch calendar.dateComponents([.day], from: today, to: day).day ?? 0 {
        case 0: return .today
        case 1: return .tomorrow
        case 7: return .nextWeek
        default: return .date
        }
    }

    private func apply(_ choice: DueChoice) {
        let today = Calendar.current.startOfDay(for: .now)
        func day(_ offset: Int) -> Date {
            Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today
        }
        switch choice {
        case .none: hasDueDate = false
        case .today: hasDueDate = true; dueDate = today
        case .tomorrow: hasDueDate = true; dueDate = day(1)
        case .nextWeek: hasDueDate = true; dueDate = day(7)
        case .date:
            if !hasDueDate { dueDate = day(2) }
            hasDueDate = true
        }
    }

    init(list: TodoList, task: TodoTask? = nil) {
        self.list = list
        self.task = task
        _title = State(initialValue: task?.title ?? "")
        _note = State(initialValue: task?.note ?? "")
        _hasDueDate = State(initialValue: task?.dueDate != nil)
        _dueDate = State(initialValue: task?.dueDate ?? .now)
        _priority = State(initialValue: task?.priority ?? 1)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: VitaSpacing.medium) {
                        VitaIconTile(systemImage: "checklist", color: VitaPalette.tasks, size: 40)
                        TextField("Was ist zu tun?", text: $title, axis: .vertical)
                            .font(.title3.weight(.semibold))
                            .focused($titleFocused)
                    }
                    .padding(.vertical, VitaSpacing.xxSmall)
                    TextField("Notiz (optional)", text: $note, axis: .vertical)
                        .lineLimit(2 ... 5)
                } footer: {
                    Text("In „\(list.name)“")
                }

                Section("Fällig") {
                    VitaFlowLayout {
                        ForEach(DueChoice.allCases) { choice in
                            Button {
                                withAnimation(.snappy) { apply(choice) }
                            } label: {
                                VitaChip(title: choice.title, isSelected: selectedChoice == choice, tint: accentColor)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selectedChoice == choice ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, VitaSpacing.xxSmall)
                    if hasDueDate {
                        DatePicker("Datum", selection: $dueDate, displayedComponents: .date)
                    }
                }

                Section("Priorität") {
                    Picker("Priorität", selection: $priority) {
                        Text("Niedrig").tag(0)
                        Text("Normal").tag(1)
                        Text("Hoch").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            .navigationTitle(task == nil ? "Neue Aufgabe" : "Aufgabe")
            .navigationBarTitleDisplayMode(.inline)
            .task { if task == nil { titleFocused = true } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(task == nil ? "Anlegen" : "Speichern") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        if let task {
            task.update(
                title: trimmedTitle,
                note: note,
                dueDate: hasDueDate ? dueDate : nil,
                priority: priority
            )
        } else {
            // Wie auf der Planungsseite: neue Aufgaben kommen ans Ende der Liste.
            let listID = list.id
            let existing = (try? modelContext.fetch(FetchDescriptor<TodoTask>(predicate: #Predicate { $0.listID == listID }))) ?? []
            let next = (existing.map(\.sortOrder).max() ?? -1) + 1
            modelContext.insert(
                TodoTask(
                    listID: list.id,
                    title: trimmedTitle,
                    note: note,
                    dueDate: hasDueDate ? dueDate : nil,
                    priority: priority,
                    sortOrder: next
                )
            )
            list.updatedAt = .now
        }
        if PersistenceErrorReporter.save(modelContext, operation: "To-do speichern") {
            dismiss()
        }
    }
}
