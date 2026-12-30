import AppKit
import SwiftUI

/// Settings > Storage: how much the app keeps on the disk, and how to get rid of it.
struct StorageSettings: View {
    @ObservedObject var library: Library
    let thumbs: Thumbs
    @State private var small: Int?
    @State private var data: Int?
    @State private var clearing = false
    @State private var ahead = ""
    @State private var pictures = 0

    var body: some View {
        Form {
            Section {
                LabeledContent(tr("Thumbnail cache")) {
                    HStack {
                        Text(verbatim: size(small)).foregroundStyle(.secondary).monospacedDigit()
                        Button(tr("Delete")) { clear() }.disabled(clearing || (small ?? 0) == 0).accessibilityLabel(tr("Delete the thumbnails"))
                    }
                }
                if !ahead.isEmpty { LabeledContent(tr("Preparing thumbnails")) { Text(verbatim: ahead).foregroundStyle(.secondary).monospacedDigit() } }
                LabeledContent(tr("Library database")) { Text(verbatim: size(data)).foregroundStyle(.secondary).monospacedDigit() }
            } footer: {
                note(tr("All of this is stored only on this Mac. Locations are sent to Apple only if you turn on the map. Deleted thumbnails are created again when they are needed."))
            }
            Section {
                Picker(tr("Maximum cache size"), selection: Binding(get: { Thumbs.allowed(library.settings.cache) }, set: { choose($0) })) {
                    ForEach(Thumbs.rooms, id: \.self) { Text(verbatim: size($0)).tag($0) }
                }
            } footer: {
                note((pictures == 0 ? "" : tr("For the best experience we recommend %2 (pictures in the library: %1).", number(pictures), size(Thumbs.advised(pictures))) + " ") + tr("1 GB holds about 10,000 thumbnails. When the cache is full, those not used for the longest time are removed. The smallest size is enough for browsing, but in a large library you will wait for thumbnails more often."))
            }
            Section {
                Button(tr("Remove Bamboo Pictures…")) { Removal.ask(library, in: NSApp.keyWindow) }
            } footer: {
                note(tr("Deletes what the app keeps on this Mac. If you only drag the app to the Trash, that stays here. Your pictures are not touched, and neither are the .bamboo files with the edits beside them."))
            }
        }
        .formStyle(.grouped).scrollDisabled(true)
        .task {
            var n = 0
            while !Task.isCancelled {
                let p = thumbs.progress, text = p.map { tr("%1 of %2", number($0.done), number($0.of)) } ?? ""
                if n % 5 == 0 && !text.isEmpty || n == 0 || text.isEmpty != ahead.isEmpty { await count() }
                if text != ahead { ahead = text }
                n += 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in Task { await count() } }
    }
    private func note(_ s: String) -> some View { Text(s).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading) }
    private func size(_ n: Int?) -> String { n.map { Int64($0).formatted(.byteCount(style: .file).locale(Locale(identifier: Words.shared.language))) } ?? "…" }
    private func number(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: Words.shared.language))) }
    private func count() async {
        let folder = library.data, thumbs = thumbs
        let (a, b) = await Task.detached(priority: .utility) { (thumbs.bytes, Leftovers.bytes(Leftovers.library(folder))) }.value
        small = a; data = b; pictures = library.present.count
    }
    private func choose(_ bytes: Int) {
        library.setCache(bytes / 1_000_000)
        let thumbs = thumbs
        Task { await Task.detached(priority: .userInitiated) { thumbs.setRoom(bytes) }.value; thumbs.prepare(library.present); await count() }
    }
    private func clear() {
        clearing = true
        let thumbs = thumbs
        Task { await Task.detached(priority: .userInitiated) { thumbs.clear() }.value; clearing = false; await count() }
    }
}

/// Removes the app with all it keeps, after a question.
@MainActor
enum Removal {
    private(set) static var wanted = false
#if TESTING
    static func now() { wanted = true; NSApp.terminate(nil) }
#endif
    static func alert(movable: Bool) -> NSAlert {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = tr("Remove Bamboo Pictures from this Mac?")
        a.informativeText = tr("The thumbnails and the settings are deleted. The library with your stars and albums goes to the Trash. Your pictures and the edits beside them stay where they are.") + "\n\n"
            + (movable ? tr("The app quits and goes to the Trash too.") : tr("The app quits. It cannot move itself to the Trash, so drag it there yourself."))
        a.addButton(withTitle: tr("Remove")).hasDestructiveAction = true
        a.addButton(withTitle: tr("Cancel"))
        // Return must not remove anything.
        a.buttons[0].keyEquivalent = ""; a.buttons[1].keyEquivalent = "\r"
        return a
    }
    static func ask(_ library: Library, in window: NSWindow?) {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").contains { $0.processIdentifier != getpid() }
        let busy = others ? tr("Another Bamboo Pictures is running. Quit it first.") : library.importing != nil || library.work != nil ? tr("Wait until the work with the pictures is done.") : nil
        if let busy {
            let a = NSAlert(); a.messageText = busy
            if let window { a.beginSheetModal(for: window) } else { a.runModal() }
            return
        }
        let a = alert(movable: FileManager.default.isDeletableFile(atPath: Bundle.main.bundlePath))
        let go: (NSApplication.ModalResponse) -> Void = { if $0 == .alertFirstButtonReturn { wanted = true; NSApp.terminate(nil) } }
        if let window { a.beginSheetModal(for: window, completionHandler: go) } else { go(a.runModal()) }
    }
    /// At the very end of the app, after its last settings were written.
    static func finish(_ library: Library, _ thumbs: Thumbs) {
        guard wanted, let id = Bundle.main.bundleIdentifier else { return }
        let plan = Leftovers.plan(data: library.data, thumbs: thumbs.folder, home: FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0], id: id)
        guard (try? Leftovers.remove(plan, id: id, after: getpid())) != nil else { return }
        try? FileManager.default.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil)
    }
}
