import CoreGraphics
import Foundation
import ImageIO
import Observation

/// A show's background colour, and whether text on it should be dark or light.
struct ShowColour: Codable, Equatable, Sendable {
    /// Each from 0 to 1, in sRGB.
    var red: Double
    var green: Double
    var blue: Double

    /// aRSS orange, until a show's artwork has been seen.
    static let standard = ShowColour(red: 1, green: 0.353, blue: 0.122)
    static let darkInk = ShowColour(red: 0.078, green: 0.067, blue: 0.059)
    static let lightInk = ShowColour(red: 1, green: 1, blue: 1)

    var ink: ShowColour { contrast(with: .darkInk) >= contrast(with: .lightInk) ? .darkInk : .lightInk }

    /// This colour with its ink laid over it at half strength, as small buttons have.
    var halfInk: ShowColour {
        ShowColour(red: (red + ink.red) / 2, green: (green + ink.green) / 2, blue: (blue + ink.blue) / 2)
    }

    /// The WCAG contrast ratio, from 1 to 21.
    func contrast(with other: ShowColour) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// Moves mid-tones away from their ink until small text is readable (4.5:1).
    private var readable: ShowColour {
        var colour = self
        let target = ink == .darkInk ? 1.0 : 0.0
        while colour.contrast(with: ink) < 4.5 {
            colour.red += (target - colour.red) * 0.05
            colour.green += (target - colour.green) * 0.05
            colour.blue += (target - colour.blue) * 0.05
        }
        return colour
    }
}

extension ShowColour {
    /// The strongest colour in some artwork, or its overall tone if it's black and white. Nil if it isn't an image.
    init?(artwork data: Data) {
        let side = 48
        // Covers can be 3000 pixels wide, so only a thumbnail is ever decoded.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        struct Sum {
            var weight = 0.0, red = 0.0, green = 0.0, blue = 0.0
            mutating func add(_ r: Double, _ g: Double, _ b: Double, _ w: Double) {
                weight += w; red += r * w; green += g * w; blue += b * w
            }
            var colour: ShowColour { ShowColour(red: red / weight, green: green / weight, blue: blue / weight) }
        }
        var hues = [Sum](repeating: Sum(), count: 18)
        var everything = Sum()
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 127 {
            let (r, g, b) = (Double(pixels[i]) / 255, Double(pixels[i + 1]) / 255, Double(pixels[i + 2]) / 255)
            everything.add(r, g, b, 1)
            let high = max(r, g, b), range = high - min(r, g, b)
            // Greys, near-blacks and washed-out colours don't have a hue worth using.
            guard range > 0.2, range / high > 0.35 else { continue }
            var hue = high == r ? (g - b) / range : high == g ? (b - r) / range + 2 : (r - g) / range + 4
            if hue < 0 { hue += 6 }
            // Squared, so a small bright logo can beat a large dull background.
            hues[Int(hue * 3) % 18].add(r, g, b, range * range)
        }
        guard everything.weight > 0 else { return nil }
        let strongest = hues.max { $0.weight < $1.weight }!
        self = (strongest.weight > everything.weight * 0.01 ? strongest : everything).colour.readable
    }
}

/// Every show's colour, kept by feed so a show that's playing keeps its colour after being unfollowed.
@MainActor @Observable
final class ShowColours {
    private struct Saved: Codable {
        var colour: ShowColour
        var artwork: URL
    }

    private var saved: [URL: Saved]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: Library.Fetch

    init(defaults: UserDefaults, fetch: @escaping Library.Fetch) {
        self.defaults = defaults
        self.fetch = fetch
        saved = defaults.data(forKey: "colours").flatMap { try? JSONDecoder().decode([URL: Saved].self, from: $0) } ?? [:]
    }

    subscript(feed: URL) -> ShowColour { saved[feed]?.colour ?? .standard }

    /// The cover the colour came from, which is known before the feed has been opened.
    func artwork(_ feed: URL) -> URL? { saved[feed]?.artwork }

    func isKnown(_ feed: URL) -> Bool { saved[feed] != nil }

    /// Works out a show's colour, if it's new or its artwork has changed. A failure just leaves the colour as it is.
    func update(_ show: Subscription) async {
        guard let artwork = show.artwork, saved[show.url]?.artwork != artwork, let data = try? await fetch(artwork),
              let colour = await Task.detached(operation: { ShowColour(artwork: data) }).value else { return }
        saved[show.url] = Saved(colour: colour, artwork: artwork)
        defaults.set(try? JSONEncoder().encode(saved), forKey: "colours")
    }
}
