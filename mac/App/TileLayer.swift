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
    var pillOnPicture: Bool { pill.map { !$0.isHidden && art.frame.contains($0.frame) } ?? false }
    var markColour: CGColor? { ring.borderColor }
    var told: (path: String, room: Double, need: Double) { ((facts.count > 1 && !facts[1].isHidden ? facts[1].string as? String ?? "" : "").replacingOccurrences(of: "\u{200B}", with: ""), facts.count > 1 ? facts[1].frame.height : 0, facts.count > 1 ? max(Self.height(facts[1].string as? String ?? "", facts[1].frame.width), Self.height(facts[2].string as? String ?? "", facts[2].frame.width) - facts[2].frame.height + facts[1].frame.height) : 0) }
#endif
    private let art = StillLayer(), ring = StillLayer(), row = StillLayer()
    private var caption: CALayer?, nameText: CATextLayer?, folderText: CATextLayer?, star: CALayer?, pill: CALayer?, pillText: CATextLayer?, pillBox: CALayer?, pillTick: CALayer?, circle: CALayer?, checkmark: CALayer?, unreadable: CATextLayer?
    private var length: CALayer?, lengthText: CATextLayer?
    private weak var film: CALayer?
    private var cells: [CATextLayer] = [], facts: [CATextLayer] = []

    struct Look { var kind: Kind; var radius: Double; var marked: Bool; var hot: Bool; var cursor: Bool; var current: Bool; var ghost: Bool; var scale: Double; var moment = 0; var copy = Library.CopyState.none; var old = false }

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

    /// The video that plays here lies over its still picture.
    func hold(_ f: CALayer) { film = f; f.frame = art.frame; f.cornerRadius = art.cornerRadius; layer.insertSublayer(f, above: art) }
    func clear() { film?.removeFromSuperlayer(); index = -1; shownKey = ""; ticket?.cancel(); ticket = nil; art.contents = nil; isHidden = true }

    func show(_ i: Int, _ p: Picture, frame f: CGRect, look: Look, thumbs: Thumbs) {
        index = i
        isHidden = false
        frame = f
        let line = look.kind == .line, tile = look.kind == .tile
        art.frame = line ? Self.linePicture(bounds) : bounds
        art.cornerRadius = tile ? look.radius : 4
        art.opacity = look.ghost ? 0 : look.kind == .strip && !look.current ? 0.72 : look.copy == .goes ? 0.6 : look.old ? 0.35 : 1
        if let film { film.frame = art.frame; film.cornerRadius = art.cornerRadius }
        row.frame = bounds
        row.isHidden = !line
        row.backgroundColor = look.marked ? Highlight.color.withAlphaComponent(0.35).cgColor : look.hot ? NSColor.labelColor.withAlphaComponent(0.08).cgColor : nil

        // The tile is filled, so the picture has to be large enough on its shorter side too.
        let side = max(art.bounds.width, art.bounds.height * p.aspect, art.bounds.height, art.bounds.width / p.aspect) * look.scale
        load(p, Thumbs.step(side), thumbs)
        art.backgroundColor = art.contents == nil ? NSColor.labelColor.withAlphaComponent(0.09).cgColor : nil

        let edge = look.marked && !line || look.kind == .strip && look.current || look.cursor
        ring.isHidden = !edge || look.ghost
        ring.frame = look.kind == .strip ? bounds.insetBy(dx: -3, dy: -3) : bounds
        ring.cornerRadius = look.kind == .strip ? 6 : art.cornerRadius
        ring.borderWidth = look.cursor && !look.marked ? 2 : 3
        ring.borderColor = look.marked || look.kind == .strip ? Highlight.color.cgColor : Highlight.color.withAlphaComponent(0.6).cgColor

        let bad = tile && (failed || !p.readable) && !look.ghost
        if bad && unreadable == nil { unreadable = Self.text(12, .regular, .end); unreadable!.alignmentMode = .center; layer.addSublayer(unreadable!) }
        if let u = unreadable {
            u.isHidden = !bad
            u.string = tr("Cannot be read")
            u.foregroundColor = NSColor.secondaryLabelColor.cgColor
            u.contentsScale = look.scale
            u.frame = CGRect(x: 8, y: bounds.midY - 8, width: max(0, bounds.width - 16), height: 17)
        }

        let talks = tile && look.hot && !look.ghost && f.width > 70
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
            n.string = p.name; d.string = look.old ? tr("Already imported") : p.shownFolder
            n.contentsScale = look.scale; d.contentsScale = look.scale
            n.frame = CGRect(x: 10, y: 8, width: bounds.width - 20, height: 17)
            d.frame = CGRect(x: 10, y: 27, width: bounds.width - 20, height: 16)
        }

        let timed = p.length > 0 && !look.ghost && art.frame.width > 40
        if timed && length == nil {
            let l = StillLayer(), t = Self.text(11, .semibold, .end)
            l.backgroundColor = CGColor(gray: 0.05, alpha: 0.65)
            l.cornerRadius = 4
            t.alignmentMode = .center
            t.foregroundColor = .white
            l.addSublayer(t)
            layer.addSublayer(l)
            length = l; lengthText = t
        }
        length?.isHidden = !timed
        if timed, let l = length, let t = lengthText {
            let small = !tile, text = p.lengthText, font = NSFont.monospacedDigitSystemFont(ofSize: small ? 9 : 11, weight: .semibold), h = small ? 13.0 : 17.0
            let w = ceil((text as NSString).size(withAttributes: [.font: font]).width) + (small ? 6 : 10), e = small ? 2.0 : 7.0
            t.font = font; t.fontSize = font.pointSize; t.string = text; t.contentsScale = look.scale
            t.frame = CGRect(x: 0, y: small ? 1 : 1.5, width: w, height: h - 2)
            l.frame = CGRect(x: art.frame.maxX - w - e, y: art.frame.maxY - h - e - (talks ? min(52, bounds.height) : 0), width: w, height: h)
        }

        let stays = look.copy != .none && line && !look.ghost, on = look.copy == .stays
        if stays && pill == nil {
            let l = StillLayer(), t = Self.text(12, .semibold, .end)
            l.cornerRadius = 12
            l.borderColor = CGColor(gray: 1, alpha: 0.5)
            t.alignmentMode = .center
            t.foregroundColor = .white
            l.addSublayer(t)
            layer.addSublayer(l)
            pill = l; pillText = t
        }
        pill?.isHidden = !stays
        if stays, let l = pill, let t = pillText {
            let text = tr("Stays"), w = ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width) + 38
            t.string = text
            t.contentsScale = look.scale
            t.frame = CGRect(x: 26, y: 4, width: w - 34, height: 16)
            l.backgroundColor = on ? Highlight.color.cgColor : CGColor(gray: 0.05, alpha: 0.65)
            l.borderWidth = on ? 0 : 1
            if pillBox == nil {
                let b = StillLayer(), k = Self.symbol("checkmark", 9, .white, look.scale)
                b.cornerRadius = 4; b.borderWidth = 1.5; b.borderColor = .white; b.addSublayer(k); l.addSublayer(b)
                pillBox = b; pillTick = k
            }
            pillBox!.frame = CGRect(x: 7, y: 5, width: 14, height: 14)
            pillTick!.position = CGPoint(x: 7, y: 7)
            pillTick!.isHidden = !on
            l.frame = CGRect(x: art.frame.minX + 7, y: art.frame.minY + 7, width: w, height: 24)
        }

        let starred = p.starred && tile && !look.ghost && f.width > 70
        if starred && star == nil {
            star = Self.symbol("star.fill", 13, .white, look.scale)
            star!.shadowOpacity = 0.6; star!.shadowRadius = 2; star!.shadowOffset = .zero
            layer.addSublayer(star!)
        }
        star?.isHidden = !starred
        if let s = star { s.frame.origin = CGPoint(x: 9, y: 9) }

        let choice = (look.hot && look.copy == .none || look.marked) && look.kind != .strip && !look.ghost && f.width > 50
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
            c.backgroundColor = look.marked ? Highlight.color.cgColor : CGColor(gray: 0.05, alpha: 0.5)
            c.borderWidth = look.marked ? 0 : 1.5
            k.position = CGPoint(x: 12, y: 12)
            k.isHidden = !look.marked
        }

        if line && cells.isEmpty { cells = [Self.text(13, .semibold), Self.text(13, .regular), Self.text(13, .regular, .end)]; cells.forEach(layer.addSublayer) }
        for c in cells { c.isHidden = !line || look.copy != .none }
        showFacts(p, look, line && look.copy != .none)
        if line && look.copy == .none {
            let room = max(0, bounds.width - art.frame.width - 18 - 40), parts = [0.36, 0.36, 0.28]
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

    /// Of a copy: all that tells it from the others, nothing left out.
    private func showFacts(_ p: Picture, _ look: Look, _ on: Bool) {
        if on && facts.isEmpty {
            facts = [Self.text(13, .semibold), Self.text(12, .regular, .end), Self.text(12, .regular, .end)]
            facts[1].isWrapped = true; facts[2].isWrapped = true
            facts.forEach(layer.addSublayer)
        }
        for f in facts { f.isHidden = !on }
        guard on else { return }
        let x = art.frame.width + 18, room = max(0, bounds.width - x - 44), tall = min(48, Self.height(Self.breakable(p.path), room))
        let texts = [p.name, Self.breakable(p.path), ((p.readable ? ["\(p.width) × \(p.height)"] : []) + [Int64(p.bytes).formatted(.byteCount(style: .file)), tr("Date modified") + ": " + Grouping.dateTimeText(Grouping.wallClock(p.modified))]).joined(separator: "   ·   ")]
        let low = min(32, Self.height(texts[2], room))
        var y = ((bounds.height - (17 + 3 + tall + 3 + low)) / 2).rounded()
        for (n, h) in [17, tall, low].enumerated() {
            let f = facts[n]
            f.string = texts[n]
            f.foregroundColor = (n < 2 ? NSColor.labelColor : NSColor.secondaryLabelColor).cgColor
            f.contentsScale = look.scale
            f.frame = CGRect(x: x, y: y, width: room, height: h)
            y += h + 3
        }
    }
    /// A path has few places to break a line, so any letter may be one.
    static func breakable(_ s: String) -> String { s.map(String.init).joined(separator: "\u{200B}") }
    static func height(_ text: String, _ width: Double) -> Double {
        let s = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        return Double(CTFramesetterSuggestFrameSizeWithConstraints(s, CFRange(), nil, CGSize(width: max(1, width), height: 10_000), nil).height).rounded(.up) + 1
    }

    /// The picture in a row of the list.
    static func linePicture(_ r: CGRect) -> CGRect { CGRect(x: r.minX + 4, y: r.minY + 2, width: ((r.height - 4) * 10 / 7).rounded(), height: r.height - 4) }
    /// Where a click changes whether the copy stays, in the view.
    func onPill(_ p: CGPoint) -> Bool { pill.map { !$0.isHidden && $0.frame.insetBy(dx: -6, dy: -6).contains(CGPoint(x: p.x - frame.minX, y: p.y - frame.minY)) } ?? false }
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
