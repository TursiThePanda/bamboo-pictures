import AppKit
import SwiftUI

/// Asks what Resize, Convert or Export should make. What was chosen last is offered again.
@MainActor
final class MakingDialog: ObservableObject {
    enum Use: String, CaseIterable { case full, web, mail, own }
    let kind: Making.Kind, count: Int, first: Picture, hdr: Bool
    @Published var percent = 50.0
    @Published var encoding = Encoding()
    @Published var replace = false
    @Published var longest = 0          // 0: as it is
    @Published var own = 1920
    @Published var use = Use.full { didSet { apply() } }
    @Published var folder = ""
    private let run: (Making) -> Void
    private weak var over: NSWindow?
    private var sheet: NSWindow?

    init(_ kind: Making.Kind, _ pictures: [Picture], run: @escaping (Making) -> Void) {
        self.kind = kind; count = pictures.count; first = pictures[0]; self.run = run
        hdr = false
        let d = UserDefaults.standard
        percent = d.object(forKey: "resizePercent") as? Double ?? 50
        if let s = d.data(forKey: kind.rawValue + "Encoding"), let e = try? JSONDecoder().decode(Encoding.self, from: s) { encoding = e }
        longest = kind == .export ? d.integer(forKey: "exportLongest") : 0
        own = max(16, d.object(forKey: "exportOwn") as? Int ?? 1920)
        if kind == .export { use = Use(rawValue: d.string(forKey: "exportUse") ?? "") ?? .full; apply() }
        if kind == .convert, count == 1, encoding.format == Making.format(first) { encoding.format = encoding.format == .jpeg ? .heic : .jpeg }
    }
    private func apply() {
        switch use {
        case .full: encoding = Encoding(format: .jpeg, quality: 0.92); longest = 0
        case .web: encoding = Encoding(format: .jpeg, quality: 0.8, place: false, srgb: true); longest = 2560
        case .mail: encoding = Encoding(format: .jpeg, quality: 0.75, place: false, srgb: true); longest = 1600
        case .own: break
        }
    }
    var making: Making {
        var m = Making(kind: kind, encoding: encoding, replace: replace && kind != .export, folder: folder)
        switch kind {
        case .resize: m.size = .percent(min(400, max(1, percent)))
        case .export: m.size = longest == 0 ? .same : .longest(longest < 0 ? min(Making.largest, max(16, own)) : longest)
        case .convert: break
        }
        if kind == .resize { m.encoding = Encoding(quality: 0.92) }
        return m
    }
    func show(over w: NSWindow) {
        let host = NSHostingController(rootView: MakingView(model: self).neutral())
        host.sizingOptions = [.preferredContentSize]
        let s = NSWindow(contentViewController: host)
        s.styleMask = [.titled]
        over = w; sheet = s
        w.beginSheet(s) { _ in _ = self }      // lives as long as the sheet
    }
    func close(_ go: Bool) {
        if go {
            let d = UserDefaults.standard
            if kind == .resize { d.set(percent, forKey: "resizePercent") }
            if let e = try? JSONEncoder().encode(encoding) { d.set(e, forKey: kind.rawValue + "Encoding") }
            if kind == .export { d.set(longest, forKey: "exportLongest"); d.set(own, forKey: "exportOwn"); d.set(use.rawValue, forKey: "exportUse") }
        }
        if let s = sheet { over?.endSheet(s) }
        sheet = nil
        if go { run(making) }
    }
    func chooseFolder() {
        guard let s = sheet else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = tr("Choose")
        p.beginSheetModal(for: s) { [weak self] r in if r == .OK, let u = p.url { self?.folder = u.path } }
    }
}

