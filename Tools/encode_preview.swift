// Turns a simulator screen recording into an App Store App Preview: scaled (and centre-cropped) to the
// exact size App Store Connect wants, a constant 30 fps H.264, trimmed to a length, with a silent stereo
// AAC track (previews without an audio track can be refused).
// An optional top crop (fraction of the height) removes the iPhone simulator's Dynamic Island, which its
// recordings include even with --mask=ignored.
// Usage: swift Tools/encode_preview.swift <in.mov> <out.mp4> <width> <height> <start seconds> <length seconds> [top crop]
import AVFoundation
import Foundation

let args = CommandLine.arguments
guard args.count == 7 || args.count == 8, let width = Double(args[3]), let height = Double(args[4]),
      let start = Double(args[5]), let length = Double(args[6]) else {
    FileHandle.standardError.write("Usage: encode_preview.swift in.mov out.mp4 width height start length [top crop]\n".data(using: .utf8)!)
    exit(2)
}
let topCrop = args.count == 8 ? Double(args[7]) ?? 0 : 0
let input = URL(fileURLWithPath: args[1]), output = URL(fileURLWithPath: args[2])
let size = CGSize(width: width, height: height)
let fps: Int32 = 30

func fail(_ message: String) -> Never {
    FileHandle.standardError.write("\(message)\n".data(using: .utf8)!)
    exit(1)
}

/// A silent stereo 44.1 kHz file of the given length, to borrow an audio track from.
func silence(seconds: Double) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("silence-\(UUID().uuidString).caf")
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let frames = AVAudioFrameCount(seconds * 44_100) + 44_100
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames      // zero-filled
    try file.write(from: buffer)
    return url
}

let semaphore = DispatchSemaphore(value: 0)
Task {
    do {
        let asset = AVURLAsset(url: input)
        guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else { fail("No video track in \(input.path)") }
        let duration = try await asset.load(.duration).seconds
        guard start + length <= duration + 0.05 else {
            fail(String(format: "Recording is %.1fs, too short for %.1fs from %.1fs", duration, length, start))
        }
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                duration: CMTime(seconds: length, preferredTimescale: 600))

        let composition = AVMutableComposition()
        let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try video.insertTimeRange(range, of: sourceVideo, at: .zero)

        let silentAsset = AVURLAsset(url: try silence(seconds: length))
        let silentTrack = try await silentAsset.loadTracks(withMediaType: .audio).first!
        let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try audio.insertTimeRange(CMTimeRange(start: .zero, duration: range.duration), of: silentTrack, at: .zero)

        // Fill the frame with what is left after the top crop, centred (cropping the slight aspect difference).
        let natural = try await sourceVideo.load(.naturalSize)
        let preferred = try await sourceVideo.load(.preferredTransform)
        let oriented = natural.applying(preferred)
        let source = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        let kept = source.height * (1 - topCrop)
        let scale = max(size.width / source.width, size.height / kept)
        let offset = CGPoint(x: (size.width - source.width * scale) / 2,
                             y: (size.height - kept * scale) / 2 - source.height * topCrop * scale)
        let transform = preferred
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: offset.x, y: offset.y))

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        layer.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: range.duration)
        instruction.layerInstructions = [layer]
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = size
        videoComposition.frameDuration = CMTime(value: 1, timescale: fps)
        videoComposition.instructions = [instruction]

        try? FileManager.default.removeItem(at: output)
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            fail("Can't export")
        }
        export.videoComposition = videoComposition
        export.outputURL = output
        export.outputFileType = .mp4
        await export.export()
        guard export.status == .completed else { fail("Export failed: \(export.error?.localizedDescription ?? "unknown")") }
        print(output.path)
    } catch {
        fail("\(error)")
    }
    semaphore.signal()
}
semaphore.wait()
