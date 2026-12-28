import SwiftUI

extension AddWaterView {
    var dailyLogCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VitaSectionHeader(title: "An diesem Tag getrunken")

            if entriesForSelectedDay.isEmpty {
                Text("Noch nichts eingetragen")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(entriesForSelectedDay) { entry in
                        HStack(spacing: 12) {
                            Image(systemName: "drop.fill")
                                .foregroundStyle(VitaTone.water.text)
                                .frame(width: 28)

                            Text(VitaFormat.water(entry.amount))
                                .font(.body.weight(.medium))

                            Spacer()

                            Text(entry.date, format: .dateTime.hour().minute())
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            Button {
                                entryToDelete = entry
                            } label: {
                                Image(systemName: "trash")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.red)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(
                                "\(VitaFormat.number(entry.amount)) Milliliter löschen"
                            )
                        }
                        .padding(.vertical, 9)

                        if entry.id != entriesForSelectedDay.last?.id {
                            Divider()
                                .padding(.leading, 40)
                        }
                    }
                }
            }
        }
        .vitaCard()
    }
}
