import Foundation

/// Einladungslink zum Haushalt: https://pasukistudio.de/vita/join/?code=…
///
/// Der Code kommt vom Server (`create_invitation`): eine UUID ohne Bindestriche,
/// also 32 Hex-Zeichen in Kleinbuchstaben. Alles andere wird abgelehnt, bevor
/// es den Server erreicht; jeder falsche Versuch zählt dort als Fehlversuch.
///
/// Der Code ist ein Geheimnis: nie protokollieren, nie in Fehlermeldungen.
enum InvitationLink {
    static let host = "pasukistudio.de"
    static let path = "/vita/join/"
    static let codeLength = 32
    /// Längere Adressen sind nie echte Einladungen.
    static let maxURLLength = 200

    /// Der Link zum Teilen; nil bei einem ungültigen Code.
    static func url(for code: String) -> URL? {
        guard let code = normalizedCode(code) else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        components.queryItems = [URLQueryItem(name: "code", value: code)]
        return components.url
    }

    /// Text zum Teilen: Link und darunter der Code, falls der Link beim
    /// Empfänger nicht antippbar ist.
    static func shareText(for code: String) -> String? {
        guard let code = normalizedCode(code), let url = url(for: code) else { return nil }
        return """
        Komm in meinen Haushalt in Elyra Vita: \(url.absoluteString)

        Klappt der Link nicht? Dann in der App unter Haushalt diesen Code eingeben: \(code)
        (7 Tage gültig, einmal einlösbar)
        """
    }

    /// Der Code aus einem Einladungslink. Nur https, genau dieser Host und Pfad,
    /// genau ein Parameter `code`, kein Fragment, keine Anmeldedaten, kein Port.
    /// Fremde Links ergeben nil.
    static func code(from url: URL) -> String? {
        guard url.absoluteString.count <= maxURLLength,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == host,
              components.user == nil, components.password == nil, components.port == nil,
              components.path == path || components.path == String(path.dropLast()),
              components.fragment == nil,
              let items = components.queryItems, items.count == 1,
              let item = items.first, item.name == "code",
              let value = item.value
        else { return nil }
        return normalizedCode(value)
    }

    /// Eingabe im Feld „Einladungscode“: ein Code oder ein eingefügter Link.
    static func code(fromInput input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed).flatMap(code(from:))
        }
        return normalizedCode(trimmed)
    }

    /// Kleinbuchstaben, genau 32 Hex-Zeichen; sonst nil. Leerzeichen am Rand
    /// entfernt der Server ebenfalls, deshalb auch hier.
    static func normalizedCode(_ raw: String) -> String? {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard code.count == codeLength,
              code.unicodeScalars.allSatisfy({ ("0" ... "9").contains($0) || ("a" ... "f").contains($0) })
        else { return nil }
        return code
    }
}
