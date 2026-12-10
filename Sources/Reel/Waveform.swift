import SwiftUI
import AVFoundation

private let peaksPerSecond = 100.0
@MainActor private var waveCache: [URL: [Float]] = [:]

// Decodes off the main thread: mono 8 kHz, one peak every 10 ms
private func loadPeaks(_ url: URL) async -> [Float] {
    let asset = AVURLAsset(url: url)
    guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
          let reader = try? AVAssetReader(asset: asset) else { return [] }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8000, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
    reader.add(output)
    guard reader.startReading() else { return [] }
    var peaks: [Float] = [], peak: Float = 0, n = 0
    while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
        var data = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
        data.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
        for v in data {
            peak = max(peak, abs(Float(v)) / 32768); n += 1
            if n == 80 { peaks.append(peak); peak = 0; n = 0 }
        }
    }
    return peaks
}

struct Waveform: View {
    let url: URL, from: Double, zoom: Double
    let start: Double, width: Double   // the visible slice, in points inside the clip
    @State private var peaks: [Float] = []
    var body: some View {
        Canvas { g, size in
            var x = 0.0
            while x < size.width {
                let a = Int((from + (start + x) / zoom) * peaksPerSecond)
                let b = max(a + 1, Int((from + (start + x + 3) / zoom) * peaksPerSecond))
                if a >= 0, a < peaks.count {
                    let h = max(1, Double((peaks[a..<min(b, peaks.count)].max() ?? 0).squareRoot()) * size.height)
                    g.fill(Path(CGRect(x: x, y: (size.height - h) / 2, width: 2, height: h)), with: .color(.white.opacity(0.85)))
                }
                x += 3
            }
        }
        .frame(width: width).offset(x: start).allowsHitTesting(false)
        .task(id: url) {
            if let hit = waveCache[url] { peaks = hit; return }
            let result = await loadPeaks(url)
            waveCache[url] = result; peaks = result
        }
    }
}
