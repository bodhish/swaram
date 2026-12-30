import SwiftUI

enum Ink {
    static let paper = Color(red: 1, green: 0.979, blue: 0.94)
    static let main = Color(red: 0.055, green: 0.205, blue: 0.201)
    static let muted = Color(red: 0.31, green: 0.39, blue: 0.37)
    static let jade = Color(red: 0.04, green: 0.383, blue: 0.355)
    static let coral = Color(red: 0.94, green: 0.28, blue: 0.16)
    static let rust = Color(red: 0.71, green: 0.21, blue: 0.105)
    static let line = main.opacity(0.13)
    static let wash = jade.opacity(0.082)
}

/// The interface language can be changed independently of the recognizer.
enum Language: String {
    case english, malayalam
    static var preferred: Self { Locale.preferredLanguages.first?.hasPrefix("ml") == true ? .malayalam : .english }
    var locale: Locale { Locale(identifier: self == .malayalam ? "ml_IN" : "en_IN") }
    func callAsFunction(_ en: String, _ ml: String) -> String { self == .malayalam ? ml : en }
    func title(_ speech: Speech) -> String {
        if let title = speech.displayTitle { return title }
        let hour = Calendar.current.component(.hour, from: speech.date)
        switch hour {
        case 5..<12: return self("Morning speech", "രാവിലത്തെ പ്രസംഗം")
        case 12..<17: return self("Afternoon speech", "ഉച്ചതിരിഞ്ഞുള്ള പ്രസംഗം")
        case 17..<21: return self("Evening speech", "വൈകുന്നേരത്തെ പ്രസംഗം")
        default: return self("Night speech", "രാത്രിയിലെ പ്രസംഗം")
        }
    }

    func date(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(locale))
    }
}

private struct LanguageKey: EnvironmentKey {
    static let defaultValue: Language = .english
}

extension EnvironmentValues {
    var words: Language {
        get { self[LanguageKey.self] }
        set { self[LanguageKey.self] = newValue }
    }
}

extension TimeInterval {
    var clock: String {
        let seconds = max(0, Int(self))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

extension Font {
    static func display(_ size: Font.TextStyle) -> Font {
        .system(size, design: .serif, weight: .semibold)
    }
}

struct Mark: View {
    var body: some View {
        HStack(spacing: 3) {
            ForEach([10, 23, 32, 20, 9], id: \.self) { height in
                Capsule().frame(width: 4.2, height: CGFloat(height))
            }
        }.foregroundStyle(Ink.coral).accessibilityHidden(true)
    }
}

struct RoundSymbol: View {
    let name: String
    var body: some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 44, height: 44)
            .foregroundStyle(Ink.main)
            .background(Ink.paper.opacity(0.88), in: Circle())
            .overlay(Circle().strokeBorder(Ink.line))
            .contentShape(Circle())
            .accessibilityHidden(true)
    }
}

struct ActionStyle: ButtonStyle {
    var primary = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 20)
            .frame(minHeight: 56)
            .foregroundStyle(primary ? .white : Ink.main)
            .background(primary ? Ink.jade : Ink.wash, in: Capsule())
            .opacity(configuration.isPressed ? 0.73 : 1)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Ink.line).frame(height: 0.75) }
}

extension View {
    func page() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Ink.paper.ignoresSafeArea())
            .foregroundStyle(Ink.main)
            .tint(Ink.jade)
            .buttonStyle(.plain)
    }
}

extension Image {
    #if os(macOS)
    private static let landscape = Bundle.main.url(forResource: "Backwaters", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
    #endif
    static var swaramLandscape: Image {
        #if os(macOS)
        if let landscape { return Image(nsImage: landscape) }
        #endif
        return Image("Backwaters")
    }
}
