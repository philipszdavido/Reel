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
        .windowStyle(.hiddenTitleBar)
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
        Button(action: action) { Label(title, systemImage: icon) }.buttonStyle(Flat()).help(title)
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
                ExportButton()
            }.padding(.leading, 84).padding(.trailing, 16).frame(height: 48).background(panel)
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
                Tool(title: "Detach audio", icon: "waveform.badge.minus") { ed.detachAudio() }.disabled(ed.selected == nil)
                Tool(title: "Cut out", icon: "rectangle.split.3x1") { ed.cutOut() }.disabled(ed.markedClip == nil)
                Tool(title: "Keep selection", icon: "crop") { ed.keepSelection() }.disabled(ed.markedClip == nil)
                Tool(title: "Replace", icon: "arrow.triangle.2.circlepath") { ed.replace() }.disabled(ed.selected == nil)
                Tool(title: "Delete", icon: "trash") { ed.delete() }.disabled(ed.selected == nil)
                Spacer()
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                FlatSlider(value: Binding(get: { log(zoom) }, set: { zoom = exp($0) }), range: log(4.0)...log(2200.0)).frame(width: 150)
            }.padding(.horizontal, 16).frame(height: 38).background(panel)
            Timeline(zoom: zoom).frame(height: 264)
        }
        .background(Color.black).tint(.teal).buttonStyle(Flat()).ignoresSafeArea(edges: .top)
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
                guard ed.busy == nil, !(NSApp.keyWindow?.firstResponder is NSTextView) else { return e }
                switch e.keyCode {
                case 49: ed.toggle()
                case 51, 117: ed.deleteKey()
                default: return e
                }
                return nil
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
            Player(player: ed.player).aspectRatio(ed.format.size.width / ed.format.size.height, contentMode: .fit)
                .overlay { Screen() }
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
                    MarkSliders(clip: c)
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

