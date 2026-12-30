import CoreServices
import Foundation

/// Looks through the folders on threads of its own.
final class Scan: @unchecked Sendable {
    let roots: [String]
    private let known: [String: Known]
    private let reader: ImageReading
    private let lock = NSLock()
    private var stopped = false
    var stop: Bool { get { lock.withLock { stopped } } set { lock.withLock { stopped = newValue } } }

    struct Known: Sendable { var id: Int, modified: Int, bytes: Int, created: Int, read: Bool, edited = 0 }
    struct Result: Sendable { var seen: Set<String> = []; var skipped: [String] = []; var created: [Int: Int] = [:]; var folders: Set<String> = [], dirs: Set<String> = [] }  // created: of known pictures, where it differs

    private let had: Set<String>     // folders that are not looked into
    private let again: Bool     // also tries the pictures that could not be read
    private let kinds: Set<String>
    init(roots: [String], known: [String: Known], again: Bool, had: Set<String> = [], kinds: Set<String> = Metadata.suffixes, reader: ImageReading) { self.kinds = kinds; self.had = had; self.again = again; self.roots = roots; self.known = known; self.reader = reader }

    static let never: Set<String> = ["@eaDir", "#recycle", "$RECYCLE.BIN", "System Volume Information"]

    static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey, .isPackageKey]
    static func fresh(_ path: String, _ v: URLResourceValues) -> Picture {
        let time = Int(((v.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000).rounded(.down)), birth = Int(((v.creationDate?.timeIntervalSince1970 ?? 0) * 1000).rounded(.down))
        return Picture(path: path, modified: time, created: birth > 0 ? birth : time, bytes: v.fileSize ?? 0)
    }
    /// The pictures of one folder, without its subfolders. Not read yet.
    static func inside(_ folder: String, _ kinds: Set<String> = Metadata.suffixes) -> [Picture] {
        let all = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder, isDirectory: true), includingPropertiesForKeys: Array(keys))) ?? []
        let edited = Set(all.map(\.lastPathComponent).filter { $0.hasSuffix(Edits.suffix) })
        return all.compactMap { u -> Picture? in
            guard !u.lastPathComponent.hasPrefix("._"), kinds.contains(u.pathExtension.lowercased()), let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true else { return nil }
            var p = fresh((folder.hasSuffix("/") ? folder : folder + "/") + u.lastPathComponent, v)
            if edited.contains(u.lastPathComponent + Edits.suffix) { p.edited = Edits.stamp(p.path) }
            return p
        }
    }

    /// So many are read before they are shown: few at first, more where the disk is fast, so that something new comes about every second.
    /// A video takes much longer than a picture, on a network disk above all.
    static let least = 12, most = 200, films = 12, pause = 1.0
    static func next(_ size: Int, took: Double) -> Int { took < 0.5 ? min(most, size * 2) : took > 1.5 ? max(least, size / 2) : size }

    /// `found` gets new and changed pictures in batches; `begun` is told before the first of them is read.
    func run(begun: @escaping @Sendable () -> Void = {}, found: @escaping @Sendable ([Picture]) -> Void) -> Result {
        var result = Result(), batch: [Picture] = [], films = 0, first = true, sent = Date(), size = Self.least * 2
        func send() {
            guard !batch.isEmpty, !stop else { return }
            let part = batch
            batch = []
            films = 0
            if first { first = false; begun() }
            let start = Date(), full = part.count >= size
            defer { sent = Date(); if full || sent.timeIntervalSince(start) > 1.5 { size = Self.next(size, took: sent.timeIntervalSince(start)) } }
            let out = UnsafeMutableBufferPointer<Picture>.allocate(capacity: part.count)
            _ = out.initialize(from: part)
            nonisolated(unsafe) let slots = out
            DispatchQueue.concurrentPerform(iterations: part.count) { i in
                if !self.stop { slots[i] = Metadata.read(part[i], with: self.reader) }
            }
            // A file that did not open now says nothing about the picture: what is known of it stays, and a new one is tried again.
            var read = Array(out)
            read.removeAll { p in known[p.path].map { k in !p.readable && (p.shut || (!k.read && k.modified == p.modified && k.bytes == p.bytes)) } ?? false }
            for i in read.indices where read[i].shut { read[i].modified = 0 }
            out.deinitialize(); out.deallocate()
            if !stop, !read.isEmpty { found(read) }
        }
        var todo = roots
        while let folder = todo.popLast(), !stop {
            // A folder that cannot be read (a disk that is not connected): what is inside stays as it was.
            guard let entries = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder, isDirectory: true), includingPropertiesForKeys: Array(Self.keys)) else {
                result.skipped.append(folder)
                continue
            }
            result.folders.insert(folder)
            let edited = Set(entries.map(\.lastPathComponent).filter { $0.hasSuffix(Edits.suffix) })
            for entry in entries {
                let name = entry.lastPathComponent
                if name.hasPrefix(".") { continue }
                guard let v = try? entry.resourceValues(forKeys: Self.keys), v.isSymbolicLink != true else { continue }
                let path = folder.hasSuffix("/") ? folder + name : folder + "/" + name
                if v.isDirectory == true {
                    if !Self.never.contains(name) && !name.hasSuffix(".photoslibrary") && v.isPackage != true {
                        result.dirs.insert(path)
                        if !had.contains(path) { todo.append(path) }
                    }
                    continue
                }
                guard v.isRegularFile == true, kinds.contains(entry.pathExtension.lowercased()) else { continue }
                result.seen.insert(path)
                var p = Self.fresh(path, v)
                if edited.contains(name + Edits.suffix) { p.edited = Edits.stamp(path) }
                if let k = known[path], k.modified == p.modified, k.bytes == p.bytes, k.edited == p.edited, k.read || !again {
                    if k.created != p.created { result.created[k.id] = p.created }
                    continue
                }
                batch.append(p)
                if p.video { films += 1 }
                if batch.count >= size || films >= Self.films || Date().timeIntervalSince(sent) > Self.pause { send() }
            }
        }
        send()
        return result
    }
}

/// Tells when something inside the folders changes.
final class FolderWatch {
    private var stream: FSEventStreamRef?
    private let changed: @Sendable ([String]?) -> Void

    init(_ paths: [String], changed: @escaping @Sendable ([String]?) -> Void) {
        // The system tells real paths. A folder of the library may be reached through a link.
        let real = paths.compactMap { p -> (String, String)? in
            guard let r = realpath(p, nil) else { return nil }
            defer { free(r) }
            let s = String(cString: r)
            return s == p ? nil : (s, p)
        }
        self.changed = { found in
            changed(found?.map { f in
                guard let (r, p) = real.first(where: { f == $0.0 || isUnder(f, $0.0) }) else { return f }
                return p + f.dropFirst(r.count)
            })
        }
        guard !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            let all = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? [], unsure = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
            let lost = all.count != count || (0..<count).contains { flags[$0] & unsure != 0 }
            Unmanaged<FolderWatch>.fromOpaque(info!).takeUnretainedValue().changed(lost ? nil : all.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 })
        }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1, FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagUseCFTypes))
        if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
    }
    deinit { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) } }
}
