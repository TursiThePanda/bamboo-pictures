import Foundation

/// Edits, turning, sizes and formats of the pictures of a library.
extension Library {
    /// What runs now: how many of how many, for the bar at the bottom.
    struct Work: Equatable { var kind: String, done = 0, total: Int }

    /// The row of a picture as its file is now. nil: the file could not be read now.
    nonisolated private static func again(_ path: String, _ reader: ImageReading) -> Picture? {
        guard let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: Scan.keys), v.isRegularFile == true else { return nil }
        var p = Scan.fresh(path, v)
        p.edited = Edits.stamp(path)
        p = Metadata.read(p, with: reader)
        return p.shut ? nil : p
    }
    func update(_ found: [Picture]) {
        let mine = found.filter { inLibrary($0.path) }, others = found.filter { p in !mine.contains { $0.path == p.path } && (guest == p.folder) }
        if !mine.isEmpty { take(mine) }
        if !others.isEmpty { takeGuests(others) }
        refresh()
        rebuildTrees()
    }
    private func inLibrary(_ path: String) -> Bool { roots.contains { isUnder(path, $0) } }

    /// Writes the edits beside the picture. `done` gets what went wrong.
    func setEdits(_ p: Picture, _ e: Edits, done: @escaping @MainActor (String?) -> Void) {
        if cardShown { done(tr("Nothing is changed here. Import the pictures first.")); return }
        if p.video { done(tr("Videos cannot be edited")); return }
        if p.vector { done(tr("Vector images cannot be edited")); return }
        let reader = reader
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var problem: String?, row: Picture?
            do { try e.write(p.path); row = Self.again(p.path, reader) } catch is Edits.Unknown { problem = tr("The edits of %1 were made by a newer Bamboo Pictures", p.name) } catch { problem = error.localizedDescription }
            let (text, new) = (problem, row)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if let new { self?.update([new]) }
                done(text)
            } }
        }
    }
    /// The light and colour of one picture for many others. Their crop and turns stay.
    func setLook(_ look: Edits.Look, _ index: Int? = nil) {
        if refusesCard() { return }
        let reader = reader
        run("edit", editable(index), { p in
            do {
                var e = try Edits.read(p.path) ?? Edits()
                e.look = look
                try e.write(p.path)
            } catch is Edits.Unknown { throw Making.Problem.edits } catch { throw Making.Problem.disk(error.localizedDescription) }
            return (Self.again(p.path, reader).map { [$0] } ?? [], nil)
        })
    }
    /// Back to the originals.
    func revert(_ index: Int? = nil) {
        if refusesCard() { return }
        let reader = reader
        run("edit", pictures(index).filter { $0.edited != 0 }, { p in
            do { try Edits().write(p.path) } catch is Edits.Unknown { throw Making.Problem.edits } catch { throw Making.Problem.disk(error.localizedDescription) }
            return (Self.again(p.path, reader).map { [$0] } ?? [], nil)
        })
    }
    /// Videos are left out. When there is nothing else, it is told.
    private func editable(_ index: Int?) -> [Picture] {
        let all = pictures(index), out = all.filter { !$0.video && !$0.vector }
        if out.isEmpty && !all.isEmpty { onNews?(.failed(all.allSatisfy(\.vector) ? tr("Vector images cannot be edited") : tr("Videos cannot be edited"))) }
        return out
    }
    func turn(_ index: Int? = nil, clockwise: Bool) {
        if refusesCard() { return }
        let reader = reader
        run("turn", editable(index).filter(\.readable), { p in
            try Making.turn(p, clockwise: clockwise, with: reader)
            return (Self.again(p.path, reader).map { [$0] } ?? [], nil)
        })
    }
    func make(_ m: Making, _ index: Int? = nil) { make(m, ids: pictures(index).map(\.id)) }
    func make(_ m: Making, ids: [Int]) {
        // Only an export to another folder leaves the card as it is.
        if cardShown, m.kind != .export || m.folder.isEmpty || m.folder == String(scope.dropFirst(7)) || isUnder(m.folder, String(scope.dropFirst(7))) { _ = refusesCard(); return }
        let reader = reader
        run(m.kind.rawValue, ids.compactMap { byId[$0].map { all[$0] } }.filter { $0.editable && !$0.missing }, { p in
            let made = try m.make(p, with: reader)
            let new = Self.again(made.path, reader).map { [$0] } ?? []
            return (new, m.replace ? Gone(id: p.id, path: p.path, bin: made.bin, side: made.side, made: made.path) : nil)
        })
    }
    func stopWork() { workStop?.stop() }

    /// One job after another, three pictures at once.
    private func run(_ kind: String, _ files: [Picture], _ each: @escaping @Sendable (Picture) throws -> ([Picture], Gone?)) {
        let files = files.filter { !busy.contains($0.path) }
        guard !files.isEmpty else { return }
        if renaming != nil { onNews?(.failed(tr("Files are being moved. Try again in a moment."))); return }
        waitingWork += 1
        workQueue.async { [weak self] in
            let stop = CopyStop(), lock = NSLock()
            DispatchQueue.main.sync { MainActor.assumeIsolated { self?.workStop = stop; self?.work = Work(kind: kind, total: files.count) } }
            nonisolated(unsafe) var next = 0, done = 0, went = 0, new: [Picture] = [], gone: [Gone] = [], problems: [(String, Making.Problem)] = [], told = Date()
            DispatchQueue.concurrentPerform(iterations: min(3, files.count)) { _ in
                while !stop.stopped {
                    let n = lock.withLock { next += 1; return next - 1 }
                    guard n < files.count else { return }
                    autoreleasepool {
                        var out: ([Picture], Gone?)?, bad: Making.Problem?
                        do { out = try each(files[n]) } catch { bad = error as? Making.Problem ?? .disk(error.localizedDescription) }
                        lock.withLock {
                            done += 1
                            if let bad { problems.append((files[n].name, bad)) }
                            if let out { went += 1; new += out.0; if let g = out.1 { gone.append(g) } }
                            if -told.timeIntervalSinceNow > 0.1 {
                                told = Date()
                                let d = done
                                DispatchQueue.main.async { MainActor.assumeIsolated { if self?.work != nil { self?.work?.done = d } } }
                            }
                        }
                    }
                }
            }
            let (rows, away, failed, count) = (new, gone, problems, went)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.waitingWork -= 1
                self.work = nil
                self.workStop = nil
                self.finish(rows, away)
                if count > 0 { self.onNews?(.worked(kind, count, !away.isEmpty)) }
                if let (name, p) = failed.first { self.onNews?(.failed(Self.words(name, p, failed.count))) }
            } }
        }
    }
    /// The new files get their rows. One that took the place of another keeps its star, albums and covers.
    private func finish(_ rows: [Picture], _ gone: [Gone]) {
        update(rows)
        let moved = gone.filter { $0.made != $0.path && $0.id > 0 }.compactMap { g in rowOf(g.made).map { (g.id, $0) } }
        if !moved.isEmpty { follow(moved, rows.filter { r in moved.contains { $0.1.path == r.path } }) }
        for g in gone where g.made != g.path && g.id < 0 { hideGuest(g.id) }
        if !gone.isEmpty { keepForUndo(gone) }
    }
    /// The picture `id` lies at another path now. `rows` say what its file is like.
    func follow(_ moved: [(id: Int, now: Picture)], _ rows: [Picture]) {
        guard write({ try $0.movePictures(moved) }) else { return }
        reload { $0 }
        update(rows)
        scopeChanged.send()
    }

    private static func words(_ name: String, _ p: Making.Problem, _ n: Int) -> String {
        let why = switch p {
        case .unreadable: tr("it cannot be read or saved")
        case .tooLarge: tr("it is too large")
        case .edits: tr("its edits were made by a newer Bamboo Pictures")
        case .frames: tr("it has more pictures in it, and they would be lost")
        case .raw: tr("a raw picture is never replaced")
        case .layers: tr("a picture with layers is never replaced")
        case .noTrash: tr("there is no Trash on that disk")
        case .changed: tr("another program changed it")
        case .disk(let t): t
        }
        return n == 1 ? tr("%1 stays as it was: %2", name, why) : tr("%1 pictures stay as they were. %2: %3", String(n), name, why)
    }
}
