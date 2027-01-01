import AudioToolbox
import Foundation

// Original foley cues, not recordings of any specific camera. System Sound
// Services respects the user's sound settings and leaves camera policy alone.
final class ShutterSound {
    static let key = "finnera.shutter.effects"
    enum Cue: String, CaseIterable {
        case panoramic = "Panorama", film = "Film", compact = "Compact"

        static func select(_ recipe: Recipe) -> Cue? {
            if abs((recipe.ratio ?? 0) - 24.0 / 65) < 0.00001 { return .panoramic }
            guard recipe.strength > 0 else { return nil }
            switch recipe.look.stockBase ?? recipe.look {
            case .film, .mono, .negative, .vintage: return .film
            case .ccd: return .compact
            default: return nil
            }
        }
    }
    private var sounds: [Cue: SystemSoundID] = [:]
    init() {
        for cue in Cue.allCases {
            guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav") else { continue }
            var id: SystemSoundID = 0
            if AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError { sounds[cue] = id }
        }
    }
    func play(_ cue: Cue?) {
        guard let cue, let sound = sounds[cue],
              UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true else { return }
        AudioServicesPlaySystemSound(sound)
    }
    deinit {
        for id in sounds.values { AudioServicesDisposeSystemSoundID(id) }
    }
}
