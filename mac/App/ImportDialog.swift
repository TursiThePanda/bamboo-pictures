import AppKit
import SwiftUI

/// Asks where the pictures of a card go. What was chosen last is offered again.
@MainActor
final class ImportDialog: ObservableObject {
    let library: Library, card: Library.Source, pictures: [Import.File], videos: [Import.File]
    @Published var folder: String { didSet { look() } }
    @Published var folders = Import.Folders.day
    @Published var name = ""
    @Published var names = Import.Names.camera
    /// As it is typed: the parts in the language of the app, "[Date]_[Time]".
    @Published var pattern = ""
    /// "" = no second copy
    @Published var second = ""
    @Published var withVideos = true
    /// -1 = a new one, called `newAlbum`
    @Published var album = 0
    @Published var newAlbum = ""
    @Published private(set) var free: Int?
    private var sheet: NSWindow?
    private weak var over: NSWindow?

    init?(_ l: Library) {
        guard let c = l.card else { return nil }
        library = l; card = c
        let chosen = l.chosenFiles()
        pictures = chosen.filter { !$0.video }
        videos = chosen.filter(\.video)
        let d = UserDefaults.standard, home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures").path
        folder = d.string(forKey: "importFolder") ?? l.roots.first ?? home
        folders = Import.Folders(rawValue: d.string(forKey: "importFolders") ?? "") ?? .day
        names = Import.Names(rawValue: d.string(forKey: "importNames") ?? "") ?? .camera
        second = d.string(forKey: "importSecond") ?? ""
        pattern = Self.shown(d.string(forKey: "importPattern") ?? "{name}_{date}_{time}")
        look()
    }
    var files: [Import.File] { withVideos ? pictures + videos : pictures }
    var plan: Import { Import(source: card.path, folder: folder, folders: folders, name: name, names: names, pattern: Self.stored(pattern), second: second) }
    static func title(_ p: Import.Part) -> String {
        switch p { case .name: tr("Original Name"); case .date: tr("Date"); case .time: tr("Time"); case .number: tr("Photo Number"); case .counter: tr("Counter") }
    }
    static func shown(_ t: String) -> String { Import.Part.allCases.reduce(t) { $0.replacingOccurrences(of: "{\($1.rawValue)}", with: "[\(title($1))]") } }
    static func stored(_ t: String) -> String { Import.Part.allCases.reduce(t) { $0.replacingOccurrences(of: "[\(title($1))]", with: "{\($1.rawValue)}", options: .caseInsensitive) } }
    func add(_ p: Import.Part) { pattern += (pattern.isEmpty || "_- .".contains(pattern.last!) ? "" : "_") + "[\(Self.title(p))]" }
    /// Then the scan shows everything twice.
    var secondShown: Bool { !second.isEmpty && library.roots.contains { $0 == second || isUnder(second, $0) } }
    var bytes: Int { files.reduce(0) { $0 + $1.bytes } }
    var problem: String? { library.importProblem(plan, files) ?? (album == -1 && newAlbum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? tr("Type a name for the album.") : nil) }
    var example: String {
        guard let f = files.first ?? card.files.first else { return "" }
        return ((plan.place(f.taken) as NSString).appendingPathComponent(Import.stem(f, 0, plan.base(f, f.taken))) as NSString).abbreviatingWithTildeInPath
    }
    var joins: Bool { !library.roots.contains { $0 == folder || isUnder(folder, $0) } }
    private func look() { free = Import.free(folder) }

    func show(over w: NSWindow) {
        let host = NSHostingController(rootView: ImportView(model: self).neutral())
        host.sizingOptions = [.preferredContentSize]
        let s = NSWindow(contentViewController: host)
        s.styleMask = [.titled]
        over = w; sheet = s
        w.beginSheet(s) { _ in _ = self }
    }
    func close(_ go: Bool) {
        if go {
            guard problem == nil else { return }
            UserDefaults.standard.set(folder, forKey: "importFolder"); UserDefaults.standard.set(folders.rawValue, forKey: "importFolders")
            UserDefaults.standard.set(names.rawValue, forKey: "importNames"); UserDefaults.standard.set(Self.stored(pattern), forKey: "importPattern"); UserDefaults.standard.set(second, forKey: "importSecond")
        }
        if let s = sheet { over?.endSheet(s) }
        sheet = nil
        if go { library.startImport(plan, files, album: max(0, album), newAlbum: album == -1 ? newAlbum : "") }
    }
    func choose(second two: Bool = false) {
        guard let s = sheet else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.directoryURL = URL(fileURLWithPath: two && !second.isEmpty ? second : folder)
        p.prompt = tr("Choose")
        p.beginSheetModal(for: s) { [weak self] r in if r == .OK, let u = p.url { if two { self?.second = u.standardizedFileURL.path } else { self?.folder = u.standardizedFileURL.path } } }
    }
}

