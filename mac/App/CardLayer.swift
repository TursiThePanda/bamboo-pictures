import AppKit

/// An album or a folder as a tile: its cover, below it the name and the number of pictures.
@MainActor
final class CardTile {
    let layer = StillLayer()
    private let art = StillLayer(), ring = StillLayer(), name = Tile.text(13, .semibold, .end), detail = Tile.text(12, .regular, .end)
    private var icon: CALayer?, blank: CALayer?, star: CALayer?, dark: Bool?, kind: Card.Kind?
    private var tint: NSColor?
    private var shownKey = "", ticket: Thumbs.Ticket?
#if TESTING
    var drawn: Bool { art.contents != nil }
#endif

    init() {
        art.masksToBounds = true
        art.cornerRadius = 9
        art.contentsGravity = .resizeAspectFill
        art.minificationFilter = .trilinear
        ring.cornerRadius = 9
        [art, name, detail, ring].forEach(layer.addSublayer)
    }
    func clear() { ticket?.cancel(); layer.removeFromSuperlayer() }

    static func symbol(_ kind: Card.Kind) -> String { switch kind { case .album: "rectangle.stack"; case .smart: "sparkles.rectangle.stack"; case .folder: "folder" } }

    func show(_ c: Card, frame f: CGRect, hot: Bool, target: Bool, cursor: Bool, scale: Double, thumbs: Thumbs) {
        layer.frame = f
        let picture = CGRect(x: 0, y: 0, width: f.width, height: f.height - CardLayout.text)
        art.frame = picture
        load(c.cover, max(picture.width, picture.height * (c.cover?.aspect ?? 1), picture.height, picture.width / (c.cover?.aspect ?? 1)) * scale, thumbs)
        art.backgroundColor = art.contents == nil ? NSColor.labelColor.withAlphaComponent(hot ? 0.13 : 0.08).cgColor : nil
        art.opacity = c.away ? 0.35 : 1
        name.opacity = c.away ? 0.6 : 1

        // Symbols are pictures of one colour, so they are made again when the look changes.
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if isDark != dark || kind != c.kind || tint != Highlight.color {
            [icon, blank, star].forEach { $0?.removeFromSuperlayer() }
            icon = c.kind == .album ? nil : Tile.symbol(Self.symbol(c.kind), 12, Highlight.color, scale)
            blank = Tile.symbol(Self.symbol(c.kind), 30, .tertiaryLabelColor, scale)
            star = Tile.symbol("star.fill", 13, .white, scale)
            star!.shadowOpacity = 0.6; star!.shadowRadius = 2; star!.shadowOffset = .zero
            [icon, blank, star].compactMap { $0 }.forEach(layer.addSublayer)
            dark = isDark
            tint = Highlight.color
            kind = c.kind
        }
        blank?.isHidden = art.contents != nil
        blank?.position = CGPoint(x: picture.midX.rounded(), y: picture.midY.rounded())
        star?.isHidden = !c.starred
        star?.frame.origin = CGPoint(x: 9, y: 9)

        ring.frame = picture
        ring.borderWidth = target ? 3 : cursor ? 2 : hot ? 1 : 0
        ring.borderColor = (target ? Highlight.color : cursor ? Highlight.color.withAlphaComponent(0.6) : NSColor.labelColor.withAlphaComponent(0.35)).cgColor
        ring.backgroundColor = target ? Highlight.color.withAlphaComponent(0.25).cgColor : nil

        var x = 2.0
        if let icon { icon.position = CGPoint(x: x + icon.bounds.width / 2, y: picture.maxY + 15); x += icon.bounds.width + 6 }
        name.string = c.name
        name.foregroundColor = NSColor.labelColor.cgColor
        name.frame = CGRect(x: x, y: picture.maxY + 6, width: max(0, f.width - x - 2), height: 18)
        detail.string = c.detail
        detail.foregroundColor = NSColor.secondaryLabelColor.cgColor
        detail.frame = CGRect(x: 2, y: picture.maxY + 24, width: f.width - 4, height: 17)
        name.contentsScale = scale; detail.contentsScale = scale
    }
    private func load(_ p: Picture?, _ side: Double, _ thumbs: Thumbs) {
        guard let p, p.readable else { ticket?.cancel(); shownKey = ""; art.contents = nil; return }
        let pixels = Thumbs.step(side), key = "\(p.id)/\(p.modified)/\(pixels)"
        guard key != shownKey else { return }
        if !shownKey.hasPrefix("\(p.id)/\(p.modified)/") { art.contents = nil }
        shownKey = key
        ticket?.cancel()
        if let i = thumbs.cached(p, pixels) { art.contents = i; return }
        ticket = thumbs.load(p, pixels) { [weak self] i in
            guard let self, self.shownKey == key, let i else { return }
            self.art.contents = i
            self.art.backgroundColor = nil
            self.blank?.isHidden = true
        }
    }
}
