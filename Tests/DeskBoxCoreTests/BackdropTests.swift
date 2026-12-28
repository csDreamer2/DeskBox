import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import DeskBoxCore

@Test func wallpaperCropsUseTheFullDisplayWithNegativeOrigins() {
    let screen = CGRect(x: -1600, y: -640, width: 1600, height: 1000)
    let panel = CGRect(x: -1400, y: -540, width: 400, height: 200)
    let wide = Layout.wallpaperCrop(panel: panel, screen: screen, image: CGSize(width: 2000, height: 1000))
    #expect(abs(wide.minX - 0.2) < 1e-9)
    #expect(abs(wide.minY - 0.1) < 1e-9)
    #expect(wide.size == CGSize(width: 0.2, height: 0.2))
    let tall = Layout.wallpaperCrop(panel: panel, screen: screen, image: CGSize(width: 800, height: 1000))
    #expect(tall == CGRect(x: 0.125, y: 0.3, width: 0.25, height: 0.1))
}

@Test func adjacentPanelsShareTheSameWallpaperCoordinates() {
    let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
    let image = CGSize(width: 512, height: 288)
    let panel = CGRect(x: 129, y: 83, width: 333, height: 226)
    let a = Layout.wallpaperCrop(panel: panel, screen: screen, image: image)
    let b = Layout.wallpaperCrop(panel: panel.offsetBy(dx: 333, dy: 0), screen: screen, image: image)
    #expect(abs(a.maxX - b.minX) < 1e-9)
    #expect(a.minY == b.minY)
    let header = CGRect(x: 129, y: 269, width: 333, height: 40)
    let collapsed = Layout.wallpaperCrop(panel: header, screen: screen, image: image)
    #expect(abs(a.maxY - collapsed.maxY) < 1e-9)
    #expect(a.width == collapsed.width)
}

@Test func previousGlassSettingsEnableStabilityWithoutChangingTheSlider() throws {
    var style = Preferences()
    style.glassTransparency = 100
    let data = try JSONEncoder().encode(style)
    #expect(!String(decoding: data, as: UTF8.self).contains("stableGlass"))
    var settings = try JSONDecoder().decode(Preferences.self, from: data)
    #expect(settings.stabilizesGlass && settings.glassTransparency == 100)
    settings.stableGlass = false
    let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(settings))
    #expect(!restored.stabilizesGlass && restored.glassTransparency == 100)
}

private func writeWallpaper(_ url: URL, width: Int, frames: Int = 1) throws {
    let context = try #require(
        CGContext(
            data: nil, width: width, height: 16, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let data = NSMutableData()
    let type = frames > 1 ? "com.compuserve.gif" : "public.png"
    let output = try #require(CGImageDestinationCreateWithData(data, type as CFString, frames, nil))
    for i in 0..<frames {
        context.setFillColor(red: CGFloat(i), green: 0.4, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: 16))
        CGImageDestinationAddImage(output, try #require(context.makeImage()), nil)
    }
    try #require(CGImageDestinationFinalize(output))
    try (data as Data).write(to: url, options: .atomic)
}

@Test func factoryWallpaperIsNotAnAerialSnapshot() async {
    let cache = WallpaperThumbnails()
    for path in [
        "/System/Library/CoreServices/DefaultDesktop.heic",
        "/System/Library/Wallpapers/.default/DefaultAerial.heic",
        "/System/Library/Wallpapers/.default/DefaultAerial.jpg",
    ] {
        let url = URL(fileURLWithPath: path)
        #expect(WallpaperThumbnails.isPlaceholder(url))
        #expect(await cache.load(url) == nil)
    }
}

@Test func wallpaperCacheTracksAtomicReplacementAndDeletion() async throws {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    try writeWallpaper(url, width: 1024)
    let cache = WallpaperThumbnails()
    let first = try #require(await cache.load(url))
    #expect(first.width == 512)
    let reused = await cache.load(url)
    #expect(first === reused)
    let timestamp = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    try writeWallpaper(url, width: 42)
    try FileManager.default.setAttributes(
        [.modificationDate: try #require(timestamp)], ofItemAtPath: url.path)
    let replaced = try #require(await cache.load(url))
    #expect(replaced.width == 42)
    try FileManager.default.removeItem(at: url)
    #expect(await cache.load(url) == nil)
}

@Test func animatedWallpaperUsesLiveGlass() async throws {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try writeWallpaper(url, width: 32, frames: 2)
    let cache = WallpaperThumbnails()
    #expect(await cache.load(url) == nil)
}
