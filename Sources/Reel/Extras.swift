import SwiftUI

// Fast-changing playback state, so only a few small views redraw during playback
@MainActor final class PlayState: ObservableObject {
    @Published var time = 0.0
    @Published var playing = false
}

extension Editor {
    // Subtitles in timeline time, following their clips through cuts and moves
    var cues: [Sub] {
        let byID = Dictionary(uniqueKeysWithValues: placed.map { ($0.id, $0) })
        return subs.compactMap { s -> Sub? in
            guard let id = s.clip else { return s }
            guard let c = byID[id] else { return nil }
            let a = max(s.start, c.from), b = min(s.end, c.to)
            guard b - a > 0.05 else { return nil }
            var out = s; out.start = c.at + a - c.from; out.end = c.at + b - c.from
            return out
        }.sorted { $0.start < $1.start }
    }
    func addSubtitle() {
        let c = placed.first { $0.lane == .main && time >= $0.at && time < $0.at + $0.length }
        let start = c.map { $0.from + time - $0.at } ?? time
        subs.append(Sub(start: start, end: min(start + 2, c?.to ?? start + 2), text: "New subtitle", clip: c?.id))
    }
}

struct Transport: View {
    @EnvironmentObject var ed: Editor
    @ObservedObject var clock: PlayState
    var body: some View {
        Button { ed.toggle() } label: { Image(systemName: clock.playing ? "pause.fill" : "play.fill").frame(width: 24) }
            .buttonStyle(.borderless).help("Play or pause (Space)")
        Text("\(Reel.clock(clock.time)) / \(Reel.clock(ed.duration))").monospacedDigit().foregroundStyle(.secondary)
    }
}

struct Captions: View {
    @EnvironmentObject var ed: Editor
    @ObservedObject var clock: PlayState
    var body: some View {
        if let s = ed.cues.first(where: { clock.time >= $0.start && clock.time < $0.end }) {
            Text(s.text).font(.title3.bold()).multilineTextAlignment(.center).shadow(color: .black, radius: 3).padding(16)
        }
    }
}

struct Playhead: View {
    @ObservedObject var clock: PlayState
    let zoom: Double
    var body: some View {
        Rectangle().fill(.white).frame(width: 1.5).offset(x: clock.time * zoom).allowsHitTesting(false)
    }
}

struct SubRow: View {
    @EnvironmentObject var ed: Editor
    let cue: Sub
    var body: some View {
        let text = Binding(get: { ed.subs.first { $0.id == cue.id }?.text ?? "" },
                           set: { v in if let i = ed.subs.firstIndex(where: { $0.id == cue.id }) { ed.subs[i].text = v } })
        HStack {
            Button(clock(cue.start)) { ed.seek(cue.start) }.buttonStyle(.link).monospacedDigit()
            TextField("Text", text: text)
            Stepper("Length", onIncrement: { resize(0.25) }, onDecrement: { resize(-0.25) })
                .labelsHidden().help("Make longer or shorter")
            Button { ed.subs.removeAll { $0.id == cue.id } } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Delete subtitle")
        }
    }
    func resize(_ d: Double) {
        if let i = ed.subs.firstIndex(where: { $0.id == cue.id }) { ed.subs[i].end = max(ed.subs[i].start + 0.25, ed.subs[i].end + d) }
    }
}

// Keeps the value local while dragging and commits once on release
struct ClipSlider: View {
    @EnvironmentObject var ed: Editor
    let name: String, clip: Clip, key: WritableKeyPath<Clip, Double>
    let range: ClosedRange<Double>, limit: (Double) -> Double
    @State private var draft: Double?
    var body: some View {
        let value = draft ?? clip[keyPath: key]
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(name); Spacer()
                Text(key == \Clip.volume ? "\(Int(value * 100))%" : Reel.clock(value)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value }, set: { v in
                draft = limit(v)
                if key == \Clip.from || key == \Clip.to { ed.peek(clip.url, limit(v)) }
            }), in: range) { editing in
                guard !editing, let d = draft, let i = ed.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                ed.clips[i][keyPath: key] = d; draft = nil; ed.refresh()
            }
        }
    }
}
