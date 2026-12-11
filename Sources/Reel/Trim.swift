import AppKit

// The red selection on a clip, in source time. Nothing changes until it is applied.
struct Mark: Equatable { var id: UUID; var a, b: Double }

extension Editor {
    func range(_ c: Clip) -> (a: Double, b: Double) {
        guard let m = mark, m.id == c.id else { return (c.from, c.to) }
        let a = min(max(m.a, c.from), c.to)
        return (a, max(a, min(m.b, c.to)))
    }
    // `moving` is the end being dragged; the preview follows it
    func setMark(_ c: Clip, _ fixed: Double, _ moving: Double) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        let p = min(max(fixed, c.from), c.to), q = min(max(moving, c.from), c.to)
        selected = c.id; mark = Mark(id: c.id, a: min(p, q), b: max(p, q))
        player.pause(); seek(c.at + min(q, c.to - 0.02) - c.from)
    }
    var markedClip: Clip? {
        guard let c = placed.first(where: { $0.id == selected }) else { return nil }
        let r = range(c)
        return r.a > c.from + 0.05 || r.b < c.to - 0.05 ? c : nil
    }
    func keepSelection() {
        guard let c = markedClip, let i = clips.firstIndex(where: { $0.id == c.id }) else { return }
        let r = range(c)
        guard r.b - r.a >= 0.1 else { return }
        if c.lane != .main { clips[i].at += r.a - c.from }
        clips[i].from = r.a; clips[i].to = r.b; mark = nil; refresh()
    }
    func cutOut() {
        guard let c = markedClip, let i = clips.firstIndex(where: { $0.id == c.id }) else { return }
        let r = range(c), head = r.a - c.from >= 0.1, tail = c.to - r.b >= 0.1
        mark = nil
        if !head && !tail { delete(); return }
        if head && tail {
            let rest = Clip(url: c.url, lane: c.lane, from: r.b, to: c.to, full: c.full,
                            at: c.at + r.a - c.from, volume: c.volume, thumb: c.thumb)
            clips[i].to = r.a; clips.insert(rest, at: i + 1)
            for k in subs.indices where subs[k].clip == c.id && (subs[k].start + subs[k].end) / 2 >= r.b { subs[k].clip = rest.id }
        } else if head { clips[i].to = r.a }
        else { clips[i].from = r.b }
        refresh()
    }
    func deleteKey() { if markedClip != nil { cutOut() } else { delete() } }
}
