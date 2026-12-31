import Foundation
import Testing
import UIKit
@testable import aRSSPlayer

private actor Counter {
    private(set) var count = 0
    func add() { count += 1 }
}

@MainActor
struct ArtworkTests {
    private let temporary = TemporaryFolder()
    private var folder: URL { temporary.url }
    private let url = URL(string: "https://example.com/cover.png")!
    private let cover: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 1000), format: format).pngData {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 2000, height: 1000))
        }
    }()

    @Test func shrinksAndSharesOneDownload() async throws {
        let (downloads, cover) = (Counter(), cover)
        let store = Artwork(folder: folder) { _ in await downloads.add(); return cover }
        #expect(store.cached(url, .avatar) == nil)
        async let first = store.image(url, .avatar)
        async let second = store.image(url, .avatar)
        let images = await [first, second]
        #expect(images.map { $0?.size } == [CGSize(width: 180, height: 90), CGSize(width: 180, height: 90)])
        #expect(store.cached(url, .avatar) != nil)
        #expect(await downloads.count == 1)
    }

    @Test func worksOfflineOnceSaved() async throws {
        let cover = cover
        _ = await Artwork(folder: folder) { _ in cover }.image(url, .avatar)
        let offline = Artwork(folder: folder) { _ in throw URLError(.notConnectedToInternet) }
        #expect(await offline.image(url, .avatar) != nil)
        #expect(await offline.image(url, .full) == nil)
    }

    @Test func ignoresWhatIsNotAnImage() async {
        #expect(await Artwork(folder: folder) { _ in Data("<html>".utf8) }.image(url, .full) == nil)
    }
}
