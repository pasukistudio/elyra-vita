import SwiftUI

struct NutritionValueField: View {
    let title: String
    @Binding var text: String
    let unit: String

    var body: some View {
        HStack {
            // Der Name hat Vorrang, damit z. B. „Gesättigte Fettsäuren“ nicht getrennt wird.
            Text(title)
                .foregroundStyle(.primary)
                .layoutPriority(1)
            Spacer(minLength: VitaSpacing.small)
            TextField("", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 56, maxWidth: 110)
                .accessibilityLabel(title)
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                    (note.object as? UITextField)?.selectAll(nil)
                }
            Text(unit)
                .foregroundStyle(.secondary)
        }
    }
}
