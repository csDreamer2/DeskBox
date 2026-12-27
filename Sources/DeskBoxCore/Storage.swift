import Darwin
import Foundation

public struct BoxError: LocalizedError, Sendable {
    let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Storage: Sendable {
    public let root: URL
    let config: URL
    private var files: FileManager { .default }

    public init(root: URL, config: URL) {
        self.root = root.standardizedFileURL
        self.config = config
    }

    private struct State: Codable {
        var version = 1
        var boxes: [Box]
        var preferences: Preferences?
    }

    public func load() throws -> [Box] { try loadLayout().boxes }

    public func loadLayout() throws -> (boxes: [Box], preferences: Preferences) {
        let data: Data
        do { data = try Data(contentsOf: config) } catch CocoaError.fileReadNoSuchFile {
            return ([], Preferences())
        }
        let state = try JSONDecoder().decode(State.self, from: data)
        guard state.version == 1, Set(state.boxes.map(\.id)).count == state.boxes.count else {
            throw BoxError("布局版本或内容无效，原配置已保留。")
        }
        var preferences = state.preferences ?? Preferences()
        if state.preferences == nil, let last = state.boxes.last { preferences.remember(last) }
        preferences.glassTransparency = min(100, max(0, preferences.glassTransparency))
        return (state.boxes, preferences)
    }

    public func save(_ boxes: [Box], preferences: Preferences? = nil) throws {
        try files.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(State(boxes: boxes, preferences: preferences)).write(
            to: config, options: .atomic)
    }

    private func checkDirectory(_ url: URL) throws {
        let type = try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        guard type == .typeDirectory else {
            throw BoxError("收纳目录必须是本地文件夹，不能是符号链接。")
        }
    }

    public func resolve(_ box: Box) throws -> URL {
        var stale = false
        let folder = try URL(
            resolvingBookmarkData: box.bookmark, options: [.withoutUI, .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &stale)
        try checkDirectory(root)
        try checkDirectory(folder)
        guard folder.deletingLastPathComponent().standardizedFileURL.path == root.path else {
            throw BoxError("文件夹已移出 DeskBox，请先放回原目录。")
        }
        return folder
    }

    public func create() throws -> Box {
        if !files.fileExists(atPath: root.path) {
            try files.createDirectory(at: root, withIntermediateDirectories: true)
        }
        try checkDirectory(root)
        for i in 1...10000 {
            let name = i == 1 ? "新建盒子" : "新建盒子 \(i)"
            let folder = root.appending(path: name, directoryHint: .isDirectory)
            do {
                try files.createDirectory(at: folder, withIntermediateDirectories: false)
            } catch CocoaError.fileWriteFileExists { continue }
            return try Box(folder: folder)
        }
        throw BoxError("请先整理已有的同名文件夹。")
    }

    public func rename(_ box: Box, to text: String) throws -> Box {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
            name.rangeOfCharacter(from: .controlCharacters) == nil
        else {
            throw BoxError("请输入有效名称，不能以点开头或包含 /、: 和控制字符。")
        }
        let source = try resolve(box)
        if name == source.lastPathComponent { return box }
        let target = root.appending(path: name, directoryHint: .isDirectory)
        try Self.moveExclusive(source, to: target)
        var updated = box
        updated.name = name
        updated.bookmark = try target.bookmarkData()
        return updated
    }

    // RENAME_EXCL makes checking the destination and renaming a single filesystem operation.
    static func moveExclusive(_ source: URL, to target: URL) throws {
        if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) != 0 {
            let code = errno
            if code == EEXIST { throw BoxError("已有同名项目，请换一个名称。") }
            if code == EXDEV { throw POSIXError(.EXDEV) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    public func importItem(_ source: URL, into box: Box, keepBoth: Bool = false) throws -> URL {
        try Task.checkCancellation()
        guard source.isFileURL, !source.lastPathComponent.hasPrefix(".") else {
            throw BoxError("不接收隐藏文件或非本地链接。")
        }
        let folder = try resolve(box)
        let type = try files.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType
        var source = source
        source.removeAllCachedResourceValues()
        let info = try source.resourceValues(forKeys: [
            .isApplicationKey, .isRegularFileKey, .isSymbolicLinkKey,
            .volumeIsLocalKey, .isHiddenKey, .ubiquitousItemDownloadingStatusKey,
        ])
        let app =
            type == .typeDirectory && source.pathExtension.lowercased() == "app" && info.isApplication == true
        guard info.volumeIsLocal == true, info.isSymbolicLink != true, info.isHidden != true,
            info.ubiquitousItemDownloadingStatus != .notDownloaded,
            app
                || (type == .typeRegular && info.isRegularFile == true
                    && source.pathExtension.lowercased() != "app")
        else { throw BoxError("仅支持已下载的本地文件和应用。") }
        let name = app ? source.deletingPathExtension().lastPathComponent + " 替身" : source.lastPathComponent
        var target = folder.appending(path: name, directoryHint: .notDirectory)
        if source.standardizedFileURL.path == target.path { return target }
        if files.fileExists(atPath: target.path) {
            guard keepBoth else { throw CocoaError(.fileWriteFileExists) }
            let base = target.deletingPathExtension().lastPathComponent
            let ext = target.pathExtension.isEmpty ? "" : "." + target.pathExtension
            var i = 2
            repeat {
                target = folder.appending(path: "\(base) \(i)\(ext)", directoryHint: .notDirectory)
                i += 1
            } while files.fileExists(atPath: target.path)
        }
        if app {
            let temp = folder.appending(path: ".\(UUID().uuidString).alias")
            let data = try source.bookmarkData(options: .suitableForBookmarkFile)
            try URL.writeBookmarkData(data, to: temp)
            defer { try? files.removeItem(at: temp) }
            try Self.moveExclusive(temp, to: target)
        } else {
            try Task.checkCancellation()
            do { try Self.moveExclusive(source, to: target) } catch let error as POSIXError
                where error.code == .EXDEV
            {
                try VerifiedMove.move(source, to: target)
            }
        }
        return target
    }
}
