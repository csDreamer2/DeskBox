import DeskBoxCore
import Foundation
import Testing

private func appProperties() throws -> [String: Any] {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let data = try Data(contentsOf: root.appending(path: "Resources/Info.plist"))
    let properties = try PropertyListSerialization.propertyList(from: data, format: nil)
    return try #require(properties as? [String: Any])
}

@Test func bundleMatchesExecutable() throws {
    let properties = try appProperties()
    #expect(properties["CFBundleIdentifier"] as? String == DeskBoxInfo.bundleIdentifier)
    #expect(properties["CFBundleExecutable"] as? String == DeskBoxInfo.name)
    #expect(properties["CFBundleDisplayName"] as? String == DeskBoxInfo.name)
    #expect(properties["CFBundlePackageType"] as? String == "APPL")
}

@Test func menuBarAppConfiguration() throws {
    let properties = try appProperties()
    #expect(properties["LSUIElement"] as? Bool == true)
    #expect(properties["LSMinimumSystemVersion"] as? String == "26.0")
    #expect(DeskBoxInfo.quitTitle == "退出 DeskBox")
}
