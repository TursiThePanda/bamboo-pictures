import AppKit
import AVFoundation
import SwiftUI

final class FilmLayer: AVPlayerLayer { override func action(forKey event: String) -> CAAction? { NSNull() } }

/// The video under the pointer plays in its tile, without sound and again and again. One at a time.
@MainActor
final class HoverFilm {
    private let player = AVPlayer(), layer = FilmLayer()
    private(set) var id = 0         // of the picture that plays or is about to
    private weak var tile: Tile?
    private var start: DispatchWorkItem?, ready: NSKeyValueObservation?, end: NSObjectProtocol?
    var playing: Bool { player.currentItem != nil && player.rate > 0 }
    var muted: Bool { player.isMuted }
    var shown: CGRect? { layer.superlayer == nil || layer.isHidden ? nil : layer.frame }

    init() {
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.preventsDisplaySleepDuringVideoPlayback = false
        layer.player = player
        layer.videoGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.isHidden = true
        // Until the first frame is there the still one stays, or the tile would go black.
        ready = layer.observe(\.isReadyForDisplay) { [weak self] _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { if let self { self.layer.isHidden = !self.layer.isReadyForDisplay } } } }
    }
    /// Called with what is under the pointer now, as often as the tiles change.
    func follow(_ p: Picture?, _ t: Tile?) {
        guard let p, let t, p.video, p.readable else { stop(); return }
        if p.id == id && t === tile { return }
        stop()
        id = p.id; tile = t
        let url = p.url, go = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.play(url) } }
        start = go
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: go)       // a pointer that only passes by starts nothing
    }
    private func play(_ url: URL) {
        guard let tile else { return }
        let item = AVPlayerItem(url: url)
        end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.player.seek(to: .zero) } }
        player.replaceCurrentItem(with: item)
        tile.hold(layer)
        player.play()
    }
    func stop() {
        guard id != 0 else { return }
        id = 0
        start?.cancel(); start = nil
        if let e = end { NotificationCenter.default.removeObserver(e); end = nil }
        player.pause()
        player.replaceCurrentItem(with: nil)     // closes the file, a card could not be ejected otherwise
        layer.isHidden = true
        layer.removeFromSuperlayer()
        tile = nil
    }
}

/// The video that is open in the viewer. The file is opened with the first play or move, so that going past many opens none.
@MainActor
final class FilmPlayer: ObservableObject {
    @Published private(set) var picture: Picture?
    @Published private(set) var playing = false
    @Published private(set) var time = 0.0
    @Published private(set) var length = 0.0
    @Published private(set) var failed = false
    @Published var muted = false { didSet { player.isMuted = muted } }      // stays for the next videos
    let layer = FilmLayer()
    private let player = AVPlayer()
    private var watches: [NSKeyValueObservation] = [], itemWatch: NSKeyValueObservation?, clock: Any?
    private var wanted: Double?, seeking = false, resume = false
    private(set) var scrubbing = false

    init() {
        layer.player = player
        layer.videoGravity = .resizeAspect
        layer.isHidden = true
        watches = [
            layer.observe(\.isReadyForDisplay) { [weak self] _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { if let self { self.layer.isHidden = !self.layer.isReadyForDisplay } } } },
            player.observe(\.timeControlStatus) { [weak self] _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { if let self { let on = self.player.timeControlStatus != .paused; if self.playing != on { self.playing = on } } } } },
        ]
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { if let self, !self.scrubbing, !self.seeking, self.player.currentItem != nil, t.isNumeric { self.time = min(self.length, max(0, t.seconds)) } }
        }
    }
    func show(_ p: Picture?) {
        close()
        picture = p.flatMap { $0.video && $0.readable ? $0 : nil }
        length = Double(picture?.length ?? 0) / 1000
    }
    func close() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemWatch = nil
        layer.isHidden = true
        layer.removeFromSuperlayer()
        wanted = nil; seeking = false; scrubbing = false; resume = false
        if picture != nil { picture = nil }
        playing = false; time = 0; length = 0; failed = false
    }
    private func open() {
        guard let p = picture, player.currentItem == nil else { return }
        let item = AVPlayerItem(url: p.url)
        itemWatch = item.observe(\.status) { [weak self] i, _ in
            let bad = i.status == .failed
            DispatchQueue.main.async { MainActor.assumeIsolated { if bad { self?.failed = true; self?.player.pause() } } }
        }
        player.isMuted = muted
        player.replaceCurrentItem(with: item)
    }
    func toggle() { player.timeControlStatus == .paused && !scrubbing ? play() : pause() }
    func play() {
        guard picture != nil, !failed else { return }
        open()
        if length > 0, time >= length - 0.05 { time = 0; go(0) }      // it ran to the end
        player.play()
    }
    func pause() { player.pause() }
    /// The bar is held: the picture follows it, and the sound waits.
    func scrub(_ on: Bool) {
        guard picture != nil, scrubbing != on else { return }
        if on { resume = player.timeControlStatus != .paused; open(); scrubbing = true; player.pause() } else { scrubbing = false; if resume, time < length - 0.05 { player.play() }; resume = false }
    }
    func go(_ t: Double) {
        guard picture != nil else { return }
        open()
        time = max(0, min(length, t))
        wanted = time
        chase()
    }
    /// The next place only when the last one is reached, else a fast hand would leave the picture standing.
    private func chase() {
        guard !seeking, let t = wanted, let item = player.currentItem else { return }
        wanted = nil; seeking = true
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, self.player.currentItem === item { self.seeking = false; self.chase() } } }
        }
    }
