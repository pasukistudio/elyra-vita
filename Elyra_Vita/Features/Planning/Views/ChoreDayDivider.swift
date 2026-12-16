import SwiftUI

/// Kleine Zwischenzeile mit Balken: trennt „Heute dran“ von allem anderen.
struct ChoreDayDivider: View {
    let title: String
    var highlighted = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(highlighted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .fixedSize()
            Capsule()
                .fill(highlighted ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                .frame(height: 3)
        }
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
