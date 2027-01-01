import Foundation
import Testing
import UIKit
@testable import aRSSPlayer

@MainActor
struct ShowColourTests {
    /// A square cover in one colour, with a smaller square of another in the middle.
    private func cover(_ background: UIColor, _ middle: UIColor? = nil) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200)).pngData { context in
            background.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            middle?.setFill()
            if middle != nil { context.fill(CGRect(x: 60, y: 60, width: 80, height: 80)) }
        }
    }

    @Test func picksTheColourRatherThanTheBlackOrWhite() throws {
        for background in [UIColor.white, .black] {
            let colour = try #require(ShowColour(artwork: cover(background, .red)))
            #expect(colour.red > 0.7 && colour.green < 0.3 && colour.blue < 0.3)
        }
    }

    @Test func blackAndWhiteArtworkStaysNeutral() throws {
        let colour = try #require(ShowColour(artwork: cover(.black)))
        #expect(colour.red < 0.1)
        #expect(colour.ink == .lightInk)
        #expect(ShowColour(artwork: Data("not an image".utf8)) == nil)
    }

    @Test func textIsAlwaysReadable() throws {
        for hue in stride(from: 0.0, to: 1, by: 0.05) {
            for brightness in [0.3, 0.5, 0.7, 1] {
                let art = cover(UIColor(hue: hue, saturation: 0.9, brightness: brightness, alpha: 1))
                let colour = try #require(ShowColour(artwork: art))
                #expect(colour.contrast(with: colour.ink) >= 4.5)
            }
        }
        for grey in stride(from: 0.0, through: 1, by: 0.05) {
            let colour = try #require(ShowColour(artwork: cover(UIColor(white: grey, alpha: 1))))
            #expect(colour.contrast(with: colour.ink) >= 4.5)
        }
        #expect(ShowColour.standard.contrast(with: ShowColour.standard.ink) >= 4.5)
    }

    @Test func aShowKeepsItsColourAfterUnfollowingAndRelaunching() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let art = cover(.blue)
        let feed = Data("<rss><channel><title>HF</title><image><url>https://example.com/a.png</url></image></channel></rss>".utf8)
        func library() -> Library {
            Library(defaults: defaults, folder: folder) { $0.pathExtension == "png" ? art : feed }
        }
        let first = library()
        let show = first.shows[0]
        #expect(first.colours[show.url] == .standard)
        await first.findColours()
        #expect(first.colours[show.url].blue > 0.7)
        first.unfollow(show)
        #expect(library().colours[show.url] == first.colours[show.url])
    }
}
