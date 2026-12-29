import AppKit

/// What a tile shows. Layers are used again for other pictures while scrolling.
@MainActor
final class Tile {
    let layer = StillLayer()
    var frame: CGRect { get { layer.frame } set { layer.frame = newValue } }
    private var bounds: CGRect { layer.bounds }
    private var isHidden: Bool { get { layer.isHidden } set { layer.isHidden = newValue } }
    enum Kind { case tile, line, strip }
    private(set) var index = -1
    private var shownKey = ""
    private var ticket: Thumbs.Ticket?
    private var failed = false
#if TESTING
    var drawn: Bool { art.contents != nil }
#endif
    private let art = StillLayer(), ring = StillLayer(), row = StillLayer()
    private var caption: CALayer?, nameText: CATextLayer?, folderText: CATextLayer?, star: CALayer?, pill: CALayer?, pillText: CATextLayer?, circle: CALayer?, checkmark: CALayer?, unreadable: CATextLayer?
    private var cells: [CATextLayer] = []

    struct Look { var kind: Kind; var radius: Double; var marked: Bool; var hot: Bool; var cursor: Bool; var current: Bool; var ghost: Bool; var scale: Double; var moment = 0; var copy = Library.CopyState.none }

    init() {
        art.masksToBounds = true
        art.contentsGravity = .resizeAspectFill
        art.minificationFilter = .trilinear
        [row, art, ring].forEach(layer.addSublayer)
        row.cornerRadius = 6
    }

