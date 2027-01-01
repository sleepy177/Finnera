# Finnera
Independent native iPhone-only iOS camera, deployment iOS 15.0. iOS 26+ native Liquid Glass and soft scroll edge effects; older systems use native material and floating dock. Concentric shapes, equal insets, compact controls, 44pt touch targets. Local-only camera and image processing. No paid APIs, no simulator without authorization. Do not modify FocusClock or FormatFlow. Deliver one unsigned device IPA; distinguish implemented features from planned features. Never claim device validation without evidence.

Support iPhone Duo inner/outer displays and resizing, side controls for compact height, safe areas and fold reserved regions using current SDK when available. No dedicated iPad layout. Preserve capture state across resizing. Never use simulator without authorization. Apple reference: https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo

## Duo acceptance requirements
- Closed outer display: compact side shutter rail; unfolded: adaptive full viewfinder; tabletop: upper preview and lower controls; book: preview and controls on opposite sides. Use ArrangementView overlay where available, with reservedRegions for individual controls. Preserve capture state across poses; avoid fixed device dimensions.
- Offer explicit opt-in outer-display subject preview via SceneAccessories, rear-camera selfie, virtual front camera and direction-aware physical lens selection using DeviceDescriptor. No second capture session for subject preview.
- Support dynamic sensor aspect ratio, independent preview/capture rotation, mirroring, and hardware-gated MultiCam still/video composition. Disable unavailable actions with clear feedback. Preserve iOS 15 compatibility.
- Validate SDK signatures against installed SDK, device Release build, and physical-device pose transitions before marking any feature complete. No simulator.
- Official references: https://developer.apple.com/documentation/technologyoverviews/preparing-your-app-for-iphone-duo ; https://developer.apple.com/videos/play/tech-talks/111465/ ; https://developer.apple.com/documentation/avfoundation/registering-a-camera-capture-accessory-on-iphone-duo
