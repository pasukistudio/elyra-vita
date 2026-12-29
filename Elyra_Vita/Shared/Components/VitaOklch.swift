import Foundation

// MARK: - VitaOklch

/// Farbe in OKLCH (Helligkeit, Sättigung, Farbton) und die Regel, nach der aus
/// der gewählten Akzentfarbe die tiefe Karte, der helle Ring und die Linkfarbe
/// entstehen. Reine Rechnung ohne Oberfläche, damit sie sich testen lässt.
nonisolated struct VitaOklch: Equatable {
    var lightness: Double
    var chroma: Double
    /// Farbton in Grad, 0 ..< 360.
    var hue: Double

    init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness
        self.chroma = chroma
        self.hue = hue
    }

    init(hex: UInt32) {
        let rgb = Self.linearChannels(hex)
        let l = cbrt(0.4122214708 * rgb[0] + 0.5363325363 * rgb[1] + 0.0514459929 * rgb[2])
        let m = cbrt(0.2119034982 * rgb[0] + 0.6806995451 * rgb[1] + 0.1073969566 * rgb[2])
        let s = cbrt(0.0883024619 * rgb[0] + 0.2817188376 * rgb[1] + 0.6299787005 * rgb[2])
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        chroma = hypot(a, b)
        let degrees = atan2(b, a) * 180 / .pi
        hue = degrees < 0 ? degrees + 360 : degrees
    }

    /// Lineares sRGB; kann außerhalb von 0 bis 1 liegen.
    private var linear: [Double] {
        let a = chroma * cos(hue * .pi / 180)
        let b = chroma * sin(hue * .pi / 180)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        return [
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
        ]
    }

    /// Farbe in sRGB. Passt sie nicht hinein, sinkt die Sättigung in Schritten von 0,001.
    var hex: UInt32 {
        var color = self
        while color.chroma > 0, color.linear.contains(where: { $0 < -1e-6 || $0 > 1 + 1e-6 }) {
            color.chroma = max(0, color.chroma - 0.001)
        }
        return color.linear.reduce(0) { result, channel in
            let value = min(1, max(0, channel))
            let encoded = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
            return result << 8 | UInt32((encoded * 255).rounded())
        }
    }

    // MARK: - Akzentregel

    struct Palette: Equatable {
        /// Tiefe Karte im hellen und im dunklen Modus.
        let light: UInt32
        let dark: UInt32
        /// Ring, Balken und Feld der eingetragenen Mahlzeit auf dieser Karte.
        let ring: UInt32
    }

    /// Karte und Ring im gewählten Farbton. Der Standard (Petrol) hat feste
    /// Werte und läuft nie hier durch.
    static func accent(_ hex: UInt32, isPink: Bool = false) -> Palette {
        let base = redirected(hex, isPink: isPink)
        func step(_ lightness: Double, _ limit: Double) -> UInt32 {
            VitaOklch(lightness: lightness, chroma: min(base.chroma, limit), hue: base.hue).hex
        }
        return Palette(light: step(0.45, 0.14), dark: step(0.40, 0.11), ring: step(0.86, 0.08))
    }

    /// Rosa rückt von Rot weg, Gelb wird Bronze statt Oliv, fast Farbloses wird grau.
    static func redirected(_ hex: UInt32, isPink: Bool = false) -> VitaOklch {
        var color = VitaOklch(hex: hex)
        if isPink {
            color.hue = pinkHue
        } else if (80 ... 115).contains(color.hue) {
            color.hue = bronzeHue
        }
        if color.chroma < 0.03 { color.chroma = 0 }
        return color
    }

    private static let bronzeHue = 78.0
    private static let pinkHue = 358.0
    /// Rosa als volle Fläche, z. B. Farbkreis und gewählter Tag.
    static let pink = VitaOklch(lightness: 0.70, chroma: 0.2, hue: pinkHue).hex

    /// Links im selben Farbton wie die Karte, auf allen Gründen mindestens 4,5:1.
    static func link(
        _ hex: UInt32, isPink: Bool = false, onLight: [UInt32], onDark: [UInt32]
    ) -> (light: UInt32, dark: UInt32) {
        let base = redirected(hex, isPink: isPink)
        let start: (light: UInt32, dark: UInt32)
        if base.chroma == 0 {
            // Grau: kräftiger als Nebentext, sonst sieht ein Link nicht antippbar aus.
            start = (0x2E3335, 0xD1D1D1)
        } else if (15 ... 40).contains(base.hue) {
            // Rot: deutlich anders als das Rot fürs Löschen.
            let palette = accent(hex)
            start = (palette.light, palette.ring)
        } else if base.hue == bronzeHue {
            let chroma = min(base.chroma, 0.13)
            start = (
                VitaOklch(lightness: 0.55, chroma: chroma, hue: base.hue).hex,
                VitaOklch(lightness: min(base.lightness, 0.82), chroma: chroma, hue: base.hue).hex
            )
        } else {
            start = isPink ? (base.hex, base.hex) : (hex, hex)
        }
        return (
            readable(start.light, on: onLight, isDark: false),
            readable(start.dark, on: onDark, isDark: true)
        )
    }

    // MARK: - Kontrast

    /// Kontrast nach WCAG.
    static func contrast(_ first: UInt32, _ second: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            let rgb = linearChannels(hex)
            return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
        }
        let a = luminance(first)
        let b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Wie `vitaReadable`: in Schritten von 5 % abdunkeln oder aufhellen, bis
    /// die Farbe auf allen Gründen 4,5:1 erreicht.
    private static func readable(_ hex: UInt32, on backgrounds: [UInt32], isDark: Bool) -> UInt32 {
        let target = isDark ? 1.0 : 0.0
        let rgb = channels(hex)
        for step in 0 ... 20 {
            let amount = Double(step) * 0.05
            let candidate = rgb.reduce(UInt32(0)) { result, value in
                result << 8 | UInt32(((value + (target - value) * amount) * 255).rounded())
            }
            if backgrounds.allSatisfy({ contrast(candidate, $0) >= 4.5 }) { return candidate }
        }
        return isDark ? 0xFFFFFF : 0x000000
    }

    private static func channels(_ hex: UInt32) -> [Double] {
        [hex >> 16 & 255, hex >> 8 & 255, hex & 255].map { Double($0) / 255 }
    }

    private static func linearChannels(_ hex: UInt32) -> [Double] {
        channels(hex).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
    }
}
