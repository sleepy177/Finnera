# Finnera
Independent native iPhone-only iOS camera, deployment iOS 15.0. iOS 26+ native Liquid Glass and soft scroll edge effects; older systems use native material and floating dock. Concentric shapes, equal insets, compact controls, 44pt touch targets. Local-only camera and image processing. No paid APIs, no simulator without authorization. Do not modify FocusClock or FormatFlow. Deliver one unsigned device IPA; distinguish implemented features from planned features. Never claim device validation without evidence.

Support iPhone Duo inner/outer displays and resizing, side controls for compact height, safe areas and fold reserved regions using current SDK when available. No dedicated iPad layout. Preserve capture state across resizing. Never use simulator without authorization. Apple reference: https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo

## Duo acceptance requirements
- Closed outer display: compact side shutter rail; unfolded: adaptive full viewfinder; tabletop: upper preview and lower controls; book: preview and controls on opposite sides. Use ArrangementView overlay where available, with reservedRegions for individual controls. Preserve capture state across poses; avoid fixed device dimensions.
- Offer explicit opt-in outer-display subject preview via SceneAccessories, rear-camera selfie, virtual front camera and direction-aware physical lens selection using DeviceDescriptor. No second capture session for subject preview.
- Support dynamic sensor aspect ratio, independent preview/capture rotation, mirroring, and hardware-gated MultiCam still/video composition. Disable unavailable actions with clear feedback. Preserve iOS 15 compatibility.
- Validate SDK signatures against installed SDK, device Release build, and physical-device pose transitions before marking any feature complete. No simulator.
- Official references: https://developer.apple.com/documentation/technologyoverviews/preparing-your-app-for-iphone-duo ; https://developer.apple.com/videos/play/tech-talks/111465/ ; https://developer.apple.com/documentation/avfoundation/registering-a-camera-capture-accessory-on-iphone-duo

## 2027-01-01 source audit
- Commit e147261be93fb7d8e393bf883988a6f3fb036b6a: prevent duplicate photo saves, disable discard during save, snapshot manual exposure state before device queue dispatch. Source review only; device build and runtime verification pending.
- Run 20 failed before compilation: hosted Xcode 26.6, iPhoneOS SDK 26.5; Duo gate requires 27.1. Do not claim Duo API verification or IPA delivery.
- Remaining: actual SDK signature audit, lifecycle and session handoff, preview/capture framing, durable unsaved photo recovery, live filtering, MultiCam still/video outputs and physical-device tests. Current MultiCam is preview only.

- Commit 5d41f019ad329d4523472c26e0c41505dd49a9b7: atomic local draft persistence and launch recovery, draft cleanup, scene-phase stop/restart, dual-preview pinch sizing. Source changes only; compile and device tests pending. Draft disk I/O currently on main queue; background dual handoff and cleanup failure recovery need further hardening. MultiCam still/video remains unimplemented.

- Commits 92e81406494719c2cd2eef7c83b272b7c0970815 and 3cbb4fe4d1ac4ef57a036bf91fa2b81bcc00ea06: live video data output, shared CI color pipeline, 24fps/960px preview processing cap, rotation callback, ratio guide geometry. Grain excluded from live preview. Exact sensor-to-preview crop parity, legacy rotation, front mirror parity, frame latency and device performance remain unverified. No device build evidence.

- Commit 59269a51edaab97660fee430c042fc12daab9472: hardware white balance temperature/tint with clamped gains, timer shutter 0/3/10 seconds, cancellation on background, bounded preview delivery and bypass for unmodified natural look. Source-only; verify hardware gains, timer/session interactions and live preview on device. SDK build blocker remains. No simulator.

- Commits f1306bda7759ba362efd85fa8bea2a418daf207a and c5eeeee8b50fbbb0da2a6bdba8a7ef6993ab7b11: session interruption/runtime recovery, running intent guard, capture connection validation, selectable ratios, live 32-bin luminance histogram sampled at up to 5Hz. Source only; exact crop parity, interruption recovery, histogram accuracy/performance and SDK compilation pending. No simulator or IPA evidence.

## Updated feature scope
RAW and ProRAW explicitly deferred by user. Continue other camera features. Commits e59bb77b031b42992edef3302fc26c7a1d072f50 and 320dc15ea4a1fbd7ab8475dacd87272b56f89642 add native unfiltered movie recording, audio authorization, explicit video saving and microphone usage description. Verify movie output coexistence with photo and video-data outputs on hardware, recording interruption, persistent video drafts, mode controls and actual audio. Filtered video, dual capture, quality settings, HDR, night mode, burst, peaking, level and beauty remain pending. No successful device build evidence.

- Commits 4897a144e8ba7cbbe3760148c9a6aafa2b6222c6 and f24cede2aa7150f4a471abd0ef196205584e0823: hardware-gated 720p/1080p/4K session presets, auto stabilization, recording timer, motion-based level at 20Hz with lifecycle stop. Source-only. Verify actual video dimensions, session preset compatibility, stabilization, recording lifecycle, and level orientation. Filtered video and dual recording remain pending; RAW deferred. No successful build or IPA.

## Camera information architecture
Primary: viewfinder, shutter, gallery, camera flip, zoom, photo/video mode, flash, style/pro/dual entry. Secondary: contextual capture settings (timer, ratio, grid, level, histogram, supported video resolution), pro controls, style palette, gallery actions. Do not expose nonfunctional features. Commit 1d456cd1568b809ae12dab7f1ad70057248287dc groups contextual settings in a native menu and moves mode selection near shutter. Further compact-height layout and style panel consolidation pending. Source-only; device build and visual verification pending.

## Product direction — 2027-01-01
User-approved: everyday aesthetic photography first, advanced professional controls second. Prioritize capture reliability, consistent preview/output, native Live Photo, functional dual capture, local image processing and coherent native UI. Do not inflate package size. RAW/ProRAW deferred. Commit 951cad7 fixes the audio delegate compile error reported by run #48 and adds five procedural grading styles (not calibrated film LUTs). Dual and Live Photo audio, paired resources, and grading require device verification. Next: filtered video, Live Photo playback, dual layouts and independent outputs, exposure aids, computational imaging, non-destructive editing. No simulator. Do not claim completion from source alone.

## Priority override — user-approved 2027-01-01
Supersedes previous feature priority ordering. Highest development priority: photographic image quality and aesthetic features (previous P1): calibrated film/CCD simulation, real-time filtered video, natural beauty with skin-tone preservation, portrait depth blur, HDR and night photography. Capture reliability and successful device builds remain mandatory release gates, not a competing feature roadmap. Next: professional exposure aids and non-destructive editing; then device-specific enhancements. RAW/ProRAW remains deferred. Use native APIs and local processing, distinguish actual implementation from plans.

## Competitor parity — Fotorgear (user-approved)
Target functional parity, not copied UI, branding, packaging, assets or proprietary algorithms. Use Finnera's native Liquid Glass/concentric design and independently named film stocks. Highest priority: film/CCD color science, categorized live looks and favorites, filtered photo/video, natural portrait, HDR/night. Then manual focus/exposure, peaking/zebra, slow shutter/light painting, timelapse, anamorphic preview/output, hardware-gated Log, editing/export. Maintain Live Photo and dual capture. RAW deferred. Each feature requires source, functional entry, device build and physical verification; no simulator. Do not claim competitor parity until verified.
