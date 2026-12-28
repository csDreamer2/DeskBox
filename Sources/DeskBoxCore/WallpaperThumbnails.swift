import Foundation
import ImageIO

/// One small, purgeable cache for all boxes. A wallpaper file can be replaced
/// in place, so a URL alone is not enough to identify its pixels.
public actor WallpaperThumbnails {
    public struct Frame: Sendable {
        public let image: CGImage
        public let index: Int
        public let nextChange: Date?
    }

    private final class Entry {
        let modified: Date
        let fileID: NSObject
        let schedule: WallpaperSchedule?
        let index: Int
        let image: CGImage

        init(_ frame: Frame, modified: Date, fileID: NSObject, schedule: WallpaperSchedule?) {
            self.image = frame.image
            self.index = frame.index
            self.modified = modified
            self.fileID = fileID
            self.schedule = schedule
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

    public func load(_ url: URL) -> CGImage? { frame(url, darkAppearance: false)?.image }

    public func frame(_ url: URL, darkAppearance: Bool, at date: Date = Date()) -> Frame? {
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
            let choice = cached.schedule?.select(at: date, darkAppearance: darkAppearance)
            if choice == nil || cached.index == choice?.index {
                return Frame(image: cached.image, index: cached.index, nextChange: choice?.next)
            }
        }
        guard
            let source = CGImageSourceCreateWithURL(
                file as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        let schedule: WallpaperSchedule?
        if count > 1 {
            guard let type = CGImageSourceGetType(source) as String?,
                ["public.heic", "public.heif", "public.heics"].contains(type)
            else { return nil }
            schedule = WallpaperSchedule.read(source)
        } else {
            schedule = nil
        }
        let choice = schedule?.select(at: date, darkAppearance: darkAppearance)
        let index = choice?.index ?? CGImageSourceGetPrimaryImageIndex(source)
        guard (0..<count).contains(index) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        guard !Task.isCancelled,
            let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        else { return nil }
        let result = Frame(image: image, index: index, nextChange: choice?.next)
        cache.setObject(
            Entry(result, modified: modified, fileID: fileID, schedule: schedule), forKey: file as NSURL)
        return result
    }
}