struct MakingView: View {
    @ObservedObject var model: MakingDialog
    private var title: String {
        switch model.kind {
        case .resize: model.count == 1 ? tr("Resize %1", model.first.name) : trn("Resize %n pictures", model.count)
        case .convert: model.count == 1 ? tr("Convert %1", model.first.name) : trn("Convert %n pictures", model.count)
        case .export: model.count == 1 ? tr("Export %1", model.first.name) : trn("Export %n pictures", model.count)
        }
    }
    private var button: String { model.kind == .resize ? tr("Resize") : model.kind == .convert ? tr("Convert") : tr("Export") }
    /// A change by hand makes a preset one's own.
    private func own<T>(_ b: Binding<T>) -> Binding<T> { Binding(get: { b.wrappedValue }, set: { b.wrappedValue = $0; if model.kind == .export { let (e, l) = (model.encoding, model.longest); model.use = .own; model.encoding = e; model.longest = l } }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle).padding(.horizontal, 20).padding(.top, 18)
            Form {
                switch model.kind {
                case .resize: size
                case .convert: format; keep
                case .export: Section { Picker(tr("Purpose"), selection: $model.use) { Text(tr("Full size")).tag(MakingDialog.Use.full); Text(tr("Web")).tag(MakingDialog.Use.web); Text(tr("E-mail")).tag(MakingDialog.Use.mail); Text(tr("Custom Size")).tag(MakingDialog.Use.own) } }; format; keep
                }
                target
            }
            .formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(tr("Cancel")) { model.close(false) }.keyboardShortcut(.cancelAction)
                Button(button) { model.close(true) }.keyboardShortcut(.defaultAction).highlighted()
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.bottom, 18)
        }
        .frame(width: 440)
    }
    private func hint(_ t: String) -> some View { Text(t).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }

    private var size: some View {
        Section {
            Picker(tr("Size"), selection: Binding(get: { [25.0, 50, 75].contains(model.percent) ? model.percent : 0 }, set: { if $0 > 0 { model.percent = $0 } })) {
                Text(verbatim: "25 %").tag(25.0); Text(verbatim: "50 %").tag(50.0); Text(verbatim: "75 %").tag(75.0)
            }.pickerStyle(.segmented)
            LabeledContent(tr("% of the original")) { TextField("", value: $model.percent, format: .number.precision(.fractionLength(0...1))).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 80).multilineTextAlignment(.trailing) }
            if model.count == 1 {
                LabeledContent(tr("Result")) { Text(verbatim: "\(max(1, Int((Double(model.first.width) * model.percent / 100).rounded()))) × \(max(1, Int((Double(model.first.height) * model.percent / 100).rounded())))").monospacedDigit() }
            }
        } footer: { if model.percent > 100 { hint(tr("Over 100 % adds pixels, not detail.")) } }
    }
    private var format: some View {
        Section {
            Picker(tr("Format"), selection: own($model.encoding.format)) { ForEach(Encoding.Format.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) } }
            if model.encoding.format.lossy {
                LabeledContent(tr("Quality")) { HStack { Slider(value: own($model.encoding.quality), in: 0.3...1).labelsHidden().frame(width: 170).highlighted(); Text(verbatim: "\(Int((model.encoding.quality * 100).rounded())) %").monospacedDigit().frame(width: 46, alignment: .trailing) } }
            }
            if model.kind == .export {
                Picker(tr("Size"), selection: own($model.longest)) {
                    Text(tr("Original Size")).tag(0)
                    ForEach([3840, 2560, 1920, 1600, 1280], id: \.self) { Text(verbatim: "\($0) px").tag($0) }
                    Text(tr("Custom Size")).tag(-1)
                }
                if model.longest == -1 { LabeledContent(tr("Longer side in pixels")) { TextField("", value: $model.own, format: .number.grouping(.never)).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 80).multilineTextAlignment(.trailing) } }
            }
        } footer: { hint(about) }
    }
    private var about: String {
        switch model.encoding.format {
        case .jpeg: tr("Opens everywhere.")
        case .heic: tr("About half the size of JPEG. Apple devices and newer phones open it.")
        case .avif: tr("The smallest. Browsers and newer systems open it.")
        case .png: tr("Lossless, large for photos.")
        case .tiff: tr("Lossless, very large. For print and other editors.")
        }
    }
    private var keep: some View {
        Section {
            Toggle(tr("Keep date and camera info"), isOn: own($model.encoding.details)).highlighted()
            Toggle(tr("Keep location"), isOn: own($model.encoding.place)).highlighted()
        }
    }
    private var target: some View {
        Section {
            if model.kind == .export {
                LabeledContent(tr("Save")) {
                    Menu(model.folder.isEmpty ? tr("Same folder as the original") : (model.folder as NSString).lastPathComponent) { Button(tr("Same folder as the original")) { model.folder = "" }; Button(tr("Choose a Folder…")) { model.chooseFolder() } }.fixedSize()
                }
            } else {
                Picker(tr("Save"), selection: $model.replace) { Text(tr("As copies")).tag(false); Text(tr("Replace the originals")).tag(true) }
            }
        } footer: {
            if model.kind != .export { hint(model.replace ? tr("The originals go to the Trash.") : tr("Copies are saved beside the originals, which stay as they are.")) }
        }
    }
}

/// How far Resize, Convert and the others are.
struct WorkBar: View {
    @ObservedObject var library: Library
    private func text(_ w: Library.Work) -> String {
        let n = String(w.done), all = String(w.total)
        switch w.kind {
        case "turn": return tr("Rotating: %1 of %2", n, all)
        case "resize": return tr("Resizing: %1 of %2", n, all)
        case "convert": return tr("Converting: %1 of %2", n, all)
        case "export": return tr("Exporting: %1 of %2", n, all)
        default: return tr("Editing: %1 of %2", n, all)
        }
    }
    var body: some View {
        VStack(spacing: 8) { copying; working }
    }
    @ViewBuilder private var copying: some View {
        if let p = library.importing {
            HStack(spacing: 12) {
                ProgressView(value: Double(p.bytes), total: Double(max(1, p.ofBytes))).progressViewStyle(.circular).controlSize(.small)
                Text(p.files < p.of && p.bytes >= p.ofBytes ? tr("Checking the copies: %1 of %2", String(p.files), String(p.of)) : tr("Importing: %1 of %2", String(p.files), String(p.of))).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                RoundButton(symbol: "xmark", help: tr("Stop")) { library.stopImport() }
            }
            .padding(5).padding(.leading, 10).fixedSize()
            .glassEffect(.regular, in: Capsule())
        }
    }
    @ViewBuilder private var working: some View {
        if let w = library.work, w.total > 1 || w.kind != "turn" {
            HStack(spacing: 12) {
                ProgressView(value: Double(w.done), total: Double(max(1, w.total))).progressViewStyle(.circular).controlSize(.small)
                Text(text(w)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                RoundButton(symbol: "xmark", help: tr("Stop")) { library.stopWork() }
            }
            .padding(5).padding(.leading, 10).fixedSize()
            .glassEffect(.regular, in: Capsule())
        }
    }
}
