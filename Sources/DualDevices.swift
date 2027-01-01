import AVFoundation

/// Never assume that two cameras available separately can run together.
struct DualDevices {
    let rear: AVCaptureDevice
    let front: AVCaptureDevice

    static func discover() -> [DualDevices] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTrueDepthCamera],
            mediaType: .video, position: .unspecified)
        let sets = discovery.supportedMultiCamDeviceSets
        let devices = discovery.devices.filter { camera in
            camera.formats.contains { $0.isMultiCamSupported }
        }
        var matches = [DualDevices]()
        for rear in devices where rear.position == .back {
            for front in devices where front.position == .front {
                if sets.contains(where: { $0.contains(rear) && $0.contains(front) }) {
                    matches.append(DualDevices(rear: rear, front: front))
                }
            }
        }
        return matches
    }

    // Set the frame duration on the input as well as the device. MultiCam
    // estimates hardwareCost from the format's maximum rate otherwise.
    static func configure(_ input: AVCaptureDeviceInput, width: Int32, fps: Int32) -> Bool {
        let device = input.device
        let duration = CMTime(value: 1, timescale: fps)
        let formats = device.formats.filter { format in
            guard format.isMultiCamSupported else { return false }
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return size.width <= width && size.height <= 1080 &&
                format.videoSupportedFrameRateRanges.contains { $0.minFrameDuration <= duration && duration <= $0.maxFrameDuration }
        }
        guard let chosen = formats.max(by: {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width <
            CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
        }) else { return false }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.activeFormat = chosen
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            input.videoMinFrameDurationOverride = duration
            return true
        } catch { return false }
    }
}
