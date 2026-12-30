import Foundation

/// Cards and disks with pictures, and the way from them into the library. The pictures of a card are guests: they can be seen, but
/// nothing of them is in the library and nothing on the card is ever changed.
extension Library {
    struct Device: Equatable, Sendable { var path: String, name: String }
    /// The card, disk or folder that was opened last.
    struct Source: Equatable, Sendable {
        var path: String, name: String
        var looking = true
        var files: [Import.File] = []
        var known: [String: Health] = [:]       // by path: those that were imported before
        var others: [String: Int] = [:], skipped = 0
        var fresh: Int { files.count - known.count }
    }
    struct Report: Sendable {
        var card: String, folder: String, outcome: Import.Outcome
        var known = 0, unchosen = 0, others: [String: Int] = [:], skipped = 0      // on the card, but not copied this time
        var damagedBefore = 0
        func count(_ h: Health) -> Int { outcome.done.count { $0.past.health == h } }
        /// Kinds that the app does not import, without the small files of the camera.
        var foreign: [String: Int] { others.filter { !Import.beside.contains($0.key) } }
        var trouble: Bool { outcome.ended != .finished || !outcome.failed.isEmpty || count(.damaged) + damagedBefore + skipped > 0 }
        /// Every picture and video of the card is in the computer, the data of each new one were gone through, and none is known to be damaged.
        var allSafe: Bool { !trouble && outcome.left == 0 && unchosen == 0 && foreign.isEmpty && count(.whole) == outcome.done.count && count(.whole) + known > 0 }
    }

    var cardShown: Bool { scope.hasPrefix("device:") }
    private var cardPath: String { cardShown ? String(scope.dropFirst(7)) : "" }
    func isKnownOnCard(_ p: Picture) -> Bool { cardShown && card?.known[p.path] != nil }
    /// True and a word about it when the shown pictures lie on a card.
    func refusesCard() -> Bool {
        if cardShown { onNews?(.failed(tr("Nothing is changed here. Import the pictures first."))) }
        return cardShown
    }

    // MARK: Devices

