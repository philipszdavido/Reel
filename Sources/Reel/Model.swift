import AVFoundation
import Combine
import AppKit
import Speech
import UniformTypeIdentifiers

enum Lane: String, Codable { case main, overlay, audio }

struct Clip: Identifiable, Codable, Equatable {
    var id = UUID()
    var url: URL, lane: Lane
    var from = 0.0, to: Double, full: Double
    var at = 0.0            // timeline position (overlay/audio; computed for main)
    var volume = 1.0
    var thumb: NSImage?
    enum CodingKeys: String, CodingKey { case id, url, lane, from, to, full, at, volume }
    var length: Double { to - from }
    // Thumbnails are not part of the edit, so undo ignores them
    static func == (a: Clip, b: Clip) -> Bool {
        a.id == b.id && a.url == b.url && a.lane == b.lane && a.from == b.from && a.to == b.to && a.at == b.at && a.volume == b.volume
    }
}
struct Sub: Identifiable, Codable, Equatable { var id = UUID(); var start, end: Double; var text: String; var clip: UUID? = nil }   // with a clip, times are source times

func cm(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

@MainActor final class Editor: ObservableObject {
    @Published var clips: [Clip] = []
    @Published var subs: [Sub] = []
    @Published var selected: UUID?
    let clock = PlayState()
    var time: Double { get { clock.time } set { clock.time = newValue } }
    var target: CMTime?, seeking = false, peeking: URL?
    var assets: [URL: AVURLAsset] = [:]
    @Published var duration = 0.0
    @Published var status = ""
    @Published var busy: String?
    @Published var progress = 0.0
    var session: AVAssetExportSession?
    var speech: SFSpeechRecognitionTask?
    var cancelled = false
    var past: [Snapshot] = [], future: [Snapshot] = []
    var current = Snapshot()
    var watchers: [AnyCancellable] = []
    let player = AVPlayer()
    private var generation = 0

    init() {
        player.addPeriodicTimeObserver(forInterval: cm(0.05), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                let playing = self.player.rate != 0
                if playing { self.time = t.seconds }
                if self.clock.playing != playing { self.clock.playing = playing }
            }
        }
        restore()
    }

    // Main clips play back to back
    var placed: [Clip] {
        var t = 0.0
        return clips.map { c in
            var c = c
            if c.lane == .main { c.at = t; t += c.length }
            return c
        }
    }

    func pick(_ types: [UTType]) -> URL? {
        let p = NSOpenPanel(); p.allowedContentTypes = types
        return p.runModal() == .OK ? p.url : nil
    }

    func load(_ url: URL, _ lane: Lane) async throws -> Clip {
        let asset = AVURLAsset(url: url)
        let (length, playable, drm) = try await asset.load(.duration, .isPlayable, .hasProtectedContent)
        let d = length.seconds
        guard playable, !drm, d.isFinite, d > 0.1 else { throw CocoaError(.fileReadCorruptFile) }
        var c = Clip(url: url, lane: lane, to: d, full: d)
        if lane != .audio { c.thumb = await thumbnail(url) }
        return c
    }

    func thumbnail(_ url: URL) async -> NSImage? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 160, height: 90)
        guard let i = try? await g.image(at: cm(0.1)).image else { return nil }
        return NSImage(cgImage: i, size: .zero)
    }

    func replace() {
        guard let old = clips.first(where: { $0.id == selected }),
              let url = pick(old.lane == .audio ? [.audio] : [.movie]) else { return }
        Task {
            guard var c = try? await load(url, old.lane), let i = clips.firstIndex(where: { $0.id == old.id })
            else { status = "Couldn't open that file."; return }
            c.to = min(c.full, old.length); c.at = old.at; c.volume = old.volume
            subs.removeAll { $0.clip == old.id }; clips[i] = c; selected = c.id; refresh()
        }
    }

    func split() {
        let all = placed
        let hit = { (c: Clip) in self.time > c.at + 0.05 && self.time < c.at + c.length - 0.05 }
        guard let c = all.first(where: { $0.id == selected && hit($0) }) ?? all.first(where: { $0.lane == .main && hit($0) }),
              let i = clips.firstIndex(where: { $0.id == c.id }) else { return }
        let cut = c.from + time - c.at
        var b = Clip(url: c.url, lane: c.lane, from: cut, to: c.to, full: c.full, at: time, volume: c.volume, thumb: c.thumb)
        b.at = time
        clips[i].to = cut
        for k in subs.indices where subs[k].clip == c.id && (subs[k].start + subs[k].end) / 2 >= cut { subs[k].clip = b.id }
        clips.insert(b, at: i + 1); selected = b.id; refresh()
    }

    func delete() { subs.removeAll { $0.clip != nil && $0.clip == selected }; clips.removeAll { $0.id == selected }; selected = nil; refresh() }

    func move(_ step: Int) {
        let ids = clips.indices.filter { clips[$0].lane == .main }
        guard let k = ids.firstIndex(where: { clips[$0].id == selected }), ids.indices.contains(k + step) else { return }
        clips.swapAt(ids[k], ids[k + step]); refresh()
    }

    func seek(_ s: Double) {
        time = max(0, min(s, duration))
        chase(cm(time))
    }
    // One seek in flight at a time; only the newest request is kept
    func chase(_ t: CMTime) { target = t; if !seeking { step() } }
    private func step() {
        guard let t = target else { seeking = false; return }
        target = nil; seeking = true
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.step() }
        }
    }
    func asset(_ url: URL) -> AVURLAsset {
        if let a = assets[url] { return a }
        let a = AVURLAsset(url: url); assets[url] = a; return a
    }
    // Shows the source frame while a trim slider moves
    func peek(_ url: URL, _ t: Double) {
        if peeking != url {
            generation += 1; peeking = url; player.pause()
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset(url)))
        }
        chase(cm(t))
    }
    func toggle() {
        if player.rate != 0 { player.pause() }
        else { if time >= duration - 0.1 { seek(0) }; player.play() }
    }

    func compose() async throws -> (AVMutableComposition, AVMutableVideoComposition?, AVMutableAudioMix) {
        let comp = AVMutableComposition()
        let size = CGSize(width: 1920, height: 1080)
        var layers: [AVMutableVideoCompositionLayerInstruction] = []
        var mix: [AVMutableAudioMixInputParameters] = []
        var mainV: AVMutableCompositionTrack?, mainA: AVMutableCompositionTrack?
        var mainLayer: AVMutableVideoCompositionLayerInstruction?
        let all = placed
        // Overlays first so they draw on top; newest is topmost
        let ordered = all.filter { $0.lane == .overlay }.reversed() + all.filter { $0.lane != .overlay }

        for c in ordered {
            let asset = self.asset(c.url)
            let range = CMTimeRange(start: cm(c.from), end: cm(c.to))
            let main = c.lane == .main
            if c.lane != .audio, let src = try await asset.loadTracks(withMediaType: .video).first {
                guard let track = (main ? mainV : nil) ?? comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileReadUnknown) }
                try track.insertTimeRange(range, of: src, at: cm(c.at))
                let (natural, pref) = try await src.load(.naturalSize, .preferredTransform)
                let r = CGRect(origin: .zero, size: natural).applying(pref)
                let s = min(size.width / r.width, size.height / r.height) * (c.lane == .overlay ? 0.35 : 1)
                let x = c.lane == .overlay ? size.width - r.width * s - 40 : (size.width - r.width * s) / 2
                let y = c.lane == .overlay ? 40 : (size.height - r.height * s) / 2
                let t = pref.concatenating(.init(translationX: -r.minX, y: -r.minY))
                    .concatenating(.init(scaleX: s, y: s)).concatenating(.init(translationX: x, y: y))
                let layer = (main ? mainLayer : nil) ?? AVMutableVideoCompositionLayerInstruction(assetTrack: track)
                layer.setTransform(t, at: cm(c.at))
                if main { mainV = track; if mainLayer == nil { mainLayer = layer; layers.append(layer) } }
                else { layers.append(layer) }
            }
            if let src = try await asset.loadTracks(withMediaType: .audio).first {
                guard let track = (main ? mainA : nil) ?? comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileReadUnknown) }
                try track.insertTimeRange(range, of: src, at: cm(c.at))
                if main { mainA = track }
                let p = mix.first { $0.trackID == track.trackID } ?? {
                    let p = AVMutableAudioMixInputParameters(track: track); mix.append(p); return p }()
                p.setVolume(Float(c.volume), at: cm(c.at))
            }
        }
        let audioMix = AVMutableAudioMix(); audioMix.inputParameters = mix
        guard !layers.isEmpty else { return (comp, nil, audioMix) }
        let ins = AVMutableVideoCompositionInstruction()
        ins.timeRange = CMTimeRange(start: .zero, duration: comp.duration)
        ins.layerInstructions = layers
        let vc = AVMutableVideoComposition()
        vc.renderSize = size; vc.frameDuration = CMTime(value: 1, timescale: 30)
        vc.instructions = [ins]
        return (comp, vc, audioMix)
    }

    func refresh() {
        peeking = nil; generation += 1; let g = generation
        Task {
            do {
                let (comp, vc, mix) = try await compose()
                guard g == generation else { return }
                let item = AVPlayerItem(asset: comp)
                item.videoComposition = vc; item.audioMix = mix
                player.replaceCurrentItem(with: item)
                duration = comp.duration.seconds
                seek(time)
            } catch { status = "Preview failed: \(error.localizedDescription)" }
        }
    }

    func write(_ asset: AVAsset, preset: String, type: AVFileType, to url: URL,
               video: AVVideoComposition?, mix: AVAudioMix?, range: CMTimeRange? = nil) async throws {
        guard let s = AVAssetExportSession(asset: asset, presetName: preset) else { throw CocoaError(.fileWriteUnknown) }
        try? FileManager.default.removeItem(at: url)
        s.outputURL = url; s.outputFileType = type; s.videoComposition = video; s.audioMix = mix
        if let range { s.timeRange = range }
        session = s; defer { session = nil }
        if cancelled { throw CancellationError() }
        let poll = Task { @MainActor in
            while !Task.isCancelled { progress = Double(s.progress); try? await Task.sleep(for: .milliseconds(200)) }
        }
        defer { poll.cancel() }
        await s.export()
        if cancelled { throw CancellationError() }
        guard s.status == .completed else { throw s.error ?? CocoaError(.fileWriteUnknown) }
    }

    func transcribe() {
        guard busy == nil else { return }
        busy = "Generating subtitles"; progress = 0; cancelled = false; player.pause()
        SFSpeechRecognizer.requestAuthorization { auth in
            Task { @MainActor in
                guard auth == .authorized else { self.busy = nil; self.status = "Allow Speech Recognition in System Settings, Privacy & Security."; return }
                do { try await self.recognize() }
                catch { self.status = self.cancelled ? "Cancelled." : "Subtitles failed: \(error.localizedDescription)" }
                self.busy = nil
            }
        }
    }

    // Transcribes the selected clip, or every video clip
    private func recognize() async throws {
        guard let rec = SFSpeechRecognizer(), rec.isAvailable, rec.supportsOnDeviceRecognition else {
            status = "On-device speech recognition is unavailable. Turn on Dictation and retry."; return
        }
        let chosen = clips.filter { $0.id == selected }
        let list = chosen.isEmpty ? clips.filter { $0.lane == .main } : chosen
        var added = 0
        for (n, c) in list.enumerated() {
            progress = Double(n) / Double(list.count)
            let source = asset(c.url)
            if try await source.loadTracks(withMediaType: .audio).isEmpty { continue }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            defer { try? FileManager.default.removeItem(at: url) }
            try await write(source, preset: AVAssetExportPresetAppleM4A, type: .m4a, to: url, video: nil, mix: nil,
                            range: CMTimeRange(start: cm(c.from), end: cm(c.to)))
            let req = SFSpeechURLRecognitionRequest(url: url)
            req.requiresOnDeviceRecognition = true; req.addsPunctuation = true
            let words: [SFTranscriptionSegment] = try await withCheckedThrowingContinuation { done in
                var all: [SFTranscriptionSegment] = [], finished = false
                speech = rec.recognitionTask(with: req) { result, error in
                    guard !finished else { return }
                    if let r = result, r.speechRecognitionMetadata != nil || r.isFinal {
                        let last = all.last?.timestamp ?? -1
                        all += r.bestTranscription.segments.filter { $0.timestamp > last }
                    }
                    if result?.isFinal == true { finished = true; done.resume(returning: all) }
                    else if let error { finished = true
                        if all.isEmpty { done.resume(throwing: error) } else { done.resume(returning: all) } }
                }
            }
            if cancelled { throw CancellationError() }
            var out: [Sub] = [], count = 0
            for w in words {
                let start = c.from + w.timestamp, end = start + w.duration
                if let l = out.last, count < 7, start - l.end < 0.8 {
                    out[out.count - 1].end = end; out[out.count - 1].text += " " + w.substring; count += 1
                } else { out.append(Sub(start: start, end: end, text: w.substring, clip: c.id)); count = 1 }
            }
            if !out.isEmpty {
                subs.removeAll { $0.clip == c.id && $0.start < c.to && $0.end > c.from }
                subs += out; added += out.count
            }
        }
        status = added == 0 ? "No speech found." : "Added \(added) subtitles."
    }

    func export() {
        guard busy == nil, duration > 0 else { return }
        let p = NSSavePanel(); p.allowedContentTypes = [.mpeg4Movie]; p.nameFieldStringValue = "Edit.mp4"
        guard p.runModal() == .OK, let url = p.url else { return }
        guard !clips.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else {
            status = "Choose a different name. That file is used in this project."; return
        }
        busy = "Exporting"; progress = 0; cancelled = false; player.pause()
        let lines = cues, text = srt
        Task {
            let fm = FileManager.default
            let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
            defer { try? fm.removeItem(at: temp); busy = nil }
            do {
                let (comp, vc, mix) = try await compose()
                if let vc, !lines.isEmpty { burn(lines, into: vc) }
                try await write(comp, preset: AVAssetExportPresetHighestQuality, type: .mp4, to: temp, video: vc, mix: mix)
                // The old file is only replaced once the new one is complete
                if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: temp) }
                else { try fm.moveItem(at: temp, to: url) }
                if !lines.isEmpty { try text.write(to: url.deletingPathExtension().appendingPathExtension("srt"), atomically: true, encoding: .utf8) }
                status = "Exported \(url.lastPathComponent)"
            } catch { status = cancelled ? "Export cancelled." : "Export failed: \(error.localizedDescription)" }
        }
    }

    private func burn(_ subs: [Sub], into vc: AVMutableVideoComposition) {
        let frame = CGRect(origin: .zero, size: vc.renderSize)
        let parent = CALayer(), video = CALayer()
        parent.frame = frame; video.frame = frame; parent.addSublayer(video)
        for s in subs {
            let t = CATextLayer()
            t.string = s.text; t.fontSize = 48; t.alignmentMode = .center; t.isWrapped = true
            t.frame = CGRect(x: 160, y: 50, width: frame.width - 320, height: 130)
            t.shadowOpacity = 1; t.shadowRadius = 4; t.shadowOffset = .zero; t.opacity = 0
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 1
            a.beginTime = s.start == 0 ? AVCoreAnimationBeginTimeAtZero : s.start
            a.duration = max(0.1, s.end - s.start); a.isRemovedOnCompletion = false
            t.add(a, forKey: "show"); parent.addSublayer(t)
        }
        vc.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: video, in: parent)
    }

    var srt: String {
        func f(_ s: Double) -> String {
            let ms = Int(s * 1000)
            return String(format: "%02d:%02d:%02d,%03d", ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
        }
        return cues.enumerated().map { "\($0 + 1)\n\(f($1.start)) --> \(f($1.end))\n\($1.text)\n" }.joined(separator: "\n")
    }
}
