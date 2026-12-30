import Foundation

/// Where a picture was taken, as read from a file of this size and time.
struct Spot: Sendable, Equatable {
    var latitude = 0.0, longitude = 0.0, known = false      // not known: it was looked at and has none
    var bytes = 0, modified = 0

    /// The place on the map of the world as the maps of the net draw it (Mercator), 0 to 1 from the top left.
    var x: Double { (longitude + 180) / 360 }
    var y: Double { let s = sin(min(85, max(-85, latitude)) * .pi / 180); return min(1, max(0, 0.5 - log((1 + s) / (1 - s)) / (4 * .pi))) }

    /// As videos have it, ISO 6709: "+50.0875+014.4213+200.0/"
    static func iso(_ s: String) -> (Double, Double)? {
        guard let m = s.prefix(60).firstMatch(of: /^([+-]\d{1,2}(?:\.\d+)?)([+-]\d{1,3}(?:\.\d+)?)(?:[+\-\/]|$)/), let a = Double(m.1), let b = Double(m.2), abs(a) <= 90, abs(b) <= 180, a != 0 || b != 0 else { return nil }
        return (a, b)
    }
}

/// Pictures that would lie over each other on the map, shown as one with their count.
struct SpotGroup: Equatable, Sendable {
    var ids: [Int]              // the newest first, which is the one that is shown
    var x: Double, y: Double    // the middle of all of them
    var key: String             // the same while the group is the same
    var width: Double, height: Double

    /// `points`: the newest first. `view`: the part of the map that is seen. `scale`: points of the screen for the whole width of the world. `near`: in points of the screen.
    static func make(_ points: [(id: Int, x: Double, y: Double)], in view: CGRect, scale: Double, near: Double = 64) -> [SpotGroup] {
        // The grid belongs to the world, not to the view, so that groups stay when the map is moved.
        let level = min(28, max(0, floor(log2(max(1, scale / near))))), n = pow(2, level), room = view.insetBy(dx: -1 / n, dy: -1 / n)
        struct Cell: Hashable { let x: Int, y: Int }
        struct Sum { var ids: [Int] = [], x = 0.0, y = 0.0, low = CGPoint(x: 2, y: 2), high = CGPoint(x: -1, y: -1), cell: Cell }
        var cells: [Cell: Int] = [:], sums: [Sum] = []
        for p in points where room.contains(CGPoint(x: p.x, y: p.y)) {
            let c = Cell(x: Int(p.x * n), y: Int(p.y * n)), i: Int
            if let k = cells[c] { i = k } else { i = sums.count; cells[c] = i; sums.append(Sum(cell: c)) }
            sums[i].ids.append(p.id); sums[i].x += p.x; sums[i].y += p.y
            sums[i].low = CGPoint(x: min(sums[i].low.x, p.x), y: min(sums[i].low.y, p.y)); sums[i].high = CGPoint(x: max(sums[i].high.x, p.x), y: max(sums[i].high.y, p.y))
        }
        // Two beside each other whose middles are too near become one. The larger takes the smaller.
        let order = Dictionary(points.enumerated().map { ($1.id, $0) }) { a, _ in a }
        let ranks = sums.indices.sorted { (sums[$0].ids.count, -order[sums[$0].ids[0]]!) > (sums[$1].ids.count, -order[sums[$1].ids[0]]!) }
        var gone = Set<Int>()
        for i in ranks where !gone.contains(i) {
            let c = sums[i].cell
            for dx in -1...1 { for dy in -1...1 where dx != 0 || dy != 0 {
                guard let k = cells[Cell(x: c.x + dx, y: c.y + dy)], !gone.contains(k), k != i else { continue }
                let a = Double(sums[i].ids.count), b = Double(sums[k].ids.count)
                guard hypot(sums[i].x / a - sums[k].x / b, sums[i].y / a - sums[k].y / b) * scale < near * 0.85 else { continue }
                sums[i].ids += sums[k].ids; sums[i].x += sums[k].x; sums[i].y += sums[k].y
                sums[i].low = CGPoint(x: min(sums[i].low.x, sums[k].low.x), y: min(sums[i].low.y, sums[k].low.y)); sums[i].high = CGPoint(x: max(sums[i].high.x, sums[k].high.x), y: max(sums[i].high.y, sums[k].high.y))
                gone.insert(k)
            } }
            sums[i].ids.sort { order[$0]! < order[$1]! }
        }
        return ranks.filter { !gone.contains($0) }.map { i in
            let s = sums[i], n = Double(s.ids.count)
            return SpotGroup(ids: s.ids, x: s.x / n, y: s.y / n, key: "\(Int(level))/\(s.cell.x)/\(s.cell.y)/\(s.ids.count)/\(s.ids[0])", width: s.high.x - s.low.x, height: s.high.y - s.low.y)
        }
    }
    /// All of them were taken at one spot, some 20 m wide: to zoom in would not part them.
    var tight: Bool { max(width, height) < 5e-7 }
}

