import PasukiUI
import StoreKit
import SwiftUI
import UIKit

// MARK: - Abschnitte

extension SettingsView {
    // MARK: Profilkopf

    var profileHeader: some View {
        Section {
            ProfileHeaderRow(
                name: $draftName,
                isLoading: profiles.first == nil,
                onCommit: saveName
            )
        }
    }

    // MARK: Ziele

    var goalsSection: some View {
        Section("Ziele") {
            if let profile = profiles.first {
                Stepper(
                    value: Binding(
                        get: { profile.calorieGoal },
                        set: { value in
                            profile.calorieGoal = value
                            profile.markUpdated()
                            saveSettings()
                        }
                    ),
                    in: 1000 ... 6000,
                    step: 100
                ) {
                    SettingsRowLabel(
                        title: "Kalorien",
                        detail: "\(VitaFormat.kcal(profile.calorieGoal)) pro Tag",
                        systemImage: "flame.fill",
                        color: VitaPalette.calories
                    )
                }
                .accessibilityIdentifier("settings.calorieGoal")

                Stepper(
                    value: Binding(
                        get: { profile.waterGoalML },
                        set: { value in
                            profile.waterGoalML = value
                            profile.markUpdated()
                            saveSettings()
                        }
                    ),
                    in: 500 ... 6000,
                    step: 250
                ) {
                    SettingsRowLabel(
                        title: "Wasser",
                        detail: "\(VitaFormat.water(profile.waterGoalML)) pro Tag",
                        systemImage: "drop.fill",
                        color: VitaPalette.water
                    )
                }
                .accessibilityIdentifier("settings.waterGoal")
            } else {
                Text("Kalorien 1.800 kcal pro Tag")
                    .redacted(reason: .placeholder)
                Text("Wasser 2.500 ml pro Tag")
                    .redacted(reason: .placeholder)
            }

            NavigationLink {
                WaterFavoritesView()
            } label: {
                SettingsRowLabel(
                    title: "Wasser-Favoriten",
                    detail: waterFavorites.map { VitaFormat.number($0) }.joined(separator: " · ") + " ml",
                    systemImage: "star.fill",
                    color: VitaPalette.water
                )
            }
            .accessibilityIdentifier("settings.waterFavorites")
        }
    }

    // MARK: Darstellung

