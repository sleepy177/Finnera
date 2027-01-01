import Foundation
import CoreGraphics

for size in [CGSize(width: 4032, height: 3024), CGSize(width: 3024, height: 4032),
             CGSize(width: 1179, height: 2556), CGSize(width: 6144, height: 4608)] {
    let bounds = CGRect(origin: CGPoint(x: 17, y: 5), size: size)
    assert(Framing.fit(size, ratio: nil) == size)
    let ratios: [CGFloat] = [1, 0.75, 0.6666666666666666, 0.5625, 0.36923076923076925]
    for ratio in ratios {
        let rect = Framing.crop(bounds, ratio: ratio)
        assert(bounds.contains(rect))
        assert(abs(rect.midX - bounds.midX) <= 0.5 && abs(rect.midY - bounds.midY) <= 0.5)
        let short = min(rect.width, rect.height), long = max(rect.width, rect.height)
        assert(abs(short - long * ratio) < 1)
        if ratio == ratios.last! { assert(short * 65 == long * 24) }
    }
}
print("Framing tests passed")

// Native macOS host checks. No iOS runtime or camera session is involved.
import AVFoundation
import CoreImage

func testRecording() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")

    let recorder = try MovieRecorder(url: url, hevc: false, sound: false)
    let bounds = CGRect(x: 0, y: 0, width: 320, height: 240)
    let source = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: bounds)
    let context = CIContext(options: [.useSoftwareRenderer: true])
    for frame in 0..<16 {
        if frame == 6 { recorder.paused = true }
        if frame == 9 { recorder.paused = false }
        let time = CMTime(value: Int64(frame + (frame < 9 ? 0 : 90)), timescale: 30)
        let graded = Emulsion.texture(source, digital: frame >= 9, amount: 0.75)
        assert(graded.extent == bounds)
        try recorder.append(graded, time: time, context: context)
        Thread.sleep(forTimeInterval: 0.035)
    }
    assert(recorder.elapsed > 0 && recorder.elapsed < 0.6)
    let done = DispatchSemaphore(value: 0)
    recorder.finish { error in
        if let error { fatalError(error.localizedDescription) }
        done.signal()
    }
    assert(done.wait(timeout: .now() + 20) == .success)
    return url
}
let url = try testRecording()
defer { try? FileManager.default.removeItem(at: url) }
let asset = AVURLAsset(url: url)
let tracks = try await asset.loadTracks(withMediaType: .video)
assert(tracks.count == 1)
let size = try await tracks[0].load(.naturalSize)
let duration = try await asset.load(.duration)
assert(size == CGSize(width: 320, height: 240))
assert(duration.seconds > 0 && duration.seconds < 0.7)
print("Native H.264 and pause check passed", duration.seconds)