extension Library {
    /// The pictures of the library that have a place, the newest first.
    var placed: [(id: Int, x: Double, y: Double)] {
        all.indices.compactMap { i -> (Int, Spot)? in
            guard inRoots[i], !all[i].missing, let s = spot(all[i]), s.known else { return nil }
            return (i, s)
        }.sorted { (all[$0.0].taken, $0.0) > (all[$1.0].taken, $1.0) }.map { (all[$0.0].id, $0.1.x, $0.1.y) }
    }
    /// What is known of this very file.
    func spot(_ p: Picture) -> Spot? { spots[p.id].flatMap { $0.bytes == p.bytes && $0.modified == p.modified ? $0 : nil } }

    func stopPlaces() { placeStop?.stop(); placeStop = nil; if placesToRead != 0 { placesToRead = 0 } }

    /// Only while the map is looked at. Reads the files whose place is not known yet, each of them once.
    func lookForPlaces() {
        guard placeStop == nil else { return }
        let new = all.indices.filter { inRoots[$0] && !all[$0].missing && all[$0].id > 0 && spot(all[$0]) == nil }.map { all[$0] }.sorted { $0.taken > $1.taken }
        guard !new.isEmpty else { return }
        let stop = CopyStop(), reader = reader
        placeStop = stop
        placesRead = 0; placesToRead = new.count
        DispatchQueue.global(qos: .utility).async { [weak self] in
            for start in stride(from: 0, to: new.count, by: 48) {
                if stop.stopped { return }
                let part = Array(new[start..<min(new.count, start + 48)]), lock = NSLock()
                nonisolated(unsafe) var found: [Int: Spot] = [:]
                let queue = OperationQueue()
                queue.maxConcurrentOperationCount = 6
                for p in part { queue.addOperation {
                    guard !stop.stopped, let f = try? Facts.asked(p, with: reader) else { return }     // could not be asked: again the next time
                    let s = Spot(latitude: f.place?.latitude ?? 0, longitude: f.place?.longitude ?? 0, known: f.place != nil, bytes: p.bytes, modified: p.modified)
                    lock.withLock { found[p.id] = s }
                } }
                queue.waitUntilAllOperationsAreFinished()
                let last = start + 48 >= new.count, out = found
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.takeSpots(out, part.count, stop, last) } }
            }
        }
    }
    private func takeSpots(_ found: [Int: Spot], _ count: Int, _ stop: CopyStop, _ last: Bool) {
        let alive = found.filter { known($0.key) != nil }
        if !alive.isEmpty { try? store?.setSpots(alive) }       // not written down: read again the next time
        spots.merge(alive) { $1 }
        guard stop === placeStop else { return }
        placesRead += count
        if last { placeStop = nil; placesToRead = 0 }
        spotsChanged.send()
    }
}
