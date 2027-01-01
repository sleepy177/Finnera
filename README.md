# Finnera

Native iPhone camera for iOS 17 and later. The Device IPA workflow generates the project with XcodeGen, selects the newest installed device SDK, builds Release for generic iOS and uploads a single unsigned Finnera.ipa inside Finnera-IPA. Extract it before signing with Sideloadly.

## Capture and feedback

- Use the shooting menu for XPan 65:24, timed capture, three-shot auto-save, supported HDR/night brackets and video format settings. The three-shot series waits for each save before capturing another frame. Keep the current draft if a save fails.
- Film development, haptics and style shutter sounds have separate switches. Development uses a thumbnail of the captured result. XPan takes precedence over the film and CCD sound families. These short original sound effects do not emulate a measured model, alter system shutter policy or enter the movie pipeline. Live Photos skip the extra sound.
- Tap to meter, hold for single-shot AF/AE, drag vertically to adjust EV, swipe horizontally to change modes and pinch to zoom. Pro controls include preview-only peaking and clipping, Vision-based face smoothing and software background blur.
- The editor works from the original or the fused master. Re-editable settings persist with the pending draft. Saving to Photos clears that draft. Journal entries are separate local files. Search the text including #tags. Close the editor to save, or use Save Draft. Cloud sync is unavailable in this unsigned configuration.

## Journals

Open 手帐 beside the shooting modes for a freeform board. Tap the title to browse drafts or create a new one. Search includes text objects and #tags. Use the top-right menu to rename, save an empty draft or export a flattened copy to Photos. Export includes objects beyond the viewport and PencilKit strokes on black, with a 4096 px long-edge limit. The editing grid and handles are omitted. The zoom menu recenters content or returns to the origin.

The separate 影像手账 editor in photo review and settings keeps the existing collage format. Saved Finnera captures also have local App 内照片 copies. Deleting a board leaves those copies and Photos assets intact.

Run the portable board checks with `swiftc Sources/JournalBoardModel.swift Tests/JournalBoardTests.swift -o journal-tests && ./journal-tests`. On a device, reopen legacy drafts, pan and pinch while drawing, edit multiline text, undo across strokes and photos, and compare rotated crops and ink against the exported copy. Check permission denial and a failed save before switching boards.

## Camera controls to check on an iPhone

- Tap each lens stop, long-press for the dial, then pinch on the central image. Only touches inside the free viewfinder should meter. Repeat with XPan, the pro panel and both landscape orientations. Verify the camera selector, flash, Live Photo, dual and settings controls fit across the top at 320 pt. Pro and styles flank the shooting modes.
- Open dual capture. The shutter should unlock only after frames from both cameras arrive. Pinch the main picture for lens zoom. Drag or pinch the inset to reposition or resize it. Double-tap the inset to exchange cameras. Switch to split and pinch each side independently. Check zoom and alignment in saved photos and movies with and without a style.
- Visit Photos or the journal for longer than five seconds, then dismiss. Ensure the dual layout returns and both feeds resume. Repeat the switch between single and dual, including with a warm device. Note any displayed failure reason and device model. Verify that a hardware budget failure or an interrupted feed returns to single capture.

## Verification and next entry points

Run Device IPA on main. Read the detected SDK and test results before interpreting the build. The macOS host checks exercise framing and synthetic Core Image frames written to an H.264 movie with a pause. Tests/check_ipa.py checks the archive, executable, icon, device family, permission strings, translations and sound resources. No simulator is involved.

- The inspected hosted image has SDK 26.5 at most. This is a compatibility build. The FINNERA_DUO_SDK path uses Apple’s documented ArrangementView overlay and opt-in CameraCaptureAccessory. It is excluded from 26.5 builds. Its signatures still require a 27.1+ build and device validation. No validated fold-state or exterior screen behavior. Verify reserved regions and rotation on real hardware.
- Compare framing against a marked chart at all zoom stops, both orientations and front/back. Check HEIF/JPEG orientation, EXIF and location removal. Verify live pairing, flash, EV, AE/AF convergence and format-specific frame durations.
- Check Fusion.swift with static and moving charts. It uses processed three-frame brackets, global translation and residual-based motion rejection. No optical flow, calibrated stock profiles, gyro-based long exposure or depth capture. Compare Portrait.swift masks at hair, glasses, skin highlights and multiple faces.
- Check MovieRecorder.swift for audio drift across pauses, 4K throughput, rotation, interrupted writes and thermal pressure. Verify MultiCam transitions with limited hardware budget. Measure preview latency, memory and battery on device.
- Check recovery after denial, low storage, force quit, limited library access and backgrounding. Test old journal drafts, accessibility sizes, English coverage and VoiceOver. Full-library edit history, capture-mode indexing, CloudKit and conflict handling remain open. Check signed entitlements before enabling any cloud service.
