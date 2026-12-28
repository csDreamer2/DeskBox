import Foundation
import ImageIO

/// One small, purgeable cache for all boxes. A wallpaper file can be replaced
/// in place, so a URL alone is not enough to identify its pixels.
public actor WallpaperThumbnails {
    private final class Entry {
        let modified: Date
        let fileID: NSObject
        let image: CGImage

        init(_ image: CGImage, modified: Date, fileID: NSObject) {
            self.image = image
            self.modified = modified
            self.fileID = fileID
        }
    }

    private let cache = NSCache<NSURL, Entry>()
    public init() { cache.countLimit = 3 }

    // NSWorkspace can return the factory default for an unrelated aerial or
    // slideshow. Showing the live desktop is more accurate than decoding it.
    public nonisolated static func isPlaceholder(_ url: URL) -> Bool {
        switch url.path {
        case "/System/Library/CoreServices/DefaultDesktop.heic",
            "/System/Library/Wallpapers/.default/DefaultAerial.heic",
            "/System/Library/Wallpapers/.default/DefaultAerial.jpg":
            true
        default: false
        }
    }

    public func load(_ url: URL) -> CGImage? {
        guard !Task.isCancelled, url.isFileURL, !Self.isPlaceholder(url) else { return nil }
        var file = url.resolvingSymlinksInPath()
        file.removeAllCachedResourceValues()
        guard !Self.isPlaceholder(file),
            let info = try? file.resourceValues(forKeys: [
                .isRegularFileKey, .volumeIsLocalKey, .isUbiquitousItemKey,
                .contentModificationDateKey, .fileResourceIdentifierKey,
            ]),
            info.isRegularFile == true, info.volumeIsLocal == true, info.isUbiquitousItem != true,
            let modified = info.contentModificationDate, let fileID = info.fileResourceIdentifier as? NSObject
        else { return nil }
        if let cached = cache.object(forKey: file as NSURL), cached.modified == modified,
            cached.fileID.isEqual(fileID)
        {
            return cached.image
        }

        // Let AppKit composite time-of-day HEICs and moving backgrounds live.
        guard
            let source = CGImageSourceCreateWithURL(
                file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetCount(source) == 1
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        guard !Task.isCancelled,
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        cache.setObject(Entry(image, modified: modified, fileID: fileID), forKey: file as NSURL)
        return image
    }
}