    static func text(_ size: Double, _ weight: NSFont.Weight, _ cut: CATextLayerTruncationMode = .middle) -> CATextLayer {
        let t = StillText()
        t.font = NSFont.systemFont(ofSize: size, weight: weight)
        t.fontSize = size
        t.truncationMode = cut
        return t
    }
    static func symbol(_ name: String, _ size: Double, _ color: NSColor, _ scale: Double) -> CALayer {
        let l = StillLayer()
        let c = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold).applying(.init(paletteColors: [color]))
        if let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(c) {
            l.contents = i.layerContents(forContentsScale: scale)
            l.contentsScale = scale
            l.bounds.size = i.size
        }
        return l
    }

    func clear() { index = -1; shownKey = ""; ticket?.cancel(); ticket = nil; art.contents = nil; isHidden = true }

    func show(_ i: Int, _ p: Picture, frame f: CGRect, look: Look, thumbs: Thumbs) {
        index = i
        isHidden = false
        frame = f
        let line = look.kind == .line, tile = look.kind == .tile
        art.frame = line ? Self.linePicture(bounds) : bounds
        art.cornerRadius = tile ? look.radius : 4
        art.opacity = look.ghost ? 0 : look.kind == .strip && !look.current ? 0.72 : look.copy == .goes && look.kind != .strip ? 0.6 : 1
        row.frame = bounds
        row.isHidden = !line
        row.backgroundColor = look.marked ? NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor : look.hot ? NSColor.labelColor.withAlphaComponent(0.08).cgColor : nil

        // The tile is filled, so the picture has to be large enough on its shorter side too.
        let side = max(art.bounds.width, art.bounds.height * p.aspect, art.bounds.height, art.bounds.width / p.aspect) * look.scale
        load(p, Thumbs.step(side), thumbs)
        art.backgroundColor = art.contents == nil ? NSColor.labelColor.withAlphaComponent(0.09).cgColor : nil

        let edge = look.marked && !line || look.kind == .strip && look.current || look.cursor
        ring.isHidden = !edge || look.ghost
        ring.frame = look.kind == .strip ? bounds.insetBy(dx: -3, dy: -3) : bounds
        ring.cornerRadius = look.kind == .strip ? 6 : art.cornerRadius
        ring.borderWidth = look.cursor && !look.marked ? 2 : 3
        ring.borderColor = look.marked || look.kind == .strip ? NSColor.controlAccentColor.cgColor : NSColor.keyboardFocusIndicatorColor.cgColor

        let bad = tile && (failed || !p.readable) && !look.ghost
        if bad && unreadable == nil { unreadable = Self.text(12, .regular, .end); unreadable!.alignmentMode = .center; layer.addSublayer(unreadable!) }
        if let u = unreadable {
            u.isHidden = !bad
            u.string = tr("Cannot be read")
            u.foregroundColor = NSColor.secondaryLabelColor.cgColor
            u.contentsScale = look.scale
            u.frame = CGRect(x: 8, y: bounds.midY - 8, width: max(0, bounds.width - 16), height: 17)
        }

        let talks = tile && (look.hot || look.copy != .none) && !look.ghost && f.width > 70     // the folder is what tells copies apart
        if talks && caption == nil {
            let c = StillLayer(), n = Self.text(13, .semibold), d = Self.text(12, .regular)
            c.backgroundColor = CGColor(gray: 0.05, alpha: 0.76)
            c.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            n.foregroundColor = .white
            d.foregroundColor = CGColor(gray: 0.84, alpha: 1)
            c.addSublayer(n); c.addSublayer(d)
            layer.insertSublayer(c, below: ring)
            caption = c; nameText = n; folderText = d
        }
        caption?.isHidden = !talks
        if talks, let c = caption, let n = nameText, let d = folderText {
            let h = min(52, bounds.height)
            c.frame = CGRect(x: 0, y: bounds.height - h, width: bounds.width, height: h)
            c.cornerRadius = art.cornerRadius
            n.string = p.name; d.string = p.shownFolder
            n.contentsScale = look.scale; d.contentsScale = look.scale
            n.frame = CGRect(x: 10, y: 8, width: bounds.width - 20, height: 17)
            d.frame = CGRect(x: 10, y: 27, width: bounds.width - 20, height: 16)
        }

        let stays = look.copy == .stays && look.kind != .strip && !look.ghost && f.width > 70
        if stays && pill == nil {
            let l = StillLayer(), t = Self.text(12, .semibold, .end)
            l.cornerRadius = 11
            t.alignmentMode = .center
            t.foregroundColor = .white
            l.addSublayer(t)
            layer.addSublayer(l)
            pill = l; pillText = t
        }
        pill?.isHidden = !stays
        if stays, let l = pill, let t = pillText {
            let text = tr("Stays"), w = ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width) + 18
            t.string = text
            t.contentsScale = look.scale
            t.frame = CGRect(x: 0, y: 3, width: w, height: 16)
            l.backgroundColor = NSColor.controlAccentColor.cgColor
            l.frame = CGRect(x: line ? bounds.width - w - 40 : 8, y: line ? ((bounds.height - 22) / 2).rounded() : 8, width: w, height: 22)
        }

        let starred = p.starred && tile && !look.ghost && f.width > 70
        if starred && star == nil {
            star = Self.symbol("star.fill", 13, .white, look.scale)
            star!.shadowOpacity = 0.6; star!.shadowRadius = 2; star!.shadowOffset = .zero
            layer.addSublayer(star!)
        }
        star?.isHidden = !starred
        if let s = star { s.frame.origin = CGPoint(x: stays ? pill!.frame.maxX + 6 : 9, y: stays ? 11 : 9) }

        let choice = (look.hot || look.marked) && look.kind != .strip && !look.ghost && f.width > 50
        if choice && circle == nil {
            let c = StillLayer()
            c.cornerRadius = 12
            c.borderColor = .white
            let k = Self.symbol("checkmark", 11, .white, look.scale)
            c.addSublayer(k)
            layer.addSublayer(c)
            circle = c; checkmark = k
        }
        circle?.isHidden = !choice
        if choice, let c = circle, let k = checkmark {
            c.frame = circleFrame(line)
            c.backgroundColor = look.marked ? NSColor.controlAccentColor.cgColor : CGColor(gray: 0.05, alpha: 0.5)
            c.borderWidth = look.marked ? 0 : 1.5
            k.position = CGPoint(x: 12, y: 12)
            k.isHidden = !look.marked
        }

        if line && cells.isEmpty { cells = [Self.text(13, .semibold), Self.text(13, .regular), Self.text(13, .regular, .end)]; cells.forEach(layer.addSublayer) }
        for c in cells { c.isHidden = !line }
        if line {
            let room = max(0, bounds.width - art.frame.width - 18 - (look.copy == .none ? 40 : 110)), parts = [0.36, 0.36, 0.28]
            var x = art.frame.width + 18
            for (c, (text, part)) in zip(cells, zip([p.name, p.shownFolder, Grouping.dateTimeText(look.moment)], parts)) {
                c.string = text
                c.foregroundColor = (c === cells[0] ? NSColor.labelColor : NSColor.secondaryLabelColor).cgColor
                c.contentsScale = look.scale
                c.frame = CGRect(x: x, y: ((bounds.height - 18) / 2).rounded(), width: max(0, room * part - 14), height: 18)
                x += room * part
            }
        }
    }

    /// The picture in a row of the list.
    static func linePicture(_ r: CGRect) -> CGRect { CGRect(x: r.minX + 4, y: r.minY + 2, width: ((r.height - 4) * 10 / 7).rounded(), height: r.height - 4) }
    func circleFrame(_ line: Bool) -> CGRect { CGRect(x: bounds.width - 24 - 8, y: line ? ((bounds.height - 24) / 2).rounded() : 8, width: 24, height: 24) }

    private func load(_ p: Picture, _ pixels: Int, _ thumbs: Thumbs) {
        let key = "\(p.id)/\(p.modified)/\(pixels)"
        if key == shownKey { return }
        let samePicture = shownKey.hasPrefix("\(p.id)/\(p.modified)/")
        shownKey = key
        ticket?.cancel(); ticket = nil
        if !samePicture { art.contents = nil; failed = false }
        guard p.readable else { return }
        if let i = thumbs.cached(p, pixels) { put(i); return }
        // Until the right size comes: any other size in memory.
        if art.contents == nil { for other in [320, 640, 1280] where other != pixels { if let i = thumbs.cached(p, other) { put(i); break } } }
        ticket = thumbs.load(p, pixels) { [weak self] i in
            guard let self, self.shownKey == key else { return }
            if let i { self.put(i) } else { self.failed = true; self.onFailure?() }
        }
    }
    var onFailure: (() -> Void)?
    private func put(_ i: CGImage) { art.contents = i; art.backgroundColor = nil }
    var hasPicture: Bool { art.contents != nil }
}

final class StillLayer: CALayer { override func action(forKey event: String) -> CAAction? { NSNull() } }
final class StillText: CATextLayer { override func action(forKey event: String) -> CAAction? { NSNull() } }
