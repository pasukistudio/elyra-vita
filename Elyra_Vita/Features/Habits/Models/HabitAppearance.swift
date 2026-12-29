import SwiftUI
import UIKit

// Gehört zum iPhone und zur Uhr; die Ergänzung zu `Habit` steht in `Habit+Appearance.swift`.

// MARK: - Farbe

/// Farben zur Auswahl im Editor. Der Rohwert landet in `Habit.colorName` und
/// bleibt stabil, damit er später unverändert in eine Spalte beim Abgleich passt.
enum HabitColor: String, CaseIterable, Identifiable {
    case blue, cyan, teal, mint, green, yellow, orange, red
    case pink, purple, indigo, brown, gray, coral, olive, navy

    var id: Self {
        self
    }

    var color: Color {
        switch self {
        case .blue: .blue
        case .cyan: .cyan
        case .teal: .teal
        case .mint: .mint
        case .green: .green
        case .yellow: .yellow
        case .orange: .orange
        case .red: .red
        case .pink: .pink
        case .purple: .purple
        case .indigo: .indigo
        case .brown: .brown
        case .gray: .gray
        case .coral: Color(red: 0.9, green: 0.4, blue: 0.3)
        case .olive: Color(red: 0.4, green: 0.6, blue: 0.3)
        case .navy: Color(red: 0.2, green: 0.3, blue: 0.5)
        }
    }

    /// Name für VoiceOver.
    var title: String {
        switch self {
        case .blue: "Blau"
        case .cyan: "Cyan"
        case .teal: "Türkis"
        case .mint: "Mint"
        case .green: "Grün"
        case .yellow: "Gelb"
        case .orange: "Orange"
        case .red: "Rot"
        case .pink: "Pink"
        case .purple: "Lila"
        case .indigo: "Indigo"
        case .brown: "Braun"
        case .gray: "Grau"
        case .coral: "Koralle"
        case .olive: "Oliv"
        case .navy: "Marineblau"
        }
    }

    /// Ohne gespeicherte Farbe gilt Grün wie bisher.
    static func resolved(_ name: String) -> HabitColor {
        HabitColor(rawValue: name) ?? .green
    }
}

// MARK: - Symbol

enum HabitSymbols {
    /// Auswahl im Editor: SF-Symbol-Name und Name für VoiceOver.
    /// Die häufigsten zuerst, der Editor zeigt sie ohne Aufklappen.
    static let common: [(name: String, title: String)] = [
        ("star.fill", "Stern"), ("figure.walk", "Gehen"), ("figure.run", "Laufen"),
        ("bicycle", "Fahrrad"), ("figure.flexibility", "Dehnen"), ("dumbbell.fill", "Hantel"),
        ("carrot.fill", "Karotte"), ("drop.fill", "Tropfen"), ("bed.double.fill", "Bett"),
        ("alarm.fill", "Wecker"), ("book.fill", "Buch"), ("pencil", "Stift"),
        ("music.note", "Musik"), ("paintbrush.fill", "Pinsel"), ("phone.fill", "Telefon"),
        ("leaf.fill", "Blatt"), ("shower.fill", "Dusche"), ("heart.fill", "Herz"),
    ]

    static let all: [(name: String, title: String)] = common + [
        ("pencil.and.list.clipboard", "Klemmbrett"), ("books.vertical.fill", "Bücher"), ("graduationcap.fill", "Doktorhut"),
        ("brain.head.profile", "Kopf"), ("laptopcomputer", "Laptop"), ("figure.yoga", "Yoga"),
        ("figure.strengthtraining.traditional", "Krafttraining"), ("figure.hiking", "Wandern"), ("figure.pool.swim", "Schwimmen"),
        ("pills.fill", "Tabletten"), ("cross.case.fill", "Erste Hilfe"), ("moon.stars.fill", "Mond"),
        ("sun.max.fill", "Sonne"), ("fork.knife", "Besteck"), ("cup.and.saucer.fill", "Tasse"),
        ("wineglass.fill", "Weinglas"), ("cart.fill", "Einkaufswagen"), ("house.fill", "Haus"),
        ("washer.fill", "Waschmaschine"), ("trash.fill", "Mülleimer"), ("sparkles", "Funkeln"),
        ("pawprint.fill", "Pfote"), ("envelope.fill", "Brief"), ("person.2.fill", "Freunde"),
        ("teddybear.fill", "Teddy"), ("camera.fill", "Kamera"), ("gamecontroller.fill", "Spiel"),
        ("briefcase.fill", "Aktentasche"), ("creditcard.fill", "Karte"), ("banknote.fill", "Geldschein"),
        ("calendar", "Kalender"), ("clock.fill", "Uhr"), ("bell.fill", "Glocke"),
        ("flame.fill", "Flamme"),
    ]

    /// Nur Namen, die es auf diesem Gerät gibt. Ein unbekannter Name (z. B. aus
    /// einer neueren Version) fällt so auf das Symbol nach Tageszeit zurück.
    static func isAvailable(_ name: String) -> Bool {
        !name.isEmpty && UIImage(systemName: name) != nil
    }
}