struct ImportView: View {
    @ObservedObject var model: ImportDialog
    private func hint(_ t: String) -> some View { Text(t).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
    private var amount: String {
        [model.pictures.isEmpty ? nil : trn("%n pictures", model.pictures.count), model.withVideos && !model.videos.isEmpty ? trn("%n videos", model.videos.count) : nil, Int64(model.bytes).formatted(.byteCount(style: .file))].compactMap { $0 }.joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tr("Import from %1", model.card.name)).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle).padding(.horizontal, 20).padding(.top, 18)
            Text(amount).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.top, 3)
            Form {
                Section {
                    LabeledContent(tr("Copy to")) { Button { model.choose() } label: { Text(verbatim: (model.folder as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).frame(maxWidth: 200) }.help(model.folder) }
                    Picker(tr("Folders"), selection: $model.folders) {
                        Text(tr("By day")).tag(Import.Folders.day); Text(tr("By month")).tag(Import.Folders.month); Text(tr("By day, with a name")).tag(Import.Folders.dayNamed)
                        Text(tr("One folder with a name")).tag(Import.Folders.named); Text(tr("No subfolder")).tag(Import.Folders.none)
                    }
                    if model.folders == .named || model.folders == .dayNamed { TextField(tr("Name"), text: $model.name) }
                    Picker(tr("File Names"), selection: $model.names) { Text(tr("As in the camera")).tag(Import.Names.camera); Text(tr("Date and time")).tag(Import.Names.date); Text(tr("Custom")).tag(Import.Names.custom) }
                    if model.names == .custom {
                        TextField(tr("Name"), text: $model.pattern)
                        HStack(spacing: 6) { Spacer(minLength: 0); ForEach(Import.Part.allCases, id: \.self) { p in Button(ImportDialog.title(p)) { model.add(p) } } }.controlSize(.small).lineLimit(1)
                    }
                } footer: { hint(tr("For example %1", model.example) + (model.joins ? "\n" + tr("The folder will be added to the library.") : "")) }
                Section {
                    LabeledContent(tr("Second Copy")) {
                        HStack(spacing: 6) {
                            Button { model.choose(second: true) } label: { Text(verbatim: model.second.isEmpty ? tr("Choose…") : (model.second as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).frame(maxWidth: 200) }.help(model.second)
                            if !model.second.isEmpty { Button { model.second = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help(tr("No second copy")).accessibilityLabel(tr("No second copy")) }
                        }
                    }
                } footer: { if model.plan.oneDisk || model.secondShown { hint([model.plan.oneDisk ? tr("Both folders are on the same disk.") : nil, model.secondShown ? tr("The second folder is in the library, which will show every picture twice.") : nil].compactMap { $0 }.joined(separator: "\n")) } }
                Section {
                    if !model.videos.isEmpty { Toggle(isOn: $model.withVideos) { HStack(spacing: 6) { Text(tr("Import videos")); Text(verbatim: "\(model.videos.count)").foregroundStyle(.secondary) } }.highlighted() }
                    Picker(tr("Add to Album"), selection: $model.album) { Text(tr("None")).tag(0); Text(tr("New Album…")).tag(-1); ForEach(model.library.albumTree.filter { !$0.smart }) { Text(verbatim: String(repeating: "  ", count: $0.depth) + $0.name).tag($0.album) } }
                    if model.album == -1 { TextField(tr("Name"), text: $model.newAlbum) }
                } footer: { hint(tr("Nothing on the card is changed.")) }
            }
            .formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true)
            if let p = model.problem { Text(p).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.bottom, 12) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { model.close(false) }.keyboardShortcut(.cancelAction)
                Button(tr("Import")) { model.close(true) }.keyboardShortcut(.defaultAction).disabled(model.problem != nil).highlighted()
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.bottom, 18)
        }
        .frame(width: 460)
    }
}

