import HealthKit
import PasukiUI
import SwiftUI

// MARK: - Lesen aus Apple Health

/// Was die Analyse aus Apple Health braucht; austauschbar für Vorschauen.
@MainActor
protocol AnalysisHealthReading {
    func access(for kind: AnalysisHealthKind) async -> HealthReadAccess
    /// Fragt nur Leserechte an.
    func requestReadAccess(for kinds: Set<AnalysisHealthKind>) async throws
    /// Schritte je Kalendertag in einer Sammelabfrage.
    func dailySteps(from start: Date, to end: Date) async throws -> [Date: Double]
    /// Alle Schlafphasen im Zeitraum in einer Abfrage.
    func asleepIntervals(from start: Date, to end: Date) async throws -> [DateInterval]
}

extension AnalysisHealthKind {
    /// Gleicher Datentyp wie bei den Gewohnheiten mit Automatik.
    var healthObjectType: HKObjectType? {
        switch self {
        case .steps: HabitAutoMetric.steps.healthObjectType
        case .sleep: HabitAutoMetric.sleepHours.healthObjectType
        }
    }
}

extension HealthKitService: AnalysisHealthReading {
    func access(for kind: AnalysisHealthKind) async -> HealthReadAccess {
        guard let type = kind.healthObjectType else { return .unavailable }
        return await readAccess(for: [type])
    }

    func requestReadAccess(for kinds: Set<AnalysisHealthKind>) async throws {
        try await requestReadAccess(for: Set(kinds.compactMap(\.healthObjectType)))
    }
}

// MARK: - Karten

extension AnalysisView {
    func healthState(_ kind: AnalysisHealthKind) -> AnalysisHealthState? {
        guard let access = healthAccess[kind] else { return nil }
        return .make(access: access, days: kind == .steps ? healthSteps : healthSleep)
    }

    /// Schritte und Schlaf. Solange beide nicht verbunden oder nicht verfügbar
    /// sind, steht eine gemeinsame Karte da statt zweier gleicher.
    @ViewBuilder
    var healthCards: some View {
        let steps = healthState(.steps)
        let sleep = healthState(.sleep)
        if let steps, let sleep {
            if steps == sleep, steps == .unavailable || steps == .notRequested {
                healthConnectCard(unavailable: steps == .unavailable)
            } else {
                stepsCard(steps)
                sleepCard(sleep)
            }
        }
    }

    private func healthConnectCard(unavailable: Bool) -> some View {
        VStack(alignment: .leading, spacing: VitaSpacing.medium) {
            HStack(spacing: VitaSpacing.medium) {
                VitaIconTile(systemImage: "heart.text.square.fill", color: VitaPalette.health)
                Text("Schritte und Schlaf").font(.vitaCardTitle)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if unavailable {
                healthHint("Apple Health ist auf diesem Gerät nicht verfügbar.")
            } else {
                healthHint("Sieh hier deine Schritte und deinen Schlaf aus Apple Health. Elyra Vita liest sie nur und schreibt nichts dazu.")
                connectButton(for: Set(AnalysisHealthKind.allCases))
            }
        }
        .vitaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("analysis.health.connect")
    }

    private func stepsCard(_ state: AnalysisHealthState) -> some View {
        let days = healthSteps ?? []
        let average = state == .data ? AnalysisCalculator.averageOfLoggedDays(days) : nil
        // Der Verlauf liest über die allgemeine Health-Verbindung von „Heute“.
        let metric: HealthTrendMetric? = healthIntroShown ? .steps : nil
        return card(
            title: "Schritte",
            symbol: "shoeprints.fill",
            tint: VitaPalette.steps,
            value: average.map { VitaFormat.number($0) },
            unit: "Schritte Ø",
            caption: "Schnitt an Tagen mit Schritten · Apple Health",
            metric: metric
        ) {
            healthContent(.steps, state: state) {
                AnalysisBarChart(
                    title: "Schritte",
                    days: chartDays(days, mode: .averageOfLoggedDays),
                    tint: VitaPalette.steps,
                    goal: nil,
                    unit: "Schritte",
                    isWeekly: isWeekly(days)
                )
                weeklyNote(isWeekly(days), "Schnitt je Tag")
            }
        }
        .accessibilityIdentifier("analysis.health.steps")
    }

    private func sleepCard(_ state: AnalysisHealthState) -> some View {
        let days = healthSleep ?? []
        let average = state == .data ? AnalysisCalculator.averageOfLoggedDays(days) : nil
        return card(
            title: "Schlaf",
            symbol: "bed.double.fill",
            tint: VitaPalette.sleep,
            value: average.map { VitaFormat.decimal($0) },
            unit: "Std. Ø",
            caption: "Schnitt je Nacht · zählt zum Tag des Aufwachens · Apple Health",
            metric: nil
        ) {
            healthContent(.sleep, state: state) {
                AnalysisBarChart(
                    title: "Schlaf",
                    days: chartDays(days, mode: .averageOfLoggedDays),
                    tint: VitaPalette.sleep,
                    goal: nil,
                    unit: "Std.",
                    isWeekly: isWeekly(days),
                    fractionDigits: 1
                )
                weeklyNote(isWeekly(days), "Schnitt je Nacht")
            }
        }
        .accessibilityIdentifier("analysis.health.sleep")
    }

    @ViewBuilder
    private func healthContent(
        _ kind: AnalysisHealthKind,
        state: AnalysisHealthState,
        @ViewBuilder chart: () -> some View
    ) -> some View {
        switch state {
        case .data:
            chart()
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 60)
                .accessibilityLabel("\(kind.title) werden geladen")
        case .empty:
            healthHint(kind.emptyText)
        case .notRequested:
            healthHint("Erlaube das Lesen aus Apple Health, um \(kind == .steps ? "deine Schritte" : "deinen Schlaf") hier zu sehen.")
            connectButton(for: [kind])
        case .unavailable:
            healthHint("Apple Health ist auf diesem Gerät nicht verfügbar.")
        }
    }

