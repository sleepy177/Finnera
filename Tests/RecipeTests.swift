import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main private enum RecipeTests {
    static func main() throws {
        var controls = 0
        for tool in DevelopTool.allCases {
            for field in tool.fields(band: 1, channel: 2) {
                var recipe = Recipe()
                precondition(field.range.contains(field.neutral))
                let changed = field.neutral == field.range.upperBound ? field.range.lowerBound : field.range.upperBound
                recipe[keyPath: field.path] = changed
                precondition(recipe[keyPath: field.path] == changed)
                recipe[keyPath: field.path] = field.neutral
                precondition(recipe == Recipe(), "field reset left a change")
                controls += 1
            }
        }
        print("Verified editor control bounds, writeback and reset", controls)
        let legacy = #"""
        {"look":"暖金200","strength":0.77,"tone":0.3,"chroma":-0.2,"turns":1,
        "portrait":{"skin":0.1,"blur":0.3},"ev":0.5,"contrast":1,"highlights":0.88,"shadows":0.05,
        "temperature":5000,"tint":17,"sharpness":0.3,"grain":0,"vignette":0.1,"bloom":0.3}
        """#
        let old = try JSONDecoder().decode(Recipe.self, from: Data(legacy.utf8))
        precondition(old.look == .stock2 && old.fine == FineAdjustments() && old.seed == nil && old.encoding == nil)
        var settings = old
        settings.fine.grade[band: 1].hue = -15
        settings.fine.grade[curve: 0].shadows = 0.08
        settings.fine.magnification = 1.5
        settings.fine.cropX = -1
        settings.fine.cropY = 1
        settings.seed = 624
        settings.encoding = .proRaw
        let stored = try PropertyListEncoder().encode(settings)
        let reread = try PropertyListDecoder().decode(Recipe.self, from: stored)
        precondition(reread == settings)
        let sensor = CGRect(x: 13, y: 18, width: 4032, height: 3024)
        let cropped = reread.cropRect(sensor)
        precondition(cropped.origin == sensor.origin && cropped.width == 2688 && cropped.height == 2016)
        for ratio in [0.75, 0.5625, 1.0, 24.0 / 65] {
            settings.ratio = ratio
            for position in [-2.0, -1, 0, 1, 2] {
                settings.fine.cropX = position; settings.fine.cropY = position
                precondition(sensor.contains(settings.cropRect(sensor)))
            }
        }
        precondition(Recipe().cropRect(.zero) == .zero)
        print("Legacy recipe, binary property list, crop bounds and original settings passed")
    }
}
