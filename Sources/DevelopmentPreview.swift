import SwiftUI
import ImageIO

struct PrintFrame: Identifiable {
    let id = UUID()
    let image: CGImage
    let ratio: CGFloat?
    var panoramic: Bool { abs((ratio ?? 0) - 24.0 / 65) < 0.00001 }

    static func thumbnail(_ data: Data, limit: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

// Render the same downsampled exposure in both layers. No export path or live
// camera buffer is affected by this display-only negative-to-print transition.
struct DevelopmentPreview: View {
    let frame: PrintFrame
    let finished: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var developed = false
    @State private var leaving = false

    private var printImage: some View {
        Image(decorative: frame.image, scale: 1).resizable().scaledToFill()
    }

    var body: some View {
        GeometryReader { proxy in
            let size = Framing.fit(proxy.size, ratio: frame.ratio)
            ZStack {
                printImage
                    .saturation(developed ? 1 : 0.15)
                    .contrast(developed ? 1 : 0.68)
                if !reduced {
                    printImage.colorInvert()
                        .colorMultiply(Color(red: 1, green: 0.76, blue: 0.55))
                        .saturation(0.78)
                        .opacity(developed ? 0 : 1)
                }
            }
            .frame(width: size.width, height: size.height).clipped()
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            .opacity(leaving ? 0 : 1)
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        .task {
            let panoramic = frame.panoramic
            do {
                if !reduced { try await Task.sleep(nanoseconds: panoramic ? 180_000_000 : 90_000_000) }
                let duration: Double = reduced ? 0 : panoramic ? 0.64 : 0.38
                withAnimation(.easeInOut(duration: duration)) { developed = true }
                try await Task.sleep(nanoseconds: UInt64((duration + (reduced ? 0.14 : 0.23)) * 1e9))
                withAnimation(.easeOut(duration: 0.16)) { leaving = true }
                try await Task.sleep(nanoseconds: 170_000_000)
                finished()
            } catch { return }
        }
    }
}

struct ShutterCurtain: View {
    let pulse: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var closed = false
    var body: some View {
        Color.black.opacity(closed ? 0.68 : 0)
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: pulse) { _ in
                guard !reduced else { return }
                closed = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) {
                    withAnimation(.easeOut(duration: 0.13)) { closed = false }
                }
            }
    }
}
