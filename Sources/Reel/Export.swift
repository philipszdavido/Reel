import SwiftUI
import AVFoundation

enum ExportFormat: String, CaseIterable, Identifiable {
    case landscape = "Landscape 16:9", portrait = "Portrait 9:16", tiktok = "TikTok", instagram = "Instagram Reels",
         facebook = "Facebook Reels", x = "X (Twitter)", whatsapp = "WhatsApp Status"
    var id: Self { self }
    var size: CGSize { self == .landscape ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920) }
    var partLength: Double? { self == .whatsapp ? 60 : nil }
}

extension Editor {
    func detachAudio() {
        guard let c = placed.first(where: { $0.id == selected && $0.lane != .audio }) else { return }
        Task {
            let tracks = (try? await asset(c.url).loadTracks(withMediaType: .audio)) ?? []
            guard !tracks.isEmpty, c.volume > 0, let i = clips.firstIndex(where: { $0.id == c.id }) else {
                status = "This clip has no audio to detach."; return
            }
            let a = Clip(url: c.url, lane: .audio, from: c.from, to: c.to, full: c.full, at: c.at, volume: c.volume)
            clips[i].volume = 0; clips.append(a); selected = a.id; refresh()
        }
    }

    func export() {
        guard busy == nil, duration > 0 else { return }
        let target = format
        let p = NSSavePanel(); p.allowedContentTypes = [.mpeg4Movie]; p.nameFieldStringValue = "\(target.rawValue).mp4"
        guard p.runModal() == .OK, let url = p.url else { return }
        busy = "Exporting"; progress = 0; cancelled = false; player.pause()
        let lines = cues, text = srt
        Task {
            let fm = FileManager.default
            var temps: [URL] = []
            defer { temps.forEach { try? fm.removeItem(at: $0) }; busy = nil }
            do {
                let (comp, vc, mix) = try await compose()
                if let vc, !lines.isEmpty { burn(lines, into: vc) }
                let total = comp.duration.seconds
                let length = target.partLength ?? total
                let count = max(1, Int(ceil((total - 0.05) / length)))
                let base = url.deletingPathExtension()
                let outputs = count == 1 ? [url] : (1...count).map { URL(fileURLWithPath: "\(base.path)-\($0).mp4") }
                let sources = Set(clips.map { $0.url.standardizedFileURL })
                guard !outputs.contains(where: { sources.contains($0.standardizedFileURL) }),
                      count == 1 || !outputs.contains(where: { fm.fileExists(atPath: $0.path) }) else {
                    status = "Choose another name. Those files already exist or are in use."; return
                }
                for n in 0..<count {
                    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
                    temps.append(temp)
                    let range = CMTimeRange(start: cm(Double(n) * length), end: cm(min(total, Double(n + 1) * length)))
                    try await write(comp, preset: AVAssetExportPresetHighestQuality, type: .mp4, to: temp,
                                    video: vc, mix: mix, range: count == 1 ? nil : range)
                }
                for (temp, out) in zip(temps, outputs) {
                    if fm.fileExists(atPath: out.path) { _ = try fm.replaceItemAt(out, withItemAt: temp) }
                    else { try fm.moveItem(at: temp, to: out) }
                }
                if !lines.isEmpty && count == 1 { try text.write(to: base.appendingPathExtension("srt"), atomically: true, encoding: .utf8) }
                status = count > 1 ? "Exported \(count) parts."
                    : target == .x && total > 140 ? "Exported. Over 2:20, which some X accounts can’t post." : "Exported \(url.lastPathComponent)"
            } catch { status = cancelled ? "Export cancelled." : "Export failed: \(error.localizedDescription)" }
        }
    }
}

struct ExportButton: View {
    @EnvironmentObject var ed: Editor
    @State private var open = false
    var body: some View {
        Button(ed.format.rawValue + "  ⌄") { open.toggle() }.help("Choose the format")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ExportFormat.allCases) { f in
                        Button((f == ed.format ? "● " : "○ ") + f.rawValue) { ed.format = f }
                    }
                    Divider()
                    Button(ed.chrome ? "App overlay: On" : "App overlay: Off") { ed.chrome.toggle() }
                    Button(ed.fill ? "Frame: Fill (crop)" : "Frame: Fit (bars)") { ed.fill.toggle() }
                }.buttonStyle(Flat()).padding(10).frame(width: 190, alignment: .leading)
            }
        Button("Export") { ed.export() }.buttonStyle(Flat(filled: true)).disabled(ed.duration == 0)
    }
}
