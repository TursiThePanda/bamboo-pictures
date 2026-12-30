import AppKit
import SwiftUI

/// The pages in docs/help, which build.sh copies into the app; Linux and Windows show the same ones (../../src/Help.cpp).
/// They hold headings, paragraphs and lists; bold, code and links inside of a line.
struct HelpPage: Identifiable, Hashable {
    enum Block: Hashable { case heading(String), text(String), item(String) }
    let id: String
    var title = "", blocks: [Block] = [], plain = ""

    init(_ id: String, _ text: String) {
        self.id = id
        // The pages name the keys of the other systems.
        plain = text.replacingOccurrences(of: "Ctrl+", with: "⌘").replacingOccurrences(of: "Strg+", with: "⌘").replacingOccurrences(of: "Ctrl", with: "⌘").replacingOccurrences(of: "Strg", with: "⌘")
        var paragraphs = 0
        for line in plain.split(separator: "\n").map(String.init) {
            if line.hasPrefix("# ") { title = String(line.dropFirst(2)) }
            else if line.hasPrefix("## ") { blocks.append(.heading(String(line.dropFirst(3)))) }
            else if line.hasPrefix("- ") { blocks.append(.item(String(line.dropFirst(2)))) }
            else { paragraphs += 1; if id != "README" || paragraphs == 1 { blocks.append(.text(line)) } }     // the next one is for readers in the repository
        }
        if id == "README" { title = tr("Contents") }
    }
    static func all(_ language: String = Words.shared.language) -> [HelpPage] {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Help") else { return [] }
        func read(_ id: String) -> HelpPage? {
            for f in [folder.appendingPathComponent(language), folder] { if let t = try? String(contentsOf: f.appendingPathComponent(id + ".md"), encoding: .utf8) { return HelpPage(id, t) } }
            return nil
        }
        guard let first = read("README") else { return [] }
        return [first] + first.blocks.compactMap { if case .item(let t) = $0, let a = t.range(of: "]("), let b = t.range(of: ".md)") { read(String(t[a.upperBound..<b.lowerBound])) } else { nil } }
    }
}

@MainActor
final class HelpBook: ObservableObject {
    let pages = HelpPage.all()
    @Published var page: String? = "README"
    @Published var search = ""
    var found: [HelpPage] {
        let words = search.split(separator: " ")
        return pages.filter { p in words.allSatisfy { p.plain.localizedStandardContains($0) } }
    }
}

@MainActor
final class HelpWindow {
    static let shared = HelpWindow()
    let book = HelpBook()
    private(set) var window: NSWindow?

    func show(_ page: String) {
        book.search = ""
        book.page = page
        if window == nil {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 820, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = tr("Bamboo Pictures Help")
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: HelpView(book: book).highlighted())
            w.setContentSize(CGSize(width: 820, height: 600))
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct HelpView: View {
    @ObservedObject var book: HelpBook
    var body: some View {
        NavigationSplitView {
            List(book.found, selection: $book.page) { Text($0.title).tag($0.id) }
                .searchable(text: $book.search, placement: .sidebar, prompt: Text(tr("Search Help")))
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            if let p = book.pages.first(where: { $0.id == book.page }) { page(p) }
        }
        .navigationTitle(tr("Bamboo Pictures Help"))
        .frame(minWidth: 560, minHeight: 360)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == nil, url.pathExtension == "md" else { return .systemAction }
            book.search = ""
            book.page = url.deletingPathExtension().lastPathComponent
            return .handled
        })
    }
    private func page(_ p: HelpPage) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(p.title).font(.largeTitle.bold()).padding(.bottom, 4)
                ForEach(Array(p.blocks.enumerated()), id: \.offset) { _, b in
                    switch b {
                    case .heading(let t): Text(t).font(.title2.bold()).padding(.top, 10)
                    case .text(let t): Text(inline(t))
                    case .item(let t): HStack(alignment: .firstTextBaseline, spacing: 8) { Text(verbatim: "•").foregroundStyle(.secondary); Text(inline(t)) }.padding(.leading, 4)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .frame(maxWidth: 640, alignment: .leading).padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(p.id)   // every page starts at its top
    }
    private func inline(_ t: String) -> AttributedString {
        (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
    }
}
