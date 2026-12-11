import SwiftUI
import AVFoundation

struct Timeline: View {
    @EnvironmentObject var ed: Editor
    let zoom: Double
    @State private var scrollX = 0.0
    var body: some View {
        let all = ed.placed
        let end = max(ed.duration, 30)
        // Only what is near the screen gets drawn, so deep zoom stays fast
        let visible = (scrollX - 300)...(scrollX + 3200)
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.frame(height: 22)
                ForEach(["Overlay", "Video", "Audio", "Subtitles"], id: \.self) { name in
                    Text(name).font(.caption).foregroundStyle(.secondary).frame(height: name == "Subtitles" ? 30 : 52)
                }
            }.padding(.horizontal, 14).frame(width: 100, alignment: .leading).padding(.vertical, 8)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 6) {
                    ruler(end, visible)
                    lane(all.filter { $0.lane == .overlay }, .indigo, end, visible)
                    lane(all.filter { $0.lane == .main }, .teal, end, visible)
                    lane(all.filter { $0.lane == .audio }, .mint, end, visible)
                    ZStack(alignment: .leading) {
                        ForEach(ed.cues) { s in
                            Text(s.text).font(.caption).lineLimit(1)
                                .frame(width: max(4, (s.end - s.start) * zoom - 2), height: 28)
                                .background(.orange.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                                .offset(x: s.start * zoom)
                        }
                    }.frame(width: end * zoom, height: 30, alignment: .leading)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("content"))
                    .onChanged { ed.player.pause(); ed.seek($0.location.x / zoom) })
                .overlay(alignment: .topLeading) { Playhead(clock: ed.clock, zoom: zoom) }
                .coordinateSpace(name: "content")
                .padding(8)
                .onGeometryChange(for: Double.self) { p in
                    (-p.frame(in: .named("timeline")).minX / 200).rounded() * 200
                } action: { scrollX = $0 }
            }.coordinateSpace(name: "timeline")
        }.background(canvas)
    }
    func ruler(_ end: Double, _ visible: ClosedRange<Double>) -> some View {
        let step = [0.1, 0.5, 1, 5, 10, 30, 60, 300].first { $0 * zoom >= 70 } ?? 600
        let first = max(0, Int(visible.lowerBound / zoom / step))
        let last = max(first, Int(min(end, visible.upperBound / zoom) / step))
        return ZStack(alignment: .leading) {
            panel
            ForEach(first...last, id: \.self) { i in
                Text(clock(Double(i) * step)).font(.caption2).foregroundStyle(.secondary).offset(x: Double(i) * step * zoom + 8)
            }
        }.frame(width: end * zoom, height: 22)
    }
    func lane(_ items: [Clip], _ color: Color, _ end: Double, _ visible: ClosedRange<Double>) -> some View {
        ZStack(alignment: .leading) {
            panel.opacity(0.5)
            ForEach(items) { Block(clip: $0, color: color, zoom: zoom, visible: visible) }
        }.frame(width: end * zoom, height: 52, alignment: .leading)
    }
}

// A line capped by two triangles, draggable anywhere along its height
struct Playhead: View {
    @EnvironmentObject var ed: Editor
    @ObservedObject var clock: PlayState
    let zoom: Double
    @State private var dragging = false
    var body: some View {
        ZStack {
            Rectangle().fill(.white).frame(width: 1.5)
            VStack {
                Triangle().fill(.white).frame(width: 14, height: 10)
                Spacer()
                Triangle().fill(.white).frame(width: 14, height: 10).rotationEffect(.degrees(180))
            }
        }
        .frame(width: 14).contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active = phase { (dragging ? NSCursor.closedHand : .openHand).set() } else { NSCursor.arrow.set() }
        }
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("content"))
            .onChanged { v in dragging = true; NSCursor.closedHand.set(); ed.player.pause(); ed.seek(v.location.x / zoom) }
            .onEnded { _ in dragging = false; NSCursor.openHand.set() })
        .offset(x: clock.time * zoom - 7)
    }
}
struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.closeSubpath()
        }
    }
}

