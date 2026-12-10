import AppKit
import Combine
import UniformTypeIdentifiers

struct Snapshot: Codable, Equatable { var clips: [Clip] = []; var subs: [Sub] = [] }

extension Editor {
    var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Reel")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("project.json")
    }

    // Autosave and undo history, recorded after edits settle
    func watch() {
        $clips.combineLatest($subs).dropFirst()
            .debounce(for: .seconds(0.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.record() } }
            .store(in: &watchers)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.record() } }
            .store(in: &watchers)
    }
    func record() {
        let now = Snapshot(clips: clips, subs: subs)
        guard now != current else { return }
        past.append(current); if past.count > 100 { past.removeFirst() }
        future = []; current = now; save()
    }
    func save() {
        do { try JSONEncoder().encode(current).write(to: file, options: .atomic) }
        catch { status = "Autosave failed: \(error.localizedDescription)" }
    }
    func undo() { record(); guard let s = past.popLast() else { return }; future.append(current); apply(s) }
    func redo() { record(); guard let s = future.popLast() else { return }; past.append(current); apply(s) }

    private func apply(_ s: Snapshot) {
        current = s; clips = s.clips; subs = s.subs; save(); refresh()
        Task {
            for c in clips where c.lane != .audio && c.thumb == nil {
                let image = await thumbnail(c.url)
                if let i = clips.firstIndex(where: { $0.id == c.id }) { clips[i].thumb = image }
            }
        }
    }

    func restore() {
        defer { watch() }
        guard let data = try? Data(contentsOf: file) else { return }
        let backup = file.appendingPathExtension("bak")
        guard var s = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            try? data.write(to: backup); status = "The last project was damaged. A backup was kept."; return
        }
        let count = s.clips.count
        s.clips.removeAll { !FileManager.default.isReadableFile(atPath: $0.url.path) }
        if s.clips.count < count {
            try? data.write(to: backup)
            status = "\(count - s.clips.count) missing file(s) removed. A backup was kept."
        }
        apply(s)
    }

    func newProject() { guard busy == nil else { return }; clips = []; subs = []; selected = nil; time = 0; refresh() }

    func importFiles(_ urls: [URL]? = nil, _ lane: Lane? = nil) {
        guard busy == nil else { return }
        var list = urls ?? []
        if urls == nil {
            let p = NSOpenPanel(); p.allowsMultipleSelection = true
            p.allowedContentTypes = lane == .audio ? [.audio] : [.movie]
            guard p.runModal() == .OK else { return }
            list = p.urls
        }
        let start = time
        Task {
            for url in list {
                let isAudio = UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true
                do {
                    var c = try await load(url, lane ?? (isAudio ? .audio : .main)); c.at = start
                    clips.append(c); selected = c.id
                } catch { status = "Can’t use \(url.lastPathComponent). The format may be unsupported or protected." }
            }
            refresh()
        }
    }

    func cancel() { cancelled = true; session?.cancelExport(); speech?.cancel() }
}
