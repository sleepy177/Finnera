import SwiftUI

// Public signatures documented at
// https://developer.apple.com/documentation/avfoundation/registering-a-camera-capture-accessory-on-iphone-duo
// Type-check only with the corresponding device SDK. Reuse the live frame
// stream. Never expose the library, location, focus aids or a previous shot.
#if FINNERA_DUO_SDK
@available(iOS 27.1, *)
struct SubjectPreview: View {
    @ObservedObject var camera: Camera
    let ratio: CGFloat?
    let countdown: Int

    var body: some View {
        GeometryReader { geo in
            let size = Framing.fit(geo.size, ratio: ratio)
            ZStack {
                Color.black
                if camera.ready, let frame = camera.subjectFrame {
                    Image(decorative: frame, scale: 1).resizable().scaledToFill()
                        .frame(width: size.width, height: size.height).clipped()
                }
                if countdown > 0 {
                    Text("\(countdown)").font(.system(size: 64, weight: .semibold, design: .rounded))
                }
                if camera.recording && !camera.paused {
                    Circle().fill(Color.red).frame(width: 14, height: 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding()
                }
            }.foregroundColor(.white)
        }
    }
}
#endif
