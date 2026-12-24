import SwiftUI

/// Bausteine des Kochmodus: Schritt oben, Timer, große Knöpfe unten, Helfer eingeklappt.
extension CookingModeView {
    var progressHeader: some View {
        VStack(spacing: VitaSpacing.small) {
            if !steps.isEmpty {
                Text("Schritt \(safeStep + 1) von \(steps.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("cooking.stepCounter")
            }
            SwiftUI.ProgressView(value: Double(steps.isEmpty ? 0 : safeStep + 1), total: Double(max(steps.count, 1)))
                .tint(.white)
                .animation(.snappy, value: safeStep)
                .accessibilityHidden(true)
        }
    }

    /// Der aktuelle Schritt groß und gut lesbar, damit er aus der Entfernung erkennbar ist.
    var stepCard: some View {
        Text(sortedSteps[safeStep].instruction)
            .font(.system(.largeTitle, design: .rounded, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .id(safeStep)
            .transition(.asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .opacity
            ))
            .padding(.vertical, VitaSpacing.large)
            .accessibilityIdentifier("cooking.step")
    }

    @ViewBuilder
    var timerSection: some View {
        if let timerEndDate {
            VStack(spacing: VitaSpacing.medium) {
                Label("Timer läuft", systemImage: "timer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                CookingTimerText(end: timerEndDate)
                Button(role: .destructive) { stopTimer() } label: {
                    Label("Timer stoppen", systemImage: "stop.fill")
                        .frame(minHeight: 32)
                }
                .buttonStyle(.bordered)
                .tint(.red)
            }
            .frame(maxWidth: .infinity)
        } else if currentStepDuration > 0 {
            Button { startTimer(seconds: currentStepDuration) } label: {
                Label("Timer \(currentStepDuration / 60) Min. starten", systemImage: "timer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityIdentifier("cooking.startTimer")
        } else {
            Button { customTimerSheetPresented = true } label: {
                Label("Eigenen Timer stellen", systemImage: "timer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityIdentifier("cooking.customTimer")
        }
    }

    /// Zurück und Weiter/Fertig, groß und unten erreichbar.
    var navigationButtons: some View {
        HStack(spacing: VitaSpacing.medium) {
            Button {
                withAnimation(.snappy) { currentStep = max(0, safeStep - 1) }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.title3.weight(.semibold))
                    .frame(width: min(navigationButtonHeight, 80), height: min(navigationButtonHeight, 80))
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .disabled(steps.isEmpty || safeStep == 0)
            .accessibilityLabel("Vorheriger Schritt")
            .accessibilityIdentifier("cooking.previous")

            Button {
                if steps.isEmpty || isLastStep {
                    completionSheetPresented = true
                } else {
                    withAnimation(.snappy) { currentStep = safeStep + 1 }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } label: {
                HStack(spacing: VitaSpacing.small) {
                    if steps.isEmpty || isLastStep {
                        Image(systemName: "checkmark")
                        Text("Fertig")
                    } else {
                        Text("Weiter")
                        Image(systemName: "chevron.right")
                    }
                }
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: min(navigationButtonHeight, 80))
            }
            .buttonStyle(.glassProminent)
            .tint(accentColor)
            .foregroundStyle(accentColor.vitaOnColor)
            .accessibilityIdentifier("cooking.next")
        }
        .padding(.horizontal, VitaSpacing.page)
        .padding(.bottom, VitaSpacing.small)
    }

    /// Gescannte Produkte und Zutaten zum Abhaken, eingeklappt.
    var helpersSection: some View {
        DisclosureGroup(isExpanded: $helpersExpanded) {
            VStack(spacing: VitaSpacing.large) {
                HStack {
                    Button { scannerPresented = true } label: {
                        Label("Produkt scannen", systemImage: "barcode.viewfinder")
                    }
                    .buttonStyle(.vitaProminent(tint: accentColor))
                    Spacer()
                    Text("\(scannedProducts.count) erfasst")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if !scannedProducts.isEmpty { scannedProductsList }
                if !ingredients.isEmpty { ingredientChecklist }
            }
            .padding(.top, VitaSpacing.medium)
        } label: {
            Label("Zutaten und Scanner", systemImage: "list.bullet.clipboard")
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .tint(accentColor.vitaReadable)
        .vitaCard()
    }

    private var scannedProductsList: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.small) {
            Text("Verwendete Produkte").font(.subheadline.weight(.semibold))
            ForEach($scannedProducts) { $product in
                HStack(spacing: VitaSpacing.small) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(product.food.name).font(.subheadline.weight(.semibold))
                        if ingredients.isEmpty {
                            Text("Keine Rezeptzutaten vorhanden")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Picker("Rezeptzutat", selection: $product.matchedIngredient) {
                                Text("Nicht zugeordnet").tag("")
                                ForEach(ingredients.sorted { $0.position < $1.position }) { ingredient in
                                    Text(ingredient.name).tag(ingredient.name)
                                }
                            }
                            .font(.caption)
                            .tint(product.matchedIngredient.isEmpty ? .orange : .secondary)
                        }
                    }
                    Spacer()
                    TextField("Menge", text: $product.amountText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 58)
                    Text(product.unit).foregroundStyle(.secondary)
                    if product.isLogged {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(accentColor)
                            .accessibilityLabel("Eingetragen")
                    }
                }
                .disabled(product.isLogged)
            }
            Button("Alle als gegessen eintragen") { saveScannedProducts() }
                .buttonStyle(.bordered)
                .disabled(scannedProducts.allSatisfy(\.isLogged))
        }
        .padding(VitaSpacing.medium)
        .background(VitaPalette.background, in: RoundedRectangle(cornerRadius: VitaMetrics.innerRadius, style: .continuous))
    }

    private var ingredientChecklist: some View {
        VStack(alignment: .leading, spacing: VitaSpacing.xxSmall) {
            HStack {
                Text("Zutaten").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(checkedIngredientIDs.count)/\(ingredients.count)")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            ForEach(ingredients.sorted { $0.position < $1.position }) { ingredient in
                let checked = checkedIngredientIDs.contains(ingredient.id)
                Button {
                    if checked {
                        checkedIngredientIDs.remove(ingredient.id)
                    } else {
                        checkedIngredientIDs.insert(ingredient.id)
                    }
                } label: {
                    HStack(spacing: VitaSpacing.medium) {
                        VitaCheckmark(isOn: checked, offStyle: AnyShapeStyle(Color.secondary.opacity(0.6)))
                            .font(.title3)
                        Text(
                            [ingredient.amount, ingredient.unit, ingredient.name]
                                .filter { !$0.isEmpty }
                                .joined(separator: " ")
                        )
                        .strikethrough(checked)
                        .foregroundStyle(checked ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(checked ? "Abgehakt" : "")
            }
        }
    }
}

/// Restzeit im Sekundentakt. Eigene Ansicht, damit nur dieser Text jede
/// Sekunde neu entsteht und nicht der ganze Kochmodus.
private struct CookingTimerText: View {
    let end: Date

    var body: some View {
        // Der Beginn liegt ganze Sekunden vor dem Ende: So stimmt jeder Schritt genau.
        TimelineView(.periodic(from: end.addingTimeInterval(-86400), by: 1)) { timeline in
            let seconds = max(0, Int(end.timeIntervalSince(timeline.date).rounded()))
            Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                .font(.system(.title, design: .rounded, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, VitaSpacing.xLarge)
                .padding(.vertical, VitaSpacing.small)
                .background(.white.opacity(0.16), in: Capsule())
                .contentTransition(.numericText(countsDown: true))
                .accessibilityLabel("Restzeit \(seconds / 60) Minuten \(seconds % 60) Sekunden")
        }
    }
}
