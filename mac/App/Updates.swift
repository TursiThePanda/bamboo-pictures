import AppKit
import Sparkle
import SwiftUI

/// New versions with Sparkle, as in Bamboo Files. The feed is a file of the newest release on GitHub. The feed and
/// the disk image have to carry the signature that belongs to the key in Info.plist, otherwise they are refused.
@MainActor
final class Updates: NSObject, ObservableObject, NSMenuItemValidation {
    static let shared = Updates()
    private var controller: SPUStandardUpdaterController?
    private var updater: SPUUpdater? { controller?.updater }
    @Published private(set) var ready = false
    @Published private(set) var last: Date?
    private var watch: [NSKeyValueObservation] = []
    /// False in a build without the key or the feed, which would only show an error of Sparkle.
    let configured: Bool = {
        func text(_ k: String) -> String { Bundle.main.object(forInfoDictionaryKey: k) as? String ?? "" }
        let key = text("SUPublicEDKey"), feed = text("SUFeedURL")
        return !key.isEmpty && !key.hasPrefix("@") && (feed.hasPrefix("https://") || feed.hasPrefix("http://127.0.0.1"))
    }()

    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"

    /// Not in tests: a library of its own means one.
    func start() {
        guard controller == nil, configured else { return }
        Self.freeOwnBundle()
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        controller = c
        watch = [
            c.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.ready = self?.updater?.canCheckForUpdates ?? false }
            },
            c.updater.observe(\.lastUpdateCheckDate, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.last = self?.updater?.lastUpdateCheckDate }
            },
        ]
    }
    @objc func check(_ sender: Any?) { controller?.checkForUpdates(sender) }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { ready }

    var automatic: Bool {
        get { updater?.automaticallyChecksForUpdates ?? false }
        set { objectWillChange.send(); updater?.automaticallyChecksForUpdates = newValue }
    }
    var quiet: Bool {
        get { updater?.automaticallyDownloadsUpdates ?? false }
        set { objectWillChange.send(); updater?.automaticallyDownloadsUpdates = newValue }
    }

    /// The app has no Developer ID. A copy that came through a browser or Homebrew carries a mark for which macOS stops the
    /// helper that puts the new version in place. Who runs the app has allowed it already, so the mark is taken off, and only
    /// from an installed copy.
    private static func freeOwnBundle() {
        let app = Bundle.main.bundleURL, name = "com.apple.quarantine", folder = app.deletingLastPathComponent().path
        guard folder == "/Applications" || folder == NSHomeDirectory() + "/Applications", getxattr(app.path, name, nil, 0, 0, XATTR_NOFOLLOW) >= 0 else { return }
        removexattr(app.path, name, XATTR_NOFOLLOW)
        for case let f as URL in FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) ?? .init() { removexattr(f.path, name, XATTR_NOFOLLOW) }
    }
}

struct UpdateSettings: View {
    @ObservedObject private var updates = Updates.shared
    var body: some View {
        Form {
            Section {
                Toggle(tr("Check for updates once a day"), isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 })).disabled(!updates.configured).highlighted()
                Toggle(tr("Download and install updates without asking"), isOn: Binding(get: { updates.quiet }, set: { updates.quiet = $0 })).disabled(!updates.automatic || !updates.configured).highlighted()
                LabeledContent(tr("Version %1", updates.version)) { Button(tr("Check Now")) { updates.check(nil) }.disabled(!updates.ready) }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(status)
                    Text(tr("The app then asks GitHub once a day which version is the newest. It sends nothing about you or your pictures."))
                }
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
        }
        .formStyle(.grouped).scrollDisabled(true)
    }
    private var status: String {
        guard updates.configured else { return tr("This build was made without the update key, so it cannot update itself.") }
        guard let date = updates.last else { return tr("Not checked yet. Updates come from the releases on GitHub and must carry the signature of Bamboo Pictures.") }
        return tr("Last checked %1. An update installs when you quit Bamboo Pictures, or at once if you choose so.", date.formatted(Date.RelativeFormatStyle(presentation: .named, locale: Locale(identifier: Words.shared.language))))
    }
}