    /// Disks that can be taken out and have the folder of a camera. Asked outside of the main thread: a disk may sleep.
    nonisolated static func findDevices() -> [Device] {
        let keys: [URLResourceKey] = [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeLocalizedNameKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []).compactMap { u in
            guard u.path != "/", let v = try? u.resourceValues(forKeys: Set(keys)), v.volumeIsLocal == true, v.volumeIsRemovable == true || v.volumeIsEjectable == true || v.volumeIsInternal == false else { return nil }
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: u.appendingPathComponent("DCIM").path, isDirectory: &dir), dir.boolValue else { return nil }
            return Device(path: u.path, name: v.volumeLocalizedName ?? u.lastPathComponent)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func lookForDevices() {
        Thread.detachNewThread { [weak self] in
            let found = Self.findDevices()
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, self.devices != found { self.devices = found } } }
        }
    }
    /// Its disk went away, or the folder is closed.
    func closeCard(_ path: String) {
        guard let c = card, c.path == path || isUnder(c.path, path) else { return }
        cardTurn += 1
        cardStop?.stop()
        card = nil
        if cardShown { scope = "all" }
        dropGuests(under: c.path)
    }

    // MARK: What is on it

    /// False when another card was opened meanwhile.
    nonisolated private static func onMain(_ l: Library?, _ turn: Int, _ work: @escaping @MainActor (Library) -> Void) -> Bool {
        DispatchQueue.main.sync { MainActor.assumeIsolated { guard let l, l.cardTurn == turn, l.card != nil else { return false }; work(l); return true } }
    }
    func openCard(_ path: String, name: String) {
        if roots.contains(where: { $0 == path || isUnder(path, $0) }) { onNews?(.failed(tr("%1 is in the library already", name))); return }
        search = ""
        filter = Filter()
        if card?.path == path { scope = "device:" + path; return }
        if let old = card { closeCard(old.path) }
        card = Source(path: path, name: name)
        scope = "device:" + path
        cardTurn += 1
        let turn = cardTurn, stop = CopyStop(), reader = reader, kinds = kinds
        cardStop = stop
        let past = (try? store?.imports()) ?? []
        let mine = all.indices.filter { inRoots[$0] && !all[$0].missing }.map { i -> (path: String, sum: Sum) in
            let p = all[i], s = sums[p.id]
            return (p.path, s.flatMap { $0.bytes == p.bytes && $0.modified == p.modified ? $0 : nil } ?? Sum(bytes: p.bytes, modified: p.modified))
        }
        Thread.detachNewThread { [weak self] in
            let found = Import.look(path, kinds) { stop.stopped }, (known, learned) = Import.known(found.files, past: past, library: mine) { stop.stopped }
            guard !stop.stopped, Self.onMain(self, turn, { l in
                if !learned.isEmpty { try? l.store?.addImports(learned) }
                l.card!.known = known; l.card!.others = found.others; l.card!.skipped = found.skipped
            }) else { return }
            let pictures = found.files
            for start in stride(from: 0, to: pictures.count, by: 100) {
                let part = Array(pictures[start..<min(pictures.count, start + 100)])
                let out = UnsafeMutableBufferPointer<Picture>.allocate(capacity: part.count)
                _ = out.initialize(from: part.map { Picture(path: $0.path, modified: $0.modified, created: $0.modified, bytes: $0.bytes) })
                nonisolated(unsafe) let slots = out
                DispatchQueue.concurrentPerform(iterations: part.count) { if !stop.stopped { slots[$0] = Metadata.read(slots[$0], with: reader) } }
                let read = Array(out)
                out.deinitialize(); out.deallocate()
                let dated = zip(part, read).map { f, p in var f = f; if p.taken != 0 { f.taken = p.taken; f.dated = !p.takenFromFile }; return f }
                guard !stop.stopped, Self.onMain(self, turn, { l in
                    l.takeGuests(read)
                    l.card!.files += dated
                    if l.cardShown { l.refresh(); l.addToSelection(read.map(\.path).filter { known[$0] == nil }) }
                }) else { return }
            }
            _ = Self.onMain(self, turn) { $0.card!.looking = false; $0.layoutChanged.send() }
        }
    }
    func selectNew() { guard let c = card else { return }; clearSelection(); addToSelection(c.files.map(\.path).filter { c.known[$0] == nil }) }

    /// The selected pictures and videos.
    func chosenFiles() -> [Import.File] {
        guard let c = card else { return [] }
        let paths = Set(pictures(nil).map(\.path))
        return c.files.filter { paths.contains($0.path) }
    }

    // MARK: Importing

    /// nil when it can begin.
    func importProblem(_ plan: Import, _ files: [Import.File]) -> String? {
        if importing != nil { return tr("Another import is running.") }
        if files.isEmpty { return tr("Nothing is selected.") }
        var dir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: plan.folder, isDirectory: &dir) || !dir.boolValue { return tr("%1 is not connected", (plan.folder as NSString).lastPathComponent) }
        // The same disk may be reached under other names.
        let to = URL(fileURLWithPath: plan.folder).resolvingSymlinksInPath().path, from = URL(fileURLWithPath: plan.source).resolvingSymlinksInPath().path
        if to == from || isUnder(to, from) { return tr("Choose a folder that is not on the card.") }
        if !plan.second.isEmpty {
            if !FileManager.default.fileExists(atPath: plan.second, isDirectory: &dir) || !dir.boolValue { return tr("%1 is not connected", (plan.second as NSString).lastPathComponent) }
            let two = URL(fileURLWithPath: plan.second).resolvingSymlinksInPath().path
            if two == from || isUnder(two, from) { return tr("Choose a folder that is not on the card.") }
            if two == to || isUnder(two, to) || isUnder(to, two) { return tr("The second copy needs a folder of its own.") }
        }
        if plan.folders == .named, Import.goodName(plan.name).isEmpty { return tr("Type a name for the folder.") }
        if plan.names == .custom, Import.goodName(plan.pattern).isEmpty { return tr("Choose the parts of the file name.") }
        let bytes = files.reduce(0) { $0 + $1.bytes }
        for (folder, need) in plan.second.isEmpty ? [(plan.folder, bytes)] : [(plan.folder, plan.oneDisk ? 2 * bytes : bytes), (plan.second, bytes)] {
            if let free = Import.free(folder), need > free { return (plan.second.isEmpty ? "" : (folder as NSString).lastPathComponent + ": ") + tr("There is not enough room: %1 are needed and %2 are free.", Int64(need).formatted(.byteCount(style: .file)), Int64(free).formatted(.byteCount(style: .file))) }
        }
        return nil
    }
    func startImport(_ plan: Import, _ files: [Import.File], album: Int = 0, newAlbum: String = "") {
        guard let c = card, c.path == plan.source, importProblem(plan, files) == nil else { return }
        let stop = CopyStop(), reader = reader
        importStop = stop
        importing = Import.Progress(of: files.count, ofBytes: files.reduce(0) { $0 + $1.bytes })
        let chosen = Set(files.map(\.path)), rest = c.files.filter { !chosen.contains($0.path) }
        var report = Report(card: c.name, folder: plan.folder, outcome: .init())
        report.known = rest.count { c.known[$0.path] != nil }; report.unchosen = rest.count - report.known
        report.others = c.others; report.skipped = c.skipped; report.damagedBefore = rest.count { c.known[$0.path] == .damaged }
        let start = report
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Import")
        nonisolated(unsafe) let held = awake
        Thread.detachNewThread { [weak self] in
            let outcome = plan.run(files, with: reader, stop: stop, each: { d in
                // Written down before the next file is told: what is in the history is certain.
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    _ = self?.write { try $0.addImports([d.past]) }
                    if self?.card?.path == plan.source { self?.card?.known[d.file.path] = d.past.health }
                } }
            }, progress: { p in DispatchQueue.main.async { MainActor.assumeIsolated { if self?.importing != nil { self?.importing = p } } } })
            let rows = outcome.done.compactMap { d -> Picture? in
                guard let v = try? URL(fileURLWithPath: d.copy).resourceValues(forKeys: Scan.keys) else { return nil }
                return Metadata.read(Scan.fresh(d.copy, v), with: reader)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                ProcessInfo.processInfo.endActivity(held)
                guard let self else { return }
                self.importing = nil
                self.importStop = nil
                if !outcome.done.isEmpty, !self.roots.contains(where: { $0 == plan.folder || isUnder(plan.folder, $0) }) { self.addFolder(URL(fileURLWithPath: plan.folder)) }
                self.update(rows.filter { !$0.shut })
                let ids = Set(rows.compactMap { self.rowOf($0.path)?.id })
                if !ids.isEmpty {
                    let into = newAlbum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? album : self.createAlbum(newAlbum, parent: 0)
                    if into != 0 { self.addToAlbum(into, ids: ids) }
                }
                if self.cardShown { self.clearSelection(); self.layoutChanged.send() }
                var report = start
                report.outcome = outcome
                self.onImported?(report)
            } }
        }
    }
    func stopImport() { importStop?.stop() }
}