#if TESTING
    var real: Double { player.currentTime().seconds }
    var silent: Bool { player.isMuted }
    var opened: Bool { player.currentItem != nil }
#endif
}

/// Play, where it is, and the sound: the first part of the bar under a video. In a narrow window the times are left out.
struct FilmControls: View {
    static let long = 240.0, short = 90.0, least = 56.0        // the bar of the position
    @ObservedObject var film: FilmPlayer
    let tight: Bool
    var body: some View {
        HStack(spacing: tight ? 2 : 6) {
            RoundButton(symbol: film.playing ? "pause.fill" : "play.fill", help: film.playing ? tr("Pause") : tr("Play")) { film.toggle() }
            if !tight { Text(verbatim: Picture.time(film.time)).monospacedDigit().fixedSize().frame(minWidth: 30, alignment: .trailing) }
            Slider(value: Binding(get: { film.time }, set: { film.go($0) }), in: 0...max(0.1, film.length)) { film.scrub($0) }
                .controlSize(.small).labelsHidden().focusable(false).accessibilityLabel(tr("Position"))
                .frame(minWidth: tight ? Self.least : Self.short, idealWidth: Self.long, maxWidth: Self.long)
                .help(Picture.time(film.time) + " / " + Picture.time(film.length))
            if !tight { Text(verbatim: Picture.time(film.length)).monospacedDigit().foregroundStyle(.secondary).fixedSize().frame(minWidth: 30, alignment: .leading) }
            RoundButton(symbol: film.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", help: film.muted ? tr("Sound On") : tr("Sound Off")) { film.muted.toggle() }
        }
        .font(.system(size: 12))
    }
}

/// Which app opens the videos of the list.
@MainActor
enum FilmApps {
    /// Books, Audacity and WhatsApp also say that they open videos. Nobody looks for them here; "Another App…" still takes them.
    private static func plays(_ u: URL) -> Bool {
        let kind = Bundle(url: u)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String ?? ""
        return !["books", "music", "social-networking"].contains { kind == "public.app-category." + $0 }
    }
    /// All that say they can, without this one.
    static var all: [(id: String, name: String)] {
        var seen: Set<String> = [Bundle.main.bundleIdentifier ?? ""]
        return NSWorkspace.shared.urlsForApplications(toOpen: .mpeg4Movie).filter(plays).compactMap { u in
            guard let id = Bundle(url: u)?.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return (id, name(u))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    /// Those that open this file. The first one is the app from the settings, else the one that the system has for it.
    static func list(_ file: URL, chosen: String) -> [URL] {
        let me = Bundle.main.bundleIdentifier, first = place(chosen) ?? NSWorkspace.shared.urlForApplication(toOpen: file)
        var seen: Set<String> = [me ?? ""]
        func new(_ u: URL) -> Bool { Bundle(url: u)?.bundleIdentifier.map { seen.insert($0).inserted } ?? false }
        let top = first.map { new($0) ? [$0] : [] } ?? []
        return top + NSWorkspace.shared.urlsForApplications(toOpen: file).filter { plays($0) && new($0) }.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
    }
    /// Is the first of the list the usual one?
    static func usual(_ app: URL, _ file: URL, chosen: String) -> Bool { (place(chosen) ?? NSWorkspace.shared.urlForApplication(toOpen: file)).map { Bundle(url: $0)?.bundleIdentifier == Bundle(url: app)?.bundleIdentifier } ?? false }
    static func pick(_ done: @escaping @MainActor (URL) -> Void) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.prompt = tr("Choose")
        p.begin { r in if r == .OK, let u = p.url { done(u) } }
    }
    static func name(_ u: URL) -> String { let n = FileManager.default.displayName(atPath: u.path); return n.hasSuffix(".app") ? String(n.dropLast(4)) : n }
    static func place(_ id: String) -> URL? { id.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }
    static func open(_ file: URL, in app: URL, failed: @escaping @MainActor () -> Void) {
#if TESTING
        if let asked { asked(file, app); return }
#endif
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, e in if e != nil { DispatchQueue.main.async { MainActor.assumeIsolated { failed() } } } }
    }
#if TESTING
    static var asked: ((URL, URL) -> Void)?
#endif
}

struct FilmAppSetting: View {
    @ObservedObject var library: Library
    @State private var apps: [(id: String, name: String)] = []
    var body: some View {
        let now = library.settings.videoApp
        Picker(tr("Open videos in"), selection: Binding(get: { now }, set: { $0 == "?" ? choose() : library.setVideoApp($0) })) {
            Text(verbatim: "Bamboo Pictures").tag("")
            Divider()
            ForEach(apps, id: \.id) { Text(verbatim: $0.name).tag($0.id) }
            if !now.isEmpty, !apps.contains(where: { $0.id == now }) { Text(verbatim: FilmApps.place(now).map(FilmApps.name) ?? now).tag(now) }
            Divider()
            Text(tr("Another App…")).tag("?")
        }
        .onAppear { apps = FilmApps.all }
    }
    private func choose() { FilmApps.pick { u in if let id = Bundle(url: u)?.bundleIdentifier { library.setVideoApp(id == Bundle.main.bundleIdentifier ? "" : id) } } }
}