/// What came of an import. When all went well it is one word: talk of checks would only make people wonder what could have gone wrong.
/// The rest is told only when something is wrong, was left on the card or could not be checked.
struct ReportText {
    var title: String, lines: [String] = [], names: [String] = [], good: Bool, trouble: Bool

    init(_ r: Library.Report) {
        let o = r.outcome, n = o.done.count, damaged = r.count(.damaged)
        good = r.allSafe; trouble = r.trouble
        title = switch o.ended {
        case .stopped: tr("The import was stopped")
        case .gone: tr("The card was disconnected")
        case .full: tr("The disk is full")
        case .lost: tr("The disk with the copies was disconnected")
        case .finished: o.failed.isEmpty ? tr("Done") : trn("%n files were not imported", o.failed.count)
        }
        if good { return }
        if !o.at.isEmpty { lines.append((o.at as NSString).abbreviatingWithTildeInPath) }
        if n > 0, o.ended != .finished || !o.failed.isEmpty { lines.append(trn("%n files imported", n)) }
        if r.count(.opens) > 0 { lines.append(trn("%n files are of a kind whose content this Mac cannot check completely.", r.count(.opens))) }
        if r.count(.unknown) > 0 { lines.append(trn("The content of %n files could not be checked.", r.count(.unknown))) }
        if damaged > 0 { lines.append(trn("%n files are damaged on the card already. They were copied as they are:", damaged)); names += o.done.filter { $0.past.health == .damaged }.map(\.file.name) }
        if o.left > 0 { lines.append(trn("%n files are only on the card.", o.left)) }
        for f in o.failed { names.append(f.file.name + ": " + Self.why(f.why)) }
        if r.damagedBefore > 0 { lines.append(trn("%n files were imported before.", r.known)) }
        if r.damagedBefore > 0 { lines.append(trn("%n of them are damaged.", r.damagedBefore)) }
        if r.unchosen > 0 { lines.append(trn("%n files were not selected and stay on the card.", r.unchosen)) }
        if !r.foreign.isEmpty { lines.append(trn("%n files are of kinds that are not imported and stay on the card: %1", r.foreign.values.reduce(0, +), r.foreign.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(12).map { $0.key.uppercased() }.joined(separator: ", "))) }
        if r.skipped > 0 { lines.append(trn("%n folders on the card could not be read.", r.skipped)) }
    }
    static func why(_ p: Import.Problem) -> String {
        switch p {
        case .source: tr("it cannot be read from the card")
        case .unsteady: tr("the card gives different data each time")
        case .differs: tr("the copy does not match the original")
        case .full: tr("The disk is full")
        case .lost: tr("The disk with the copies was disconnected")
        case .disk(let t): t
        }
    }
}

@MainActor
final class ReportSheet {
    private let report: Library.Report
    private var sheet: NSWindow?
    init(_ r: Library.Report) { report = r }
    func show(over w: NSWindow) {
        let host = NSHostingController(rootView: ReportView(text: ReportText(report)) { [self] in if let s = sheet { w.endSheet(s) }; sheet = nil }.neutral())
        host.sizingOptions = [.preferredContentSize]
        let s = NSWindow(contentViewController: host)
        s.styleMask = [.titled]
        sheet = s
        w.beginSheet(s) { _ in _ = self }
    }
}
struct ReportView: View {
    let text: ReportText, close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label { Text(text.title).font(.system(size: 15, weight: .semibold)) } icon: { Image(systemName: text.good ? "checkmark.circle.fill" : text.trouble ? "exclamationmark.triangle.fill" : "info.circle.fill").foregroundStyle(text.good ? .green : text.trouble ? .orange : .secondary) }
            ForEach(text.lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            if !text.names.isEmpty {
                ScrollView { VStack(alignment: .leading, spacing: 4) { ForEach(Array(text.names.enumerated()), id: \.offset) { Text(verbatim: $0.element).textSelection(.enabled) } }.frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    .frame(height: min(180, Double(text.names.count) * 21 + 16)).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack { Spacer(); Button(tr("OK"), action: close).keyboardShortcut(.defaultAction).controlSize(.large).highlighted() }.padding(.top, 6)
        }
        .padding(20).frame(width: 440)
    }
}
