import MapKit
import SwiftUI

/// What is known of the open picture, at the right of it.
struct ViewerDetails: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var library: Library
    let close: () -> Void, go: (String) -> Void, large: (CLLocationCoordinate2D) -> Void
    @State private var facts = Facts()
    @State private var factsOf = ""

    struct Row { let title: String, text: String }
    private var known: Facts { factsOf == key ? facts : Facts() }       // never those of the picture before
    private var key: String { model.picture.map { "\($0.path)|\($0.modified)|\($0.edited)" } ?? "" }
    var rows: [Row] { Self.rows(model.picture, known) }
    static func rows(_ picture: Picture?, _ f: Facts) -> [Row] {
        guard let p = picture else { return [] }
        let size = Int64(p.bytes).formatted(.byteCount(style: .file))
        let edited = f.done.map { switch $0 { case .look: tr("light and colours"); case .crop: tr("crop"); case .turn: tr("rotation"); case .cover: tr("redactions") } }.joined(separator: ", ")
        return [(tr("Name"), p.name), (tr("Folder"), p.shownFolder), (p.takenFromFile ? tr("File date") : tr("Taken"), Grouping.dateTimeText(p.taken)),
                (tr("Size"), p.readable ? "\(p.width) × \(p.height), \(size)" : size), (tr("Kind"), p.kind.uppercased()), (tr("Length"), p.length > 0 ? p.lengthText : ""), (tr("Camera"), p.camera),
                (tr("Lens"), f.lens), (tr("Exposure"), f.exposure), (tr("Exposure Compensation"), f.correction), (tr("Flash"), f.flash ? tr("Fired") : ""), (tr("Colour Profile"), f.colours), (tr("Edited"), edited)]
            .filter { !$0.1.isEmpty }.map { Row(title: $0.0, text: $0.1) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(tr("Details")).font(.system(size: 16, weight: .semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help(tr("Close Details")).accessibilityLabel(tr("Close Details"))
            }
            .padding(.trailing, 14).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(rows, id: \.title) { r in
                        VStack(alignment: .leading, spacing: 3) {
                            title(r.title)
                            Text(verbatim: r.text).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    albums
                    if let place = known.place { PlaceMap(library: library, latitude: place.latitude, longitude: place.longitude, text: known.placeText, name: model.picture?.name ?? "", large: large).id(key) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 18).padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.leading, 20).padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
        .task(id: model.details ? key : "") {
            guard model.details, let p = model.picture, factsOf != key else { return }
            let mine = key, reader = library.reader
            try? await Task.sleep(for: .milliseconds(120))      // not for each picture that is only passed
            guard !Task.isCancelled else { return }
            let f = await withCheckedContinuation { c in DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: Facts.read(p, with: reader)) } }
            guard !Task.isCancelled, mine == key else { return }
            facts = f; factsOf = mine
        }
    }
    private func title(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(.secondary) }

    @ViewBuilder private var albums: some View {
        let mine = model.picture.map { library.albums(of: $0.id) } ?? []
        if !mine.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                title(tr("Albums"))
                ForEach(mine, id: \.id) { a in
                    Button { go("album:\(a.id)") } label: {
                        Label { Text(verbatim: a.name).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: a.rule != nil ? "sparkles.rectangle.stack" : "rectangle.stack").foregroundStyle(.tint) }
                            .font(.system(size: 13)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(tr("Show the album %1", a.name))
                }
            }
        }
    }
}

/// The map comes from Apple, who learns the place from what is asked for. So nothing is loaded before the user agreed to it once.
enum MapConsent {
    @MainActor static func ask(_ library: Library, in window: NSWindow?) {
        guard !library.settings.map else { return }
        let a = NSAlert()
        a.messageText = tr("Send the location to Apple?")
        a.informativeText = tr("The map comes from Apple. To show it, the app has to tell Apple which part of the map you look at, and so where the picture was taken. Your pictures are not sent, and you can turn the map off again in Settings > View.")
        a.addButton(withTitle: tr("Show the Map")); a.addButton(withTitle: tr("Cancel"))
        guard let window else { if a.runModal() == .alertFirstButtonReturn { library.setMap(true) }; return }
        a.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { library.setMap(true) } }
    }
}
/// The place where a picture was taken.
private struct PlaceMap: View {
    @ObservedObject var library: Library
    let latitude: Double, longitude: Double, text: String, name: String, large: (CLLocationCoordinate2D) -> Void
    private var spot: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    private var allowed: Bool { library.settings.map }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("Location")).font(.system(size: 12)).foregroundStyle(.secondary)
            Button(action: go) { Text(verbatim: text).font(.system(size: 13)).underline().contentShape(Rectangle()) }
                .buttonStyle(.plain).help(allowed ? tr("Open in Maps") : tr("Show on the Map"))
                .contextMenu { Button(tr("Copy")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) } }
            if allowed {
                Map(initialPosition: .region(MKCoordinateRegion(center: spot, latitudinalMeters: 3000, longitudinalMeters: 3000)), interactionModes: [.zoom, .pan]) { Marker("", coordinate: spot) }
                    .mapStyle(.standard).frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityLabel(tr("Map"))
                    .overlay(alignment: .topTrailing) {
                        Button { large(spot) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).contentShape(Circle()) }
                            .buttonStyle(.plain).glassEffect(.regular, in: Circle()).padding(7).help(tr("Show All Pictures on Map")).accessibilityLabel(tr("Show All Pictures on Map"))
                    }
            }
            Button(allowed ? tr("Open in Maps") : tr("Show on the Map"), action: go).controlSize(.large)
        }
        .neutral()
    }
    private func go() {
        guard allowed else { MapConsent.ask(library, in: NSApp.keyWindow ?? NSApp.mainWindow); return }
        let i = MKMapItem(location: CLLocation(latitude: latitude, longitude: longitude), address: nil)
        i.name = name
        i.openInMaps()
    }
}