struct Block: View {
    @EnvironmentObject var ed: Editor
    let clip: Clip, color: Color, zoom: Double, visible: ClosedRange<Double>
    @GestureState private var drag = 0.0
    private let tile = 72.0
    var body: some View {
        let width = max(4, clip.length * zoom - 2)
        let start = clip.at * zoom
        let first = max(0, Int((visible.lowerBound - start) / tile))
        let last = min(Int(ceil(width / tile)), Int(max(0, visible.upperBound - start) / tile) + 1)
        ZStack(alignment: .topLeading) {
            color.opacity(0.4)
            if clip.lane != .audio, first < last {
                ForEach(first..<last, id: \.self) { i in
                    FrameTile(url: clip.url, time: min(clip.to - 0.03, clip.from + Double(i) * tile / zoom),
                              tolerance: tile / zoom / 2)
                        .offset(x: Double(i) * tile)
                }
            }
            let x0 = max(0, ((visible.lowerBound - start) / 3).rounded(.down) * 3)
            let x1 = min(width, visible.upperBound - start)
            if x1 > x0 {
                Waveform(url: clip.url, from: clip.from, zoom: zoom, start: x0, width: x1 - x0)
                    .frame(height: clip.lane == .audio ? 40 : 16)
                    .background(.black.opacity(clip.lane == .audio ? 0 : 0.5))
                    .opacity(clip.volume > 0 ? 1 : 0.2)
                    .frame(height: 50, alignment: .bottom)
            }
            Text(clip.url.lastPathComponent).font(.caption2).lineLimit(1)
                .padding(.horizontal, 5).background(.black.opacity(0.55), in: Capsule()).padding(3)
        }
        .frame(width: width, height: 50, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white, lineWidth: ed.selected == clip.id ? 2 : 0))
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .named("content")) { p in
            NSApp.keyWindow?.makeFirstResponder(nil); ed.selected = clip.id; ed.seek(p.x / zoom)
        }
        .gesture(hold.exclusively(before: move))
        .overlay(alignment: .topLeading) { if ed.selected == clip.id { selection } }
        .offset(x: start + drag)
    }

    private func source(_ x: Double) -> Double { clip.from + x / zoom - clip.at }

    // Press and hold, then slide, to mark a stretch of the clip
    private var hold: some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("content")))
            .onChanged { v in
                guard case .second(true, let d) = v else { return }
                NSCursor.crosshair.set()
                if let d { ed.setMark(clip, source(d.startLocation.x), source(d.location.x)) }
            }
    }
    private var move: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("content"))
            .updating($drag) { v, s, _ in if clip.lane != .main { s = v.translation.width } }
            .onChanged { v in if clip.lane == .main { ed.player.pause(); ed.seek(v.location.x / zoom) } }
            .onEnded { v in
                guard clip.lane != .main, let i = ed.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                ed.clips[i].at = max(0, clip.at + v.translation.width / zoom); ed.refresh()
            }
    }
    private var selection: some View {
        let r = ed.range(clip)
        let x = (r.a - clip.from) * zoom, w = max(2, (r.b - r.a) * zoom)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(.red.opacity(ed.markedClip == nil ? 0 : 0.25))
                .overlay(Rectangle().stroke(.red, lineWidth: 2))
                .frame(width: w, height: 50).offset(x: x).allowsHitTesting(false)
            handle.offset(x: x).highPriorityGesture(edge { ed.setMark(clip, r.b, min($0, r.b - 0.1)) })
            handle.offset(x: x + w - 16).highPriorityGesture(edge { ed.setMark(clip, r.a, max($0, r.a + 0.1)) })
        }
    }
    private var handle: some View {
        RoundedRectangle(cornerRadius: 3).fill(.red)
            .overlay(Capsule().fill(.white).frame(width: 2, height: 18))
            .frame(width: 16, height: 50).contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() } }
    }
    private func edge(_ change: @escaping (Double) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("content"))
            .onChanged { change(source($0.location.x)) }
    }
}

@MainActor private let frames: NSCache<NSString, NSImage> = {
    let c = NSCache<NSString, NSImage>(); c.countLimit = 600; return c
}()

struct FrameTile: View {
    @EnvironmentObject var ed: Editor
    let url: URL, time: Double, tolerance: Double
    @State private var image: NSImage?
    var body: some View {
        let key = "\(url.path)|\(Int(time * 30))"
        ZStack {
            if let image { Image(nsImage: image).resizable().scaledToFill() } else { Color.clear }
        }
        .frame(width: 72, height: 50).clipped().allowsHitTesting(false)
        .task(id: key) {
            if let hit = frames.object(forKey: key as NSString) { image = hit; return }
            // Decoding frames competes with playback for the video decoder, so wait
            do {
                repeat { try await Task.sleep(for: .milliseconds(120)) } while ed.player.rate != 0
            } catch { return }
            let g = AVAssetImageGenerator(asset: ed.asset(url))
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 160, height: 100)
            g.requestedTimeToleranceBefore = cm(tolerance < 0.05 ? 0 : tolerance)
            g.requestedTimeToleranceAfter = cm(tolerance < 0.05 ? 0 : tolerance)
            guard let cg = try? await g.image(at: cm(max(0, time))).image else { return }
            let result = NSImage(cgImage: cg, size: .zero)
            frames.setObject(result, forKey: key as NSString); image = result
        }
    }
}
