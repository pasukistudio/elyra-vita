import SwiftUI

// MARK: - ListSwitcher

/// Name der gezeigten Liste, rechts „Liste wechseln“. Die ganze Zeile öffnet
/// das Menü mit allen Listen und allem, was man mit einer Liste tun kann.
struct ListSwitcher: View {
    struct Entry: Identifiable {
        let id: UUID
        let name: String
        let openCount: Int
    }

    /// Was sich mit der gezeigten Liste tun lässt; nil fehlt im Menü.
    struct Actions {
        let new: () -> Void
        var order: (() -> Void)?
        let edit: () -> Void
        /// Nur angemeldet; bei geteilten Listen fällt es weg.
        var share: (() -> Void)?
        var history: (() -> Void)?
        /// Mitglieder, Einladen und Verlassen; nur bei geteilten Listen.
        let household: () -> Void
        let delete: () -> Void
    }

    let entries: [Entry]
    let current: Entry
    let identifier: String
    let onSelect: (UUID) -> Void
    let actions: Actions

    var body: some View {
        Section {
            Menu {
                menu
            } label: {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        title.fixedSize()
                        Spacer(minLength: VitaSpacing.medium)
                        action.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        action
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(current.name)\(SharedLists.isShared(current.id) ? ", geteilt" : ""), \(actionTitle)")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(identifier)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listSectionMargins(.bottom, 2)
    }

    @ViewBuilder
    private var menu: some View {
        if entries.count > 1 {
            Section("Listen") {
                ForEach(entries) { entry in
                    Toggle(isOn: Binding(get: { entry.id == current.id }, set: { _ in onSelect(entry.id) })) {
                        Text(entry.name)
                        Text(Self.openText(entry.openCount) + (SharedLists.isShared(entry.id) ? ", geteilt" : ""))
                    }
                }
            }
        }
        Section {
            Button("Neue Liste", systemImage: "plus", action: actions.new)
            if let order = actions.order, entries.count > 1 {
                Button("Listen ordnen", systemImage: "arrow.up.arrow.down", action: order)
            }
        }
        Section("„\(current.name)“") {
            Button("Liste bearbeiten", systemImage: "pencil", action: actions.edit)
            if SharedLists.isShared(current.id) {
                Button("Haushalt ansehen", systemImage: "person.2", action: actions.household)
            } else if let share = actions.share {
                Button("Im Haushalt teilen", systemImage: "person.2", action: share)
            }
            if let history = actions.history {
                Button("Verlauf", systemImage: "clock.arrow.circlepath", action: history)
            }
            Button("Liste löschen", systemImage: "trash", role: .destructive, action: actions.delete)
        }
    }

    static func openText(_ count: Int) -> String {
        count == 0 ? "nichts offen" : "\(count) offen"
    }

    private var actionTitle: String {
        entries.count > 1 ? "Liste wechseln" : "Liste verwalten"
    }

    private var title: some View {
        HStack(spacing: VitaSpacing.xSmall) {
            Text(current.name)
                .font(.title3.bold())
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.leading)
            SharedListBadge(listID: current.id)
        }
    }

    private var action: some View {
        HStack(spacing: 5) {
            Text(actionTitle)
                .multilineTextAlignment(.leading)
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote.weight(.semibold))
        }
        .foregroundStyle(.tint)
    }
}

// MARK: - HouseholdSheet

/// Der Haushalt als Blatt: Mitglieder, Einladen, Verlassen.
struct HouseholdSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HouseholdView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { dismiss() }
                    }
                }
        }
    }
}
