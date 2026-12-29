import Foundation

/// Files with the same content, shown as the place "duplicates", or "duplicates:/path" for those that a folder has a part in.
extension Library {
    struct Copy { var sum: String, ids: [Int], stay: Set<Int> = []; var all: Bool { stay.count == ids.count } }      // the best one first; at least one stays
    enum CopyState { case none, stays, goes }

    var copiesShown: Bool { scope.hasPrefix("duplicates") }
    var copiesFolder: String { copiesShown ? String(scope.dropFirst(11)) : "" }
    func copyState(_ p: Picture) -> CopyState {
        guard copiesShown, let c = copyOf[p.id].map({ copies[$0] }) else { return .none }
        return c.stay.contains(p.id) ? .stays : .goes
    }

    /// Which pictures are the same file, from the sums that are known.
    func makeCopies() {
        copies = []; copyOf = [:]
        var same: [String: [Int]] = [:], n = 0      // positions in `all`
        for (id, s) in sums where !s.whole.isEmpty {
            guard let i = byId[id], inRoots[i], !all[i].missing, all[i].bytes == s.bytes, all[i].modified == s.modified else { continue }
            same[s.whole, default: []].append(i)
        }
        for (sum, at) in same where at.count > 1 {
            var c = Copy(sum: sum, ids: at.sorted { Copies.better(all[$0], all[$1]) }.map { all[$0].id })
            if let choice = choices[sum] {
                c.stay = choice.contains(0) ? Set(c.ids) : Set(c.ids).intersection(choice)
            }
            if c.stay.isEmpty { c.stay = [c.ids[0]] }
            for id in c.ids { copyOf[id] = copies.count }
            n += c.ids.count - c.stay.count
            copies.append(c)
        }
        if spare != n { spare = n }
    }

    /// Known ones that a folder has a part in. Folders where nobody wants to hear of them do not count.
    /// By "Include Subfolders".
    private func inside(_ p: Picture, _ folder: String) -> Bool { settings.subfolders ? isUnder(p.path, folder) : p.folder == folder }
    func copiesIn(_ folder: String) -> Int {
        copies.filter { c in
            c.ids.contains { id in
                let p = all[byId[id]!]
                return inside(p, folder) && !settings.quietCopies.contains { $0.hasPrefix("=") ? p.folder == $0.dropFirst() : isUnder(p.path, $0) }
            }
        }.reduce(0) { $0 + $1.ids.count - $1.stay.count }
    }
    /// Those that are proposed to go, of what is shown.
    private var spares: [Int] {
        guard copiesShown else { return [] }
        return shown.map { all[$0].id }.filter { id in
            guard let n = copyOf[id] else { return false }
            return !copies[n].stay.contains(id)
        }
    }
    func countCopies() {
        let s = spares, size = s.reduce(0) { $0 + all[byId[$1]!].bytes }
        if shownSpare != s.count { shownSpare = s.count }
        if spareBytes != size { spareBytes = size }
        let n = !film && scope.hasPrefix("folder:") && search.isEmpty && limits.active == 0 ? copiesIn(String(scope.dropFirst(7))) : 0
        let f = String(scope.dropFirst(7)), deep = n > 0 && settings.subfolders && all.indices.contains { inRoots[$0] && !all[$0].missing && isUnder(all[$0].path, f) && all[$0].folder != f }
        if folderCopiesDeep != deep { folderCopiesDeep = deep }
        if folderCopies != n { folderCopies = n }
    }
    var spareSize: String { Int64(spareBytes).formatted(.byteCount(style: .file).locale(Locale(identifier: Words.shared.language))) }

    func findCopies(_ folder: String = "") {
        set { $0.quietCopies.removeAll { $0 == folder || $0 == "=" + folder } }       // who looks for them wants to hear of them again
        search = ""
        filter = Filter()
        scope = folder.isEmpty ? "duplicates" : "duplicates:" + folder
    }
    /// Does not tell about them in the shown folder any more.
    func hideCopies() {
        guard scope.hasPrefix("folder:"), folderCopies > 0 else { return }
        let f = (folderCopiesDeep ? "" : "=") + scope.dropFirst(7)
        set { if !$0.quietCopies.contains(f) { $0.quietCopies.append(f) } }
        relayout()
    }

    func stopCopies() { copyStop?.stop(); copyStop = nil; if copySearch { copySearch = false } }

