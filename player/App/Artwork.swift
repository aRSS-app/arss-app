import CryptoKit
import ImageIO
import SwiftUI

/// Shrunken copies of cover art, in memory and on disk. Originals can be 3000 pixels wide, and a show can have hundreds.
@MainActor
final class Artwork {
    enum Size: Int {
        /// In pixels: enough for a list, and for a whole screen's width.
        case avatar = 180, full = 1320
    }

    private let folder: URL
    private let fetch: Library.Fetch
    private let memory = NSCache<NSString, UIImage>()
    /// Rows often share a cover, so they share its download too.
    private var loading: [String: Task<UIImage?, Never>] = [:]

    init(folder: URL, fetch: @escaping Library.Fetch) {
        self.folder = folder
        self.fetch = fetch
        memory.totalCostLimit = 60_000_000
    }

    func cached(_ url: URL, _ size: Size) -> UIImage? { memory.object(forKey: key(url, size) as NSString) }

    func image(_ url: URL, _ size: Size) async -> UIImage? {
        if let image = cached(url, size) { return image }
        let key = key(url, size)
        if let task = loading[key] { return await task.value }
        let (file, fetch) = (folder.appending(path: key), fetch)
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            if let saved = try? Data(contentsOf: file), let image = Self.shrink(saved, to: size) { return image }
            guard let data = try? await fetch(url), let image = Self.shrink(data, to: size) else { return nil }
            // Only a convenience: without it the image is downloaded again next time.
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let isClear = image.cgImage.map { ![.none, .noneSkipFirst, .noneSkipLast].contains($0.alphaInfo) } ?? false
            try? (isClear ? image.pngData() : image.jpegData(compressionQuality: 0.85))?.write(to: file, options: .atomic)
            return image
        }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image { memory.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height) * 4) }
        return image
    }

    private func key(_ url: URL, _ size: Size) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined() + "-\(size.rawValue)"
    }

    nonisolated static func shrink(_ data: Data, to size: Size) -> UIImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size.rawValue,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A cover, filling whatever space it's given. Shows `placeholder` until it loads, or if it can't.
struct ArtworkImage<Placeholder: View>: View {
    let url: URL?
    let size: Artwork.Size
    let store: Artwork
    @ViewBuilder let placeholder: Placeholder
    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        // The image is an overlay so that its own shape never affects the layout.
        Color.clear
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { placeholder }
            }
            .clipped()
            .contentShape(.rect)
            .accessibilityHidden(image != nil)
            .task(id: url) {
                guard let url, image == nil else { return }
                // Rows flicked past are gone before this ends, so their covers are never downloaded.
                if size == .avatar { try? await Task.sleep(for: .milliseconds(150)) }
                guard !Task.isCancelled, let image = await store.image(url, size) else { return }
                loaded = (url, image)
            }
    }

    private var image: UIImage? {
        guard let url else { return nil }
        return loaded?.url == url ? loaded?.image : store.cached(url, size)
    }
}

/// A round cover for the start of a row, with the title's first letter until there's an image.
struct Avatar: View {
    let url: URL?
    let title: String
    let store: Artwork

    var body: some View {
        ArtworkImage(url: url, size: .avatar, store: store) {
            Text(title.prefix(1)).font(.title2.weight(.black)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.primary.opacity(0.15))
        }
        .frame(width: 52, height: 52)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}
