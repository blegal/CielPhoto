import SwiftUI

enum Theme {
    static let bg = Color(red: 0.043, green: 0.063, blue: 0.125)
    static let panel = Color(red: 0.060, green: 0.085, blue: 0.160)
    static let card = Color.white.opacity(0.045)
    static let stroke = Color.white.opacity(0.09)
    static let moon = Color(red: 1.0, green: 0.84, blue: 0.45)
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.35)

    static func score(_ s: Int) -> Color {
        let (r, g, b) = scoreColor(Double(s))
        return Color(red: r, green: g, blue: b)
    }
}

enum Fmt {
    private static func make(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "fr_FR")
        d.dateFormat = f
        return d
    }
    private static let hm = make("HH:mm")
    private static let dayF = make("EEE d MMM")
    private static let dayHourF = make("EEE d MMM, HH 'h'")
    private static let hourF = make("H 'h'")

    static func time(_ d: Date?) -> String { d.map(hm.string) ?? "—" }
    static func day(_ d: Date) -> String { dayF.string(from: d) }
    static func dayHour(_ d: Date) -> String { dayHourF.string(from: d) }
    static func hour(_ d: Date) -> String { hourF.string(from: d) }

    /// « aujourd'hui », « demain » ou la date.
    static func relativeDay(_ d: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(d, inSameDayAs: now) { return "aujourd'hui" }
        if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(d, inSameDayAs: t) { return "demain" }
        return day(d)
    }

    static func compass(_ az: Double) -> String {
        let names = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSO", "SO", "OSO", "O", "ONO", "NO", "NNO"]
        return names[Int((az + 11.25).truncatingRemainder(dividingBy: 360) / 22.5) % 16]
    }
}

/// Carte d'information arrondie.
struct Card<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.stroke))
    }
}

struct SectionTitle: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(Theme.faint)
    }
}
