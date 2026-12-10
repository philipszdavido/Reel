import SwiftUI
import AVKit
import UniformTypeIdentifiers

@main struct ReelApp: App {
    @StateObject var ed = Editor()
    init() { NSApplication.shared.setActivationPolicy(.regular) }
    var body: some Scene {
        Window("Reel", id: "main") {
            Root().environmentObject(ed).frame(minWidth: 1040, minHeight: 700).preferredColorScheme(.dark)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New project") { ed.newProject() }.keyboardShortcut("n")
                Button("Import…") { ed.importFiles() }.keyboardShortcut("i")
                Button("Export…") { ed.export() }.keyboardShortcut("e")
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { ed.undo() }.keyboardShortcut("z")
                Button("Redo") { ed.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("Clip") {
                Button("Split at playhead") { ed.split() }.keyboardShortcut("b")
                Button("Replace…") { ed.replace() }
                Button("Delete") { ed.delete() }.keyboardShortcut(.delete)
            }
        }
    }
}

struct Player: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView(); v.player = player; v.controlsStyle = .none; return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {}
}

func clock(_ s: Double) -> String { String(format: "%02d:%04.1f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60)) }
let panel = Color(white: 0.11), canvas = Color(white: 0.07)

struct Tool: View {
    let title: String, icon: String
    var action: () -> Void
    var body: some View {
        Button(action: action) { Label(title, systemImage: icon) }.buttonStyle(.borderless).help(title)
    }
}

struct Root: View {
    @EnvironmentObject var ed: Editor
    @State var zoom = 30.0
    @State var monitor: Any?
    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 18) {
                Tool(title: "Video", icon: "film") { ed.importFiles(nil, .main) }
                Tool(title: "Overlay", icon: "pip") { ed.importFiles(nil, .overlay) }
                Tool(title: "Audio", icon: "music.note") { ed.importFiles(nil, .audio) }
                Tool(title: "Subtitles", icon: "captions.bubble") { ed.transcribe() }.disabled(ed.duration == 0)
                Spacer()
                Text(ed.status).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(ed.status)
                Button("Export") { ed.export() }.buttonStyle(.borderedProminent).disabled(ed.duration == 0)
            }.padding(.horizontal, 16).frame(height: 48).background(panel)
            HSplitView {
                VStack(spacing: 0) {
                    preview
                    HStack(spacing: 14) {
                        Transport(clock: ed.clock)
                    }.frame(height: 40)
                }.frame(minWidth: 600, minHeight: 320).background(canvas)
                Inspector().frame(minWidth: 290, maxWidth: 380, maxHeight: .infinity).background(panel)
            }
            HStack(spacing: 18) {
                Tool(title: "Split", icon: "scissors") { ed.split() }
                Tool(title: "Replace", icon: "arrow.triangle.2.circlepath") { ed.replace() }.disabled(ed.selected == nil)
                Tool(title: "Delete", icon: "trash") { ed.delete() }.disabled(ed.selected == nil)
                Spacer()
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $zoom, in: 4...120).frame(width: 130).controlSize(.small)
            }.padding(.horizontal, 16).frame(height: 38).background(panel)
            Timeline(zoom: zoom).frame(height: 264)
        }
        .background(Color.black).tint(.teal)
        .disabled(ed.busy != nil)
        .overlay {
            if let task = ed.busy {
                VStack(spacing: 14) {
                    Text(task).font(.headline)
                    if task == "Exporting" { ProgressView(value: ed.progress) } else { ProgressView() }
                    Button("Cancel") { ed.cancel() }.keyboardShortcut(.cancelAction)
                }.padding(24).frame(width: 300).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in ed.importFiles(urls); return true }
        .onAppear {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                // Space plays, unless someone is typing
                guard e.keyCode == 49, ed.busy == nil, !(NSApp.keyWindow?.firstResponder is NSTextView) else { return e }
                ed.toggle(); return nil
            }
        }
    }
    @ViewBuilder var preview: some View {
        if ed.clips.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "film.stack").font(.system(size: 36)).foregroundStyle(.tertiary)
                Text("Drop videos or audio here").foregroundStyle(.secondary)
                Button("Import video") { ed.importFiles(nil, .main) }.controlSize(.large)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Player(player: ed.player).aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .bottom) { Captions(clock: ed.clock) }
                .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct Inspector: View {
    @EnvironmentObject var ed: Editor
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let c = ed.placed.first(where: { $0.id == ed.selected }) {
                    Text(c.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                    slider("Cut from", c, \.from, 0...max(0.1, c.full)) { max(0, min($0, c.to - 0.1)) }
                    slider("Cut to", c, \.to, 0...max(0.1, c.full)) { min(c.full, max($0, c.from + 0.1)) }
                    if c.lane == .main {
                        HStack { Button("Move earlier") { ed.move(-1) }; Button("Move later") { ed.move(1) } }
                    } else {
                        slider("Starts at", c, \.at, 0...max(0.1, ed.duration, c.at)) { $0 }
                    }
                    slider("Volume", c, \.volume, 0...1) { $0 }
                } else {
                    Text("Select a clip to edit it.").foregroundStyle(.secondary)
                }
                Divider()
                Text("Subtitles").font(.headline)
                Button("Add at playhead") { ed.addSubtitle() }.disabled(ed.duration == 0)
                Text("Generate uses the selected clip, or all video clips.").font(.caption).foregroundStyle(.secondary)
                LazyVStack(spacing: 8) {
                    ForEach(ed.cues) { SubRow(cue: $0) }
                }
            }.padding(16)
        }
    }
    func slider(_ name: String, _ c: Clip, _ key: WritableKeyPath<Clip, Double>,
                _ range: ClosedRange<Double>, _ limit: @escaping (Double) -> Double) -> some View {
        ClipSlider(name: name, clip: c, key: key, range: range, limit: limit).id(c.id.uuidString + name)
    }
}

