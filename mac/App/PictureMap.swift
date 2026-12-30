import Combine
import MapKit
import SwiftUI

/// The pictures of the library on a large map, over the whole window. The small pictures stay in the app; Apple learns only which part of the map is looked at.
final class PictureMap: NSView, MKMapViewDelegate {
    private let library: Library, thumbs: Thumbs
    let map = MKMapView()
    private var bars: [NSView] = [], bag: Set<AnyCancellable> = [], points: [(id: Int, x: Double, y: Double)] = []
    private var shown: [String: GroupPin] = [:], popover: NSPopover?
    private let model = MapModel()
    var open: ((Int) -> Void)?, close: (() -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    init(library: Library, thumbs: Thumbs, at c: CLLocationCoordinate2D) {
        self.library = library; self.thumbs = thumbs
        super.init(frame: .zero)
        map.delegate = self
        map.showsZoomControls = true; map.showsCompass = true; map.showsScale = true
        map.pointOfInterestFilter = .excludingAll
        map.region = MKCoordinateRegion(center: c, latitudinalMeters: 8000, longitudinalMeters: 8000)
        bars = [Floating(MapBack { [weak self] in self?.close?() }.highlighted()), Floating(MapTitle(model: model, library: library).highlighted())]
        ([map] + bars).forEach(addSubview)
        library.spotsChanged.throttle(for: .milliseconds(600), scheduler: RunLoop.main, latest: true).sink { [weak self] in self?.read() }.store(in: &bag)
        library.layoutChanged.throttle(for: .milliseconds(600), scheduler: RunLoop.main, latest: true).sink { [weak self] in self?.read(); self?.library.lookForPlaces() }.store(in: &bag)
        read()
        library.lookForPlaces()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Everything that is under it stays untouched while it is open.
    override func mouseDown(with e: NSEvent) {}
    override func rightMouseDown(with e: NSEvent) {}
    override func scrollWheel(with e: NSEvent) {}
    override func keyDown(with e: NSEvent) { if e.charactersIgnoringModifiers == "\u{1b}" { close?() } }
    override func cancelOperation(_ sender: Any?) { close?() }

    override func layout() {
        super.layout()
        map.frame = bounds
        let a = bars[0].fittingSize, b = bars[1].fittingSize, left = window?.styleMask.contains(.fullScreen) == true ? 16.0 : 92.0
        bars[0].frame = CGRect(x: left, y: 11, width: a.width, height: a.height)
        bars[1].frame = CGRect(x: ((bounds.width - b.width) / 2).rounded(), y: 11, width: b.width, height: b.height)
        group()
    }
    private func read() {
        points = library.placed
        if model.count != points.count { model.count = points.count; needsLayout = true }
        group()
    }
    func mapViewDidChangeVisibleRegion(_ m: MKMapView) { group() }

    private func group() {
        guard bounds.width > 0 else { return }
        let r = map.visibleMapRect, w = MKMapSize.world
        guard r.width > 0, r.width.isFinite else { return }
        let view = CGRect(x: r.minX / w.width, y: r.minY / w.height, width: r.width / w.width, height: r.height / w.height)
        let groups = SpotGroup.make(points, in: view, scale: bounds.width / view.width), keys = Set(groups.map(\.key))
        let gone = shown.filter { !keys.contains($0.key) }
        if !gone.isEmpty { map.removeAnnotations(Array(gone.values)); for k in gone.keys { shown[k] = nil } }
        let new = groups.filter { shown[$0.key] == nil }.map(GroupPin.init)
        for p in new { shown[p.group.key] = p }
        if !new.isEmpty { map.addAnnotations(new) }
    }
    func mapView(_ m: MKMapView, viewFor a: any MKAnnotation) -> MKAnnotationView? {
        guard let pin = a as? GroupPin else { return nil }
        let v = m.dequeueReusableAnnotationView(withIdentifier: "picture") as? GroupView ?? GroupView(annotation: pin, reuseIdentifier: "picture")
        v.annotation = pin
        v.show(pin.group, library.known(pin.group.ids[0]), thumbs)
        return v
    }
    func mapView(_ m: MKMapView, didSelect v: MKAnnotationView) {
        guard let pin = v.annotation as? GroupPin else { return }
        m.deselectAnnotation(pin, animated: false)
        pick(pin.group, v)
    }
    /// One picture opens. A group is parted by going nearer, and where that does not help its pictures are listed.
    func pick(_ g: SpotGroup, _ v: NSView?) {
        if g.ids.count == 1 { open?(g.ids[0]); return }
        guard g.tight || map.visibleMapRect.width / MKMapSize.world.width < 6e-6 else {
            let w = MKMapSize.world, members = Set(g.ids), all = points.filter { members.contains($0.id) }, x = all.map(\.x), y = all.map(\.y)
            let r = MKMapRect(x: x.min()! * w.width, y: y.min()! * w.height, width: max(g.width, 2e-7) * w.width, height: max(g.height, 2e-7) * w.height)
            map.setVisibleMapRect(r, edgePadding: NSEdgeInsets(top: 110, left: 90, bottom: 90, right: 90), animated: Motion.on)
            return
        }
        popover?.close()
        let p = NSPopover()
        p.behavior = .transient
        p.contentViewController = NSHostingController(rootView: MapPictures(pictures: g.ids.compactMap { library.known($0) }, thumbs: thumbs) { [weak self] id in p.close(); self?.open?(id) }.highlighted())
        popover = p
        if let v { p.show(relativeTo: v.bounds, of: v, preferredEdge: .maxY) }
    }
    #if TESTING
    var groups: [SpotGroup] { shown.values.map(\.group).sorted { $0.ids.count > $1.ids.count } }
    var listed: Bool { popover?.isShown == true }
    #endif
}

private final class MapModel: ObservableObject { @Published var count = 0 }

private final class GroupPin: NSObject, MKAnnotation {
    let group: SpotGroup, coordinate: CLLocationCoordinate2D
    init(_ g: SpotGroup) { group = g; coordinate = MKMapPoint(x: g.x * MKMapSize.world.width, y: g.y * MKMapSize.world.height).coordinate }
}

private final class GroupView: MKAnnotationView {
    private let picture = CALayer(), badge = CATextLayer(), plate = CALayer()
    private var ticket: Thumbs.Ticket?, key = ""
    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 58, height: 58)
        wantsLayer = true
        collisionMode = .none; displayPriority = .required; canShowCallout = false
        let l = layer!
        l.masksToBounds = false
        plate.frame = bounds; plate.backgroundColor = .white; plate.cornerRadius = 9
        plate.shadowOpacity = 0.35; plate.shadowRadius = 4; plate.shadowOffset = CGSize(width: 0, height: -1)
        picture.frame = bounds.insetBy(dx: 2.5, dy: 2.5); picture.cornerRadius = 7; picture.masksToBounds = true
        picture.contentsGravity = .resizeAspectFill; picture.backgroundColor = NSColor.gray.cgColor; picture.minificationFilter = .trilinear
        badge.font = NSFont.systemFont(ofSize: 12, weight: .semibold); badge.fontSize = 12; badge.alignmentMode = .center; badge.foregroundColor = .white
        badge.backgroundColor = NSColor(white: 0.1, alpha: 0.85).cgColor; badge.cornerRadius = 9; badge.masksToBounds = true
        for s in [plate, picture, badge] { l.addSublayer(s) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func prepareForReuse() { super.prepareForReuse(); ticket?.cancel(); ticket = nil; picture.contents = nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); let s = window?.backingScaleFactor ?? 2; badge.contentsScale = s }
    func show(_ g: SpotGroup, _ p: Picture?, _ thumbs: Thumbs) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        let n = g.ids.count, text = n > 9999 ? "\(n / 1000)k" : "\(n)", w = max(18, (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width.rounded(.up) + 10)
        badge.isHidden = n < 2; badge.string = text
        badge.frame = CGRect(x: bounds.maxX - w + 7, y: bounds.maxY - 11, width: w, height: 18)
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(n > 1 ? trn("%n pictures", n) : p?.name ?? "")
        toolTip = n > 1 ? nil : p?.name
        ticket?.cancel(); picture.contents = nil
        guard let p else { return }
        if let i = thumbs.cached(p, 320) { picture.contents = i; return }
        ticket = thumbs.load(p, 320) { [weak self] i in CATransaction.begin(); CATransaction.setDisableActions(true); self?.picture.contents = i; CATransaction.commit() }
    }
    override func accessibilityPerformPress() -> Bool {
        guard let a = annotation, let m = sequence(first: superview, next: { $0?.superview }).lazy.compactMap({ $0 as? MKMapView }).first else { return false }
        m.selectAnnotation(a, animated: false); return true
    }
}

private struct MapBack: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 30).contentShape(Circle()) }
            .buttonStyle(.plain).help(tr("Close the Map")).accessibilityLabel(tr("Close the Map")).glassEffect(.regular, in: Circle())
    }
}
private struct MapTitle: View {
    @ObservedObject var model: MapModel
    @ObservedObject var library: Library
    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: tr("Map")).font(.system(size: 13, weight: .semibold))
            Text(verbatim: trn("%n pictures", model.count)).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            if library.placesToRead > 0 {
                ProgressView().controlSize(.small)
                Text(tr("Reading locations: %1 of %2", String(library.placesRead), String(library.placesToRead))).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.horizontal, 14).frame(height: 34).fixedSize().glassEffect(.regular, in: Capsule())
    }
}
/// The pictures of one spot.
private struct MapPictures: View {
    let pictures: [Picture], thumbs: Thumbs, open: (Int) -> Void
    private var columns: Int { min(4, max(1, pictures.count)) }
    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(92), spacing: 6), count: columns), spacing: 6) {
                ForEach(pictures, id: \.id) { p in
                    Button { open(p.id) } label: { MapThumb(picture: p, thumbs: thumbs) }.buttonStyle(.plain).help(p.name).accessibilityLabel(p.name)
                }
            }
            .padding(12)
        }
        .frame(width: Double(columns) * 98 + 18, height: min(420, Double((pictures.count + columns - 1) / columns) * 98 + 18)).scrollBounceBehavior(.basedOnSize)
    }
}
private struct MapThumb: View {
    let picture: Picture, thumbs: Thumbs
    @State private var image: CGImage?
    @State private var ticket: Thumbs.Ticket?
    var body: some View {
        Color.gray.opacity(0.25).frame(width: 92, height: 92)
            .overlay { if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
            .onAppear { if let i = thumbs.cached(picture, 320) { image = i } else { ticket = thumbs.load(picture, 320) { image = $0 } } }
            .onDisappear { ticket?.cancel() }
    }
}