    var appearanceSection: some View {
        Section {
            if let profile = profiles.first {
                Picker(
                    "Erscheinungsbild",
                    selection: Binding(
                        get: { PasukiAppearance(rawValue: profile.appearanceRawValue) ?? .system },
                        set: { appearance in
                            profile.appearanceRawValue = appearance.rawValue
                            profile.markUpdated()
                            saveSettings()
                        }
                    )
                ) {
                    ForEach(PasukiAppearance.allCases) { appearance in
                        Text(appearance.title)
                            .tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.appearance")

                customColorRow(profile: profile)
            }
        } header: {
            Text("Darstellung")
        } footer: {
            Text(configuration.customColorProMessage)
        }
    }

    func customColorRow(profile: UserSettings) -> some View {
        PresetColorSelectionView(
            selection: Binding(
                get: { profile.customAccentHex },
                set: { profile.customAccentHex = $0 }
            ),
            onPresetSelected: { preset in
                profile.customAccentHex = preset.hex
                profile.accentColorRawValue = AppAccentColor(rawValue: preset.rawValue).rawValue
                profile.markUpdated()
                saveSettings()
            },
            onCustomColorChanged: { hex in
                profile.customAccentHex = hex
                profile.accentColorRawValue = AppAccentColor.custom.rawValue
                profile.markUpdated()
                saveSettings()
            },
            proAccess: proAccess
        )
    }

    // MARK: Erinnerungen

    var remindersSection: some View {
        Section {
            LabeledContent {
                Text(reminderState.title)
            } label: {
                SettingsRowLabel(title: "Mitteilungen", systemImage: "bell.badge.fill", color: VitaPalette.health)
            }
            .accessibilityIdentifier("settings.reminders.state")

            switch reminderState {
            case .notDetermined:
                Button("Erinnerungen erlauben", systemImage: "bell") {
                    Task {
                        _ = await HabitNotificationService.requestPermission()
                        await refreshPermissions()
                    }
                }
            case .denied:
                Button("In iPhone-Einstellungen öffnen", systemImage: "gear") {
                    openSystemSettings(UIApplication.openNotificationSettingsURLString)
                }
            default:
                EmptyView()
            }

            if push.isOffered {
                Toggle(isOn: $push.completionAlerts) {
                    SettingsRowLabel(title: "Wenn andere etwas erledigen", systemImage: "person.2.fill", color: VitaPalette.health)
                }
                .accessibilityIdentifier("settings.reminders.completions")
                .onChange(of: push.completionAlerts) { _, isOn in
                    guard isOn, reminderState == .notDetermined else { return }
                    Task {
                        _ = await HabitNotificationService.requestPermission()
                        await refreshPermissions()
                    }
                }
            }

            if push.offersListNews {
                ListNewsToggle { await refreshPermissions() }
            }
        } header: {
            Text("Erinnerungen")
        } footer: {
            Text([
                reminderState.footer,
                push.isOffered ? Self.completionsFooter : nil,
                push.offersListNews ? ListNewsToggle.footer : nil,
            ].compactMap(\.self).joined(separator: " "))
        }
    }

    static let completionsFooter = "Hakt jemand im Haushalt eine Aufgabe mit Punkten ab, bekommst du eine Mitteilung. Deine Erinnerung an diese Aufgabe fällt dann meist weg, auch wenn du die Mitteilung ausschaltest. Ganz sicher ist das nicht: iOS weckt Apps im Hintergrund nur begrenzt."

    // MARK: Apple Health

    var healthSection: some View {
        Section {
            LabeledContent {
                Text(healthState.title)
            } label: {
                SettingsRowLabel(title: "Apple Health", systemImage: "heart.fill", color: VitaPalette.health)
            }
            .accessibilityIdentifier("settings.health.state")

            if healthState.canRequest {
                Button("Mit Apple Health verbinden", systemImage: "link") {
                    Task {
                        try? await HealthKitService.shared.requestAuthorization()
                        UserDefaults.standard.set(true, forKey: "health.introShown")
                        await refreshPermissions()
                    }
                }
                .accessibilityIdentifier("settings.health.connect")
            } else if healthState == .connected || healthState == .denied {
                Button("Health-App öffnen", systemImage: "arrow.up.forward.app") {
                    openSystemSettings("x-apple-health://")
                }
            }
        } header: {
            Text("Verbindungen")
        } footer: {
            Text(healthState.footer)
        }
    }

    // MARK: Haushalt und Konto

        var accountSection: some View {
            Section {
                NavigationLink {
                    AccountSettingsView()
                } label: {
                    SettingsRowLabel(
                        title: "Haushalt und Konto",
                        detail: "Listen teilen und abgleichen",
                        systemImage: "person.2.fill",
                        color: VitaPalette.tasks
                    )
                }
                .accessibilityIdentifier("settings.account")
            } header: {
                Text("Konto")
            } footer: {
                Text("Ein Konto ist freiwillig. Ohne Konto läuft die App wie bisher.")
            }
        }

    // MARK: Apple Watch

    var watchSection: some View {
        Section {
            SettingsRowLabel(
                title: "Apple Watch",
                detail: "Wasser, Gewicht, Gewohnheiten und Listen direkt am Handgelenk erfassen.",
                systemImage: "applewatch",
                color: .gray
            )
            .accessibilityElement(children: .combine)
        } footer: {
            Text("Die Uhr-App wird mit der iPhone-App installiert. Die Wasser-Favoriten erscheinen dort als Schnellwahl.")
        }
    }

    // MARK: Pro

    var proSection: some View {
        Section("Elyra Vita Pro") {
            if proAccess.hasAccess(to: .customAccentColor) {
                Label {
                    Text("Pro ist aktiviert")
                } icon: {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(VitaPalette.habits)
                }
            } else if let product = proAccess.products.first {
                Button {
                    Task { await purchase(product) }
                } label: {
                    HStack {
                        Label("Pro freischalten", systemImage: "star.fill")
                        Spacer()
                        if isProcessingStoreAction {
                            ProgressView()
                        } else {
                            Text(product.displayPrice)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(isProcessingStoreAction)
            } else if proAccess.state == .loading {
                HStack {
                    ProgressView()
                    Text("StoreKit wird geladen …")
                }
            } else {
                Text("Pro ist derzeit nicht verfügbar.")
                    .foregroundStyle(.secondary)
            }

            Button("Käufe wiederherstellen") {
                Task { await restorePurchases() }
            }
            .disabled(isProcessingStoreAction)
        }
    }

    // MARK: Datenquellen

    var dataSourcesSection: some View {
        Section {
            NavigationLink {
                DataSourcesView()
            } label: {
                SettingsRowLabel(
                    title: "Datenquellen",
                    detail: "Nährwertdaten und Lizenzen",
                    systemImage: "books.vertical.fill",
                    color: VitaPalette.calories
                )
            }
            .accessibilityIdentifier("settings.dataSources")
        }
    }

    // MARK: Hilfen

    func openSystemSettings(_ string: String) {
        guard let url = URL(string: string) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - SettingsRowLabel

/// Zeile mit Symbolkachel, Titel und optionaler Beschreibung wie in den
/// iPhone-Einstellungen. Bei großer Schrift bricht der Text um.
struct SettingsRowLabel: View {
    let title: String
    var detail: String?
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: VitaSpacing.medium) {
            VitaIconTile(systemImage: systemImage, color: color, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }
}

// MARK: - ProfileHeaderRow

/// Kopf des Profils: Avatar mit Kürzel in der Akzentfarbe und der Name.
struct ProfileHeaderRow: View {
    @Binding var name: String
    let isLoading: Bool
    let onCommit: () -> Void

    @Environment(\.elyraAccentColor) private var accentColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title) private var avatarSize: CGFloat = 60
    @FocusState private var nameFocused: Bool

    var body: some View {
        let side = min(avatarSize, 96)
        // Bei sehr großer Schrift steht der Name unter dem Avatar.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: VitaSpacing.medium))
            : AnyLayout(HStackLayout(spacing: VitaSpacing.large))
        layout {
            avatar(side: side)
            VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
                if isLoading {
                    Text("Dein Name")
                        .font(.title3.weight(.semibold))
                        .redacted(reason: .placeholder)
                } else {
                    TextField("Dein Name", text: $name)
                        .font(.title3.weight(.semibold))
                        .textContentType(.name)
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .onSubmit(onCommit)
                        // Auch ohne Return speichern, sobald das Feld verlassen wird.
                        .onChange(of: nameFocused) { _, focused in
                            if !focused { onCommit() }
                        }
                        .accessibilityIdentifier("settings.name")
                }
                Text("Erscheint in der Begrüßung auf „Heute“.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, VitaSpacing.small)
    }

    @ViewBuilder
    private func avatar(side: CGFloat) -> some View {
        Group {
            if let initials = ProfileInitials.make(from: name) {
                Text(initials)
                    .font(.title2.weight(.bold))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(side * 0.12)
            } else {
                Image(systemName: "person.fill")
                    .font(.title)
            }
        }
        .foregroundStyle(accentColor.vitaOnColor)
        .frame(width: side, height: side)
        .background(accentColor.gradient, in: Circle())
        .accessibilityHidden(true)
    }
}

    // MARK: - AccountSettingsView

    /// Konto und Haushalt als eigene Seite, damit das Profil ruhig bleibt
    /// und der Kontodienst erst beim Öffnen startet.
    struct AccountSettingsView: View {
        var body: some View {
            AccountSection()
                .vitaList()
            .navigationTitle("Haushalt und Konto")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