    /// Only while they are looked at. Reads files that share their size with another one, and each of them once.
    func lookForCopies() {
        guard copiesShown, copyStop == nil, !moving, renaming == nil else { return }
        let folder = copiesFolder
        let groups = Copies.toRead(all.indices.compactMap { i in
            let p = all[i]
            guard inRoots[i], !p.missing, !busy.contains(p.path) else { return nil }
            let s = sums[p.id].flatMap { $0.bytes == p.bytes && $0.modified == p.modified ? $0 : nil }
            return .init(id: p.id, path: p.path, bytes: p.bytes, modified: p.modified, wanted: folder.isEmpty || inside(p, folder), known: s ?? Sum())
        })
        guard !groups.isEmpty else { return }
        let stop = CopyStop(), states = Dictionary(uniqueKeysWithValues: groups.joined().map { ($0.id, ($0.bytes, $0.modified)) })
        copyStop = stop
        copiesRead = 0; copiesToRead = states.count
        copySearch = true
        let take: @Sendable ([Int: Sum], Bool) -> Void = { [weak self] part, last in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.takeSums(part, stop, last) } }
        }
        copyQueue.async {
            var found: [Int: Sum] = [:], sent = Date()
            func send(_ last: Bool) {
                take(found, last)
                found = [:]; sent = Date()
            }
            Copies.read(groups, stop: { stop.stopped }) { id, s in
                var s = s
                (s.bytes, s.modified) = states[id]!
                found[id] = s
                if Date().timeIntervalSince(sent) > 0.3 { send(false) }
            }
            send(true)
        }
    }
    private func takeSums(_ found: [Int: Sum], _ stop: CopyStop, _ last: Bool) {
        let alive = found.filter { byId[$0.key] != nil }
        if !alive.isEmpty { try? store?.setSums(alive) }        // not written down: read again the next time
        var changed = false
        for (id, s) in alive {
            if s.head.isEmpty { if sums.removeValue(forKey: id) != nil { changed = true } } else { if !s.whole.isEmpty { changed = true }; sums[id] = s }
        }
        guard stop === copyStop else { return }     // another search or none
        copiesRead += found.count
        if last { copyStop = nil; copySearch = false }
        if changed || last { refresh(); rebuildTrees() }
    }

    /// This one of the same files stays.
    func keepCopy(_ index: Int) { choose(index) { _, id in [id] } }
    /// None of them is proposed any more.
    func keepAllCopies(_ index: Int) { choose(index) { c, _ in Set(c.ids) } }
    /// Whether this one stays too. No: it is the last one, which cannot be taken away.
    func tickCopy(_ index: Int) -> Bool { choose(index) { c, id in c.stay.symmetricDifference([id]) } }
    @discardableResult private func choose(_ index: Int, _ which: (Copy, Int) -> Set<Int>) -> Bool {
        guard let p = picture(index), let c = copyOf[p.id].map({ copies[$0] }) else { return true }
        let stay = which(c, p.id), keep = stay.count == c.ids.count ? [0] : stay.sorted()
        if stay.isEmpty { return false }
        guard write({ try $0.setChoice(c.sum, keep) }) else { return true }
        choices[c.sum] = keep
        refresh()
        rebuildTrees()
        return true
    }

    /// All that are proposed and shown.
    func trashCopies() { removeCopies(Set(spares)) }
    func removeCopies(_ ids: Set<Int>) {
        var files: [Gone] = []
        for n in Set(ids.compactMap { copyOf[$0] }) {
            let c = copies[n]
            func path(_ id: Int) -> String { all[byId[id]!].path }
            // One always stays: the first that is ticked, or another one when those are what should go.
            let free = c.ids.filter { !ids.contains($0) && !busy.contains(path($0)) }
            let heir = free.first { c.stay.contains($0) } ?? free.first ?? c.ids.first { c.stay.contains($0) }!
            for id in c.ids where ids.contains(id) && id != heir { files.append(Gone(id: id, path: path(id), heir: heir, keep: path(heir))) }
        }
        guard !files.isEmpty else { return }
        stopCopies()
        remove(files, forever: false)
    }

    /// The star, albums and covers of those that went belong to the one that stays, and go back with them.
    func give(_ gone: inout [Gone], back: Bool) {
        var gifts: [Store.Given] = [], stars: Set<Int> = [], got: [Int: Set<Int>] = [:]     // what an earlier one already brought
        for n in gone.indices {
            let g = gone[n]
            guard g.heir != 0, let i = byId[g.id], let k = byId[g.heir] else { continue }
            if !back {
                var given = Store.Given(from: g.id, to: g.heir)
                if all[i].starred, !all[k].starred, stars.insert(g.heir).inserted { given.star = true }
                for (a, ids) in inAlbum where ids.contains(g.id) && !ids.contains(g.heir) && got[g.heir, default: []].insert(a).inserted { given.albums.append(a) }
                given.covers = albums.filter { $0.cover == g.id }.map(\.id)
                gone[n].given = given
            }
            if let given = gone[n].given, given.star || !given.albums.isEmpty || !given.covers.isEmpty { gifts.append(given) }
        }
        guard !gifts.isEmpty else { return }
        guard write({ try $0.give(gifts, back: back) }) else { for n in gone.indices { gone[n].given = nil }; return }
        for g in gifts {
            if g.star { all[byId[g.to]!].starred = !back }
            for a in g.albums {
                if back { inAlbum[a]?.remove(g.to) } else { inAlbum[a, default: []].insert(g.to) }
                ownOrder[a] = nil
            }
        }
        albumsEdited()
    }
}
