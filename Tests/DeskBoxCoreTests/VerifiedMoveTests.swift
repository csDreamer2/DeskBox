import Foundation
import Testing

@testable import DeskBoxCore

private var files: FileManager { .default }

private func withPair(_ test: (URL, URL) throws -> Void) throws {
    let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let source = folder.appending(path: "源文件")
    let target = folder.appending(path: "目标文件")
    try Data([1, 2, 3]).write(to: source)
    try test(source, target)
    #expect(try files.contentsOfDirectory(atPath: folder.path).allSatisfy { !$0.hasSuffix(".partial") })
}

@Test func stagedFiles() throws {
    for count in [0, 3, 1024 * 1024 + 19] {
        try withPair { (source: URL, target: URL) throws -> Void in
            let bytes = Data(repeating: 87, count: count)
            try bytes.write(to: source)
            try VerifiedMove.transfer(source, to: target)
            #expect(try Data(contentsOf: target) == bytes)
            #expect(!files.fileExists(atPath: source.path))
        }
    }
}

@Test func rejectCorruptCopy() throws {
    try withPair { (source: URL, target: URL) throws -> Void in
        #expect(throws: (any Error).self) {
            try VerifiedMove.transfer(
                source, to: target,
                afterCopy: { temp in
                    try Data([1, 0, 3]).write(to: temp)
                })
        }
        #expect(try Data(contentsOf: source) == Data([1, 2, 3]))
        #expect(!files.fileExists(atPath: target.path))
    }
}

@Test func sourceChangedDuringCopy() throws {
    try withPair { (source: URL, target: URL) throws -> Void in
        #expect(throws: (any Error).self) {
            try VerifiedMove.transfer(
                source, to: target,
                afterCopy: { _ in
                    try Data([7, 8, 9]).write(to: source, options: .atomic)
                })
        }
        #expect(try Data(contentsOf: source) == Data([7, 8, 9]))
        #expect(!files.fileExists(atPath: target.path))
    }
}

@Test func cancelledTransfer() async throws {
    let operation = Task.detached {
        try withPair { (source: URL, target: URL) throws -> Void in
            #expect(throws: CancellationError.self) {
                try VerifiedMove.transfer(
                    source, to: target,
                    afterCopy: { _ in
                        withUnsafeCurrentTask { $0?.cancel() }
                    })
            }
            #expect(try Data(contentsOf: source) == Data([1, 2, 3]))
            #expect(!files.fileExists(atPath: target.path))
        }
    }
    try await operation.value
}

@Test func conflictAtCommit() throws {
    try withPair { (source: URL, target: URL) throws -> Void in
        #expect(throws: (any Error).self) {
            try VerifiedMove.transfer(
                source, to: target,
                afterCopy: { _ in
                    try Data([42]).write(to: target)
                })
        }
        #expect(try Data(contentsOf: source) == Data([1, 2, 3]))
        #expect(try Data(contentsOf: target) == Data([42]))
    }
}

@Test func failureAfterCommit() throws {
    try withPair { (source: URL, target: URL) throws -> Void in
        #expect(throws: BoxError.self) {
            try VerifiedMove.transfer(
                source, to: target,
                beforeRemoval: {
                    throw CocoaError(.fileWriteNoPermission)
                })
        }
        #expect(try Data(contentsOf: source) == Data([1, 2, 3]))
        #expect(try Data(contentsOf: target) == Data([1, 2, 3]))
    }
}

private let volume = ProcessInfo.processInfo.environment["DESKBOX_TEST_VOLUME"]

@Suite(.serialized)
struct VolumeTests {
    @Test(.enabled(if: volume != nil)) func externalVolume() throws {
        let path = try #require(volume)
        let remote = URL(fileURLWithPath: path, isDirectory: true).appending(path: UUID().uuidString)
        let local = files.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        try files.createDirectory(at: remote, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: remote) }
        let storage = Storage(
            root: local.appending(path: "Boxes"), config: local.appending(path: "layout.json"))
        defer { try? files.removeItem(at: local) }
        let box = try storage.create()
        let source = remote.appending(path: "跨卷测试.bin")
        let data = Data(repeating: 99, count: 3 * 1024 * 1024 + 27)
        try data.write(to: source)
        let sourceVolume = try remote.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        let boxVolume = try local.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        try #require(sourceVolume != boxVolume)
        let imported = try storage.importItem(source, into: box)
        #expect(try Data(contentsOf: imported) == data)
        #expect(!files.fileExists(atPath: source.path))
        try Data([7]).write(to: source)
        #expect(throws: (any Error).self) { try storage.importItem(source, into: box) }
        #expect(try Data(contentsOf: source) == Data([7]))
        let duplicate = try storage.importItem(source, into: box, keepBoth: true)
        #expect(try Data(contentsOf: duplicate) == Data([7]))
        #expect(try Data(contentsOf: imported) == data)
    }

    @Test(
        .enabled(if: volume != nil && ProcessInfo.processInfo.environment["DESKBOX_TEST_SMALL_IMAGE"] == "1"))
    func insufficientSpace() throws {
        let path = try #require(volume)
        let mount = URL(fileURLWithPath: path, isDirectory: true)
        let info = try mount.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeNameKey])
        try #require(info.volumeName == "DeskBoxQA")
        try #require((info.volumeTotalCapacity ?? .max) <= 128 * 1024 * 1024)
        let folder = mount.appending(path: UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let target = folder.appending(path: "too-large")
        let source = files.temporaryDirectory.appending(path: UUID().uuidString)
        try Data([1]).write(to: source)
        defer { try? files.removeItem(at: source) }
        let writer = try FileHandle(forWritingTo: source)
        try writer.truncate(atOffset: 132 * 1024 * 1024)
        try writer.close()
        do {
            try VerifiedMove.move(source, to: target)
            Issue.record("Unexpected success with an undersized destination")
        } catch {
            let failure = error as NSError
            #expect(failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOSPC))
        }
        #expect(files.fileExists(atPath: source.path))
        #expect(try files.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}

@Test func destinationReplacedBeforeRemoval() throws {
    try withPair { (source: URL, target: URL) throws -> Void in
        #expect(throws: BoxError.self) {
            try VerifiedMove.transfer(
                source, to: target,
                beforeRemoval: {
                    try Data([9, 9, 9]).write(to: target, options: .atomic)
                })
        }
        #expect(try Data(contentsOf: source) == Data([1, 2, 3]))
        #expect(try Data(contentsOf: target) == Data([9, 9, 9]))
    }
}
