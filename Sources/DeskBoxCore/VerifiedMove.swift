import Darwin
import Foundation

/// Cross-volume fallback for regular files only. The destination is never overwritten.
enum VerifiedMove {
    private struct Version: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified: time_t
        let modifiedNanos: Int
        let changed: time_t
        let changedNanos: Int

        init(_ file: stat) throws {
            guard file.st_mode & S_IFMT == S_IFREG else { throw BoxError("文件类型已改变。") }
            device = file.st_dev
            inode = file.st_ino
            size = file.st_size
            modified = file.st_mtimespec.tv_sec
            modifiedNanos = file.st_mtimespec.tv_nsec
            changed = file.st_ctimespec.tv_sec
            changedNanos = file.st_ctimespec.tv_nsec
        }

        init(at url: URL) throws {
            var file = stat()
            guard lstat(url.path, &file) == 0 else { throw systemError() }
            try self.init(file)
        }

        init(handle: FileHandle) throws {
            var file = stat()
            guard fstat(handle.fileDescriptor, &file) == 0 else { throw systemError() }
            try self.init(file)
        }
    }

    private static func systemError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }

    static func move(_ source: URL, to target: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        coordinator.coordinate(
            writingItemAt: source, options: .forMoving,
            writingItemAt: target, options: [], error: &coordinationError
        ) { from, to in
            result = Result {
                guard from.standardizedFileURL.path == source.standardizedFileURL.path,
                    to.standardizedFileURL.path == target.standardizedFileURL.path
                else {
                    throw BoxError("文件位置已改变，请重新拖入。")
                }
                try transfer(from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw BoxError("无法协调文件移动。") }
        try result.get()
    }

    /// Test hooks run at the same commit boundaries as the real filesystem operations.
    static func transfer(
        _ source: URL, to target: URL,
        afterCopy: (URL) throws -> Void = { _ in },
        beforeRemoval: () throws -> Void = {}
    ) throws {
        try Task.checkCancellation()
        let src = open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard src >= 0 else { throw systemError() }
        let input = FileHandle(fileDescriptor: src, closeOnDealloc: true)
        defer { try? input.close() }
        let original = try Version(handle: input)
        let stage = target.deletingLastPathComponent().appending(path: ".deskbox-\(UUID()).partial")
        let dst = open(stage.path, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard dst >= 0 else { throw systemError() }
        let output = FileHandle(fileDescriptor: dst, closeOnDealloc: true)
        var published = false
        defer {
            if !published, let held = try? Version(handle: output), (try? Version(at: stage)) == held {
                unlink(stage.path)
            }
            try? output.close()
        }

        guard let state = copyfile_state_alloc() else { throw systemError() }
        defer { copyfile_state_free(state) }
        // Returning CONTINUE on a write error tells copyfile to retry indefinitely.
        // Preserve the original errno because QUIT may translate it to ECANCELED.
        let callback: copyfile_callback_t = { _, stage, _, _, _, context in
            if stage == COPYFILE_ERR {
                context?.assumingMemoryBound(to: Int32.self).pointee = errno
                return COPYFILE_QUIT
            }
            return Task.isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        var callbackError: Int32 = 0
        try withUnsafeMutablePointer(to: &callbackError) { code in
            guard
                copyfile_state_set(
                    state, UInt32(COPYFILE_STATE_STATUS_CB),
                    unsafeBitCast(callback, to: UnsafeRawPointer.self)) == 0,
                copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), code) == 0
            else {
                throw systemError()
            }
            if fcopyfile(src, dst, state, copyfile_flags_t(COPYFILE_ALL)) != 0 || code.pointee != 0 {
                let failure = code.pointee == 0 ? errno : code.pointee
                try Task.checkCancellation()
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure))
            }
        }
        try output.synchronize()
        try afterCopy(stage)
        let copied = try Version(handle: output)
        guard copied.size == original.size else { throw BoxError("文件长度不一致，已保留原件。") }
        try input.seek(toOffset: 0)
        try output.seek(toOffset: 0)
        var remaining = original.size
        while remaining > 0 {
            try Task.checkCancellation()
            let length = Int(min(remaining, 1024 * 1024))
            try autoreleasepool {
                guard let a = try input.read(upToCount: length), a.count == length,
                    let b = try output.read(upToCount: length), a == b
                else {
                    throw BoxError("复制内容校验失败，已保留原件。")
                }
            }
            remaining -= off_t(length)
        }
        try Task.checkCancellation()
        guard try Version(at: source) == original, try Version(at: stage) == copied else {
            throw BoxError("复制过程中文件发生变化，未移除原件。")
        }
        try Storage.moveExclusive(stage, to: target)
        published = true

        // A successful rename changes ctime. Check the open descriptor against the published path again.
        do {
            try beforeRemoval()
            try Task.checkCancellation()
            let final = try Version(handle: output)
            guard final.size == copied.size, final.modified == copied.modified,
                final.modifiedNanos == copied.modifiedNanos, try Version(at: target) == final,
                try Version(at: source) == original, unlink(source.path) == 0
            else {
                throw BoxError("文件状态变化或无法移除源文件。")
            }
        } catch {
            throw BoxError("目标已写入，但未移除源文件。请核对以下位置。\n\(source.path)\n\(target.path)")
        }
    }
}