    private func healthHint(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func connectButton(for kinds: Set<AnalysisHealthKind>) -> some View {
        Button {
            Task { await connectHealth(kinds) }
        } label: {
            Label("Apple Health verbinden", systemImage: "heart.fill")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.vitaProminent)
        .disabled(isRequestingHealth)
        .accessibilityIdentifier("analysis.health.connectButton")
    }

    // MARK: - Laden

    /// Für `.task(id:)`: neu laden, wenn Zeitraum oder Starttag wechseln.
    var healthLoadKey: String {
        "\(range.rawValue)-\(analysisStartDay.timeIntervalSinceReferenceDate)"
    }

    /// Fragt nichts an: liest nur, wenn schon nach dem Leserecht gefragt wurde.
    func loadHealth() async {
        let reader = healthReader
        var access: [AnalysisHealthKind: HealthReadAccess] = [:]
        for kind in AnalysisHealthKind.allCases {
            access[kind] = await reader.access(for: kind)
        }
        healthAccess = access

        let start = analysisStartDay
        let now = Date.now
        let calendar = Calendar.current
        let stepsEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let sleepInterval = AnalysisHealth.sleepQueryInterval(from: start, now: now, calendar: calendar)

        // Je Kennzahl eine Abfrage für den ganzen Zeitraum, nicht eine je Tag.
        // Ein Fehler zählt wie „keine Daten“: HealthKit meldet abgelehntes Lesen nicht.
        var stepsResult: [Date: Double]?
        if access[.steps] == .requested {
            stepsResult = (try? await reader.dailySteps(from: start, to: stepsEnd)) ?? [:]
        }
        var sleepResult: [DateInterval]?
        if access[.sleep] == .requested {
            sleepResult = (try? await reader.asleepIntervals(from: sleepInterval.start, to: sleepInterval.end)) ?? []
        }
        guard !Task.isCancelled else { return }

        healthSteps = stepsResult.map { AnalysisHealth.steps($0, from: start, now: now, calendar: calendar) }
        healthSleep = sleepResult.map { AnalysisHealth.sleepHours($0, from: start, now: now, calendar: calendar) }
    }

    /// Fragt erst auf Knopfdruck nach dem Leserecht, dann wird gelesen.
    private func connectHealth(_ kinds: Set<AnalysisHealthKind>) async {
        isRequestingHealth = true
        defer { isRequestingHealth = false }
        try? await healthReader.requestReadAccess(for: kinds)
        await loadHealth()
    }
}
