import SwiftUI

// MARK: - PasukiDatePickerSheet

/// Standardisiertes Sheet für eine einzelne Datumsauswahl.
///
/// Fachliche Regeln wie Monatsauswahl, erlaubte Datumsbereiche oder eine
/// spezielle Kalenderdarstellung bleiben beim aufrufenden Produkt.
public struct PasukiDatePickerSheet: View {

    // MARK: - Abhängigkeiten

    @Environment(\.dismiss) private var dismiss

    // MARK: - Eingaben

    @Binding public var selectedDate: Date
    public let title: String
    public let confirmationTitle: String
    public let dismissOnSelection: Bool
    /// Spätester wählbarer Tag; `nil` ohne Grenze.
    public let latestDate: Date?

    // MARK: - Initialisierung

    public init(
        selectedDate: Binding<Date>,
        title: String = "Select date",
        confirmationTitle: String = "Done",
        dismissOnSelection: Bool = true,
        latestDate: Date? = nil
    ) {
        self._selectedDate = selectedDate
        self.title = title
        self.confirmationTitle = confirmationTitle
        self.dismissOnSelection = dismissOnSelection
        self.latestDate = latestDate
    }

    // MARK: - Ansicht

    @ViewBuilder
    private var datePicker: some View {
        if let latestDate {
            DatePicker("", selection: $selectedDate, in: ...latestDate, displayedComponents: .date)
        } else {
            DatePicker("", selection: $selectedDate, displayedComponents: .date)
        }
    }

    public var body: some View {
        NavigationStack {
            datePicker
            .datePickerStyle(.graphical)
            .onChange(of: selectedDate) { _, _ in
                guard dismissOnSelection else { return }
                dismiss()
            }
            .navigationTitle(title)
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmationTitle) {
                        dismiss()
                    }
                }
            }
        }
    }
}
