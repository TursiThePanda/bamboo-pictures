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
    private var watch: NSKeyValueObservation?

    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"

    /// Not in tests: a library of its own means one.
    func start() {
        guard controller == nil, let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty else { return }
        Self.freeOwnBundle()
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        controller = c
        watch = c.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.ready = self?.updater?.canCheckForUpdates ?? false }
        }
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
                LabeledContent(tr("Version %1", updates.version)) { Button(tr("Check Now")) { updates.check(nil) }.disabled(!updates.ready) }
                Toggle(tr("Look for new versions automatically"), isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 }))
                Toggle(tr("Install new versions without asking"), isOn: Binding(get: { updates.quiet }, set: { updates.quiet = $0 })).disabled(!updates.automatic)
            } footer: {
                Text(tr("The app then asks GitHub once a day which version is the newest. It sends nothing about you or your pictures."))
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
        }
        .formStyle(.grouped).scrollDisabled(true)
    }
}
