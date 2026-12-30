import AppKit
import Combine
import SwiftUI

/// The colours that Settings offers for highlights, the same as in Bamboo Files.
enum HighlightColour: String, CaseIterable, Identifiable {
    case accent, folder, bamboo, blue, purple, pink, red, orange, yellow, green, graphite
    var id: String { rawValue }
    @MainActor var title: String {
        switch self {
        case .accent: tr("Same as the system")
        case .folder: tr("Colour of folders")
        case .bamboo: tr("Bamboo")
        case .blue: tr("Blue")
        case .purple: tr("Purple")
        case .pink: tr("Pink")
        case .red: tr("Red")
        case .orange: tr("Orange")
        case .yellow: tr("Yellow")
        case .green: tr("Green")
        case .graphite: tr("Graphite")
        }
    }
    var color: NSColor {
        switch self {
        case .accent: .controlAccentColor
        case .folder: Self.ofFolders
        case .bamboo: NSColor(srgbRed: 0.36, green: 0.58, blue: 0.20, alpha: 1)     // the green of the icon of Bamboo Files
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .graphite: .systemGray
        }
    }
    /// The colour of folder icons in System Settings. There is no public way to ask for it, only this value.
    private static var ofFolders: NSColor {
        switch (UserDefaults.standard.string(forKey: "AppleIconAppearanceTintColor") ?? "").lowercased() {
        case "blue": .systemBlue
        case "purple": .systemPurple
        case "pink": .systemPink
        case "red": .systemRed
        case "orange": .systemOrange
        case "yellow": .systemYellow
        case "green": .systemGreen
        case "graphite", "gray", "grey": .systemGray
        default: .controlAccentColor
        }
    }
    /// A round sample for the menu, which shows pictures only.
    var sample: NSImage {
        let c = color
        return NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in c.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).fill(); return true }
    }
}

/// One colour for everything that is chosen, on or can be pressed.
@MainActor
final class Highlight: ObservableObject {
    static let shared = Highlight()
    @Published private(set) var color = NSColor.controlAccentColor
    var choice = HighlightColour.accent { didSet { refresh() } }

    private init() {
        // The system may get another colour while the app runs.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Highlight.shared.refresh() } }
        for n in ["AppleColorPreferencesChangedNotification", "AppleInterfaceThemeChangedNotification"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(n), object: nil, queue: .main) { _ in MainActor.assumeIsolated { Highlight.shared.refresh() } }
        }
    }
    private func refresh() { let c = choice.color; if c != color { color = c } }
    static var color: NSColor { shared.color }
}

private struct Highlighted: ViewModifier {
    @ObservedObject private var highlight = Highlight.shared
    func body(content: Content) -> some View { content.tint(Color(nsColor: highlight.color)) }
}
extension View {
    /// For the first view of every window, sheet and floating bar: they do not have it from one another.
    func highlighted() -> some View { modifier(Highlighted()) }
    /// For forms: a colour set for a whole view would also colour the words of menus and of common buttons, which the system leaves
    /// grey. What is on, moved or proposed there has `highlighted` of its own.
    func neutral() -> some View { tint(nil as Color?) }
}