struct Timeline: View {
    @EnvironmentObject var ed: Editor
    let zoom: Double
    var body: some View {
        let all = ed.placed
        let end = max(ed.duration, 30)
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.frame(height: 22)
                ForEach(["Overlay", "Video", "Audio", "Subtitles"], id: \.self) { name in
                    Text(name).font(.caption).foregroundStyle(.secondary).frame(height: name == "Subtitles" ? 30 : 52)
                }
            }.frame(width: 72).padding(.vertical, 8)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 6) {
                    ruler(end)
                    lane(all.filter { $0.lane == .overlay }, .indigo, end)
                    lane(all.filter { $0.lane == .main }, .teal, end)
                    lane(all.filter { $0.lane == .audio }, .mint, end)
                    ZStack(alignment: .leading) {
                        ForEach(ed.cues) { s in
                            Text(s.text).font(.caption).lineLimit(1)
                                .frame(width: max(4, (s.end - s.start) * zoom - 2), height: 28)
                                .background(.orange.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                                .offset(x: s.start * zoom)
                                .onTapGesture { ed.seek(s.start) }
                        }
                    }.frame(width: end * zoom, height: 30, alignment: .leading)
                }
                .overlay(alignment: .topLeading) {
                    Playhead(clock: ed.clock, zoom: zoom)
                }
                .padding(8)
            }
        }.background(canvas)
    }
    func ruler(_ end: Double) -> some View {
        let step = zoom < 12 ? 30.0 : zoom < 45 ? 5.0 : 1.0
        return ZStack(alignment: .leading) {
            panel
            ForEach(Array(stride(from: 0, to: end, by: step)), id: \.self) { t in
                Text(clock(t)).font(.caption2).foregroundStyle(.secondary).offset(x: t * zoom + 3)
            }
        }
        .frame(width: end * zoom, height: 22)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { ed.player.pause(); ed.seek($0.location.x / zoom) })
    }
    func lane(_ items: [Clip], _ color: Color, _ end: Double) -> some View {
        ZStack(alignment: .leading) {
            panel.opacity(0.5)
            ForEach(items) { Block(clip: $0, color: color, zoom: zoom) }
        }.frame(width: end * zoom, height: 52, alignment: .leading)
    }
}

struct Block: View {
    @EnvironmentObject var ed: Editor
    let clip: Clip, color: Color, zoom: Double
    @GestureState private var drag = 0.0
    var body: some View {
        HStack(spacing: 6) {
            if let t = clip.thumb { Image(nsImage: t).resizable().scaledToFill().frame(width: 70, height: 50).clipped() }
            else { Image(systemName: "waveform").padding(.leading, 8) }
            Text(clip.url.lastPathComponent).font(.caption).lineLimit(1)
        }
        .frame(width: max(4, clip.length * zoom - 2), height: 50, alignment: .leading)
        .background(color.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white, lineWidth: ed.selected == clip.id ? 1.5 : 0))
        .contentShape(Rectangle())
        .onTapGesture { ed.selected = clip.id }
        .gesture(DragGesture(minimumDistance: 5)
            .updating($drag) { v, s, _ in if clip.lane != .main { s = v.translation.width } }
            .onEnded { v in
                guard clip.lane != .main, let i = ed.clips.firstIndex(where: { $0.id == clip.id }) else { return }
                ed.clips[i].at = max(0, clip.at + v.translation.width / zoom); ed.refresh()
            })
        .offset(x: clip.at * zoom + drag)
    }
}
