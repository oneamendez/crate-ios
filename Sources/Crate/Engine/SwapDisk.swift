// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
#if canImport(zlib)
import zlib
#endif

enum SwapMode: String, Codable, Hashable, Sendable {
    case off, auto, custom
}

/// Per-VM policy. The capacity check runs at each boot, after the
/// runner has limited guest memory to what the device can actually provide.
struct SwapPlan: Codable, Hashable, Sendable {
    var mode: SwapMode = .off
    var sizeGiB = 2
    var compression = true

    // Restrict systemd.swap-extra to the catalog boots we know. Never
    // append a second policy to a custom kernel command line.
    static func supports(imageID: String?, commandLine: String?) -> Bool {
        guard let imageID, let commandLine, commandLine.utf8.count < 256,
              ["ubuntu-gnome", "debian-kde", "debian-xfce", "arch-kde", "arch-xfce"].contains(imageID)
        else { return false }
        return commandLine.split(separator: " ") == ["console=ttyAMA0", "root=/dev/vda", "rw"]
    }

    func sizeMiB(memoryMiB: Int) -> Int {
        switch mode {
        case .off:
            return 0
        case .auto:
            // Half the memory actually assigned at boot, nearest 256 MiB.
            return max(1024, (min(6144, max(0, memoryMiB)) + 256) / 512 * 256)
        case .custom:
            return min(8, max(1, sizeGiB)) * 1024
        }
    }

    func sizeMiB(memoryMiB: Int, freeBytes: Int64) throws -> Int {
        guard mode != .off else { return 0 }
        // Budget for the entire sparse image filling, plus 2 GiB for iPadOS.
        let room = (max(0, freeBytes >> 20) - 2048) / 256 * 256
        let wanted = sizeMiB(memoryMiB: memoryMiB)
        guard room >= 1024, mode == .auto || room >= Int64(wanted) else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        return min(wanted, Int(room))
    }

    func prepare(in directory: URL, memoryMiB: Int) throws -> SwapDisk? {
        let fm = FileManager.default
        guard directory.isFileURL,
              try fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw CocoaError(.fileReadUnsupportedScheme) }
        // Also collect abandoned swap when the option has since been disabled.
        try SwapLease.collect(in: directory)
        guard mode != .off else { return nil }
        let volume = try fm.attributesOfFileSystem(forPath: directory.path)
        guard let free = volume[.systemFreeSize] as? NSNumber else { throw CocoaError(.fileReadUnknown) }
        let size = try sizeMiB(memoryMiB: memoryMiB, freeBytes: free.int64Value)
        let page = try Self.kernelPage(directory.appendingPathComponent("vmlinuz"))
        let uuid = UUID()
        let id = uuid.uuidString.lowercased()
        let lease = try SwapLease(directory: directory, id: id)
        try lease.format(sizeMiB: size, page: page, uuid: uuid)
        // The root disk and seed never change. The new block device is located
        // by UUID, independent of how the guest enumerates its virtio devices.
        let zswap = (mode == .auto || compression) ? "zswap.enabled=1 zswap.max_pool_percent=10" : "zswap.enabled=0"
        let args = "systemd.swap-extra=UUID=\(id):nofail,x-systemd.device-timeout=5s \(zswap)"
        return SwapDisk(lease: lease, arguments: args, sizeMiB: size)
    }

    /// The guest page size comes from Linux's 64-byte arm64 Image header.
    /// The host page size may differ. Never guess for an unknown kernel.
    static func kernelPage(_ file: URL) throws -> Int {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoSuchFile) }
        var attrs = stat()
        guard fstat(fd, &attrs) == 0, (attrs.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            close(fd)
            throw CocoaError(.fileReadCorruptFile)
        }

        var bytes = [UInt8](repeating: 0, count: 64)
        #if canImport(zlib)
        // zlib reads uncompressed files transparently as well as gzip images.
        guard let stream = gzdopen(fd, "rb") else {
            close(fd)
            throw CocoaError(.fileReadUnknown)
        }
        defer { gzclose(stream) }
        let count = bytes.withUnsafeMutableBytes { gzread(stream, $0.baseAddress, UInt32($0.count)) }
        #else
        defer { close(fd) }
        let count = bytes.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        #endif
        guard count == 64, bytes[56..<60].elementsEqual([0x41, 0x52, 0x4d, 0x64]),
              bytes[24] & 1 == 0 else { throw CocoaError(.fileReadCorruptFile) }
        switch (bytes[24] >> 1) & 3 {
        case 1: return 4096
        case 2: return 16384
        case 3: return 65536
        default: throw CocoaError(.fileReadCorruptFile)
        }
    }
}

struct SwapDisk: Sendable {
    fileprivate let lease: SwapLease
    let arguments: String
    let sizeMiB: Int
    var path: String { lease.path }
}

/// The extra descriptor holds an advisory lock for the machine's lifetime.
/// The last reference cleans up, including when boot fails partway through.
/// The descriptor and path are immutable. Only deinit releases the lock.
fileprivate final class SwapLease: @unchecked Sendable {
    private static let prefix = ".crate-swap-"
    private static let suffix = ".img"
    private static let markerAt = 256  // reserved boot area, before the Linux header
    private static func marker(_ id: String) -> Data { Data("crate-swap-v1/\(id)".utf8) }

    let path: String
    private let fd: Int32

    init(directory: URL, id: String) throws {
        path = directory.appendingPathComponent(Self.prefix + id + Self.suffix).path
        fd = open(path, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func format(sizeMiB: Int, page: Int, uuid: UUID) throws {
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                              ofItemAtPath: path)
        #endif
        let length = Int64(sizeMiB) << 20
        var header = Data(count: page)
        func put(_ at: Int, _ data: Data) {
            header.replaceSubrange(at..<(at + data.count), with: data)
        }
        // swap_header_v1, little endian. nr_badpages and unused bytes are zero.
        put(Self.markerAt, Self.marker(uuid.uuidString.lowercased()))
        put(1024, withUnsafeBytes(of: UInt32(1).littleEndian) { Data($0) })
        let last = UInt32(length / Int64(page) - 1)
        put(1028, withUnsafeBytes(of: last.littleEndian) { Data($0) })
        put(1036, withUnsafeBytes(of: uuid.uuid) { Data($0) })
        put(1052, Data("CrateSwap".utf8))
        put(page - 10, Data("SWAPSPACE2".utf8))
        let written = header.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        guard written == page, ftruncate(fd, length) == 0, fsync(fd) == 0 else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        #if canImport(Darwin)
        var url = URL(fileURLWithPath: path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        #endif
    }

    static func collect(in directory: URL) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { continue }
            let id = String(name.dropFirst(prefix.count).dropLast(suffix.count))
            guard UUID(uuidString: id)?.uuidString.lowercased() == id else { continue }
            let path = directory.appendingPathComponent(name).path
            let fd = open(path, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
                  st.st_nlink == 1, st.st_uid == geteuid(), st.st_mode & 0o077 == 0,
                  flock(fd, LOCK_EX | LOCK_NB) == 0 else { continue }
            let expected = marker(id)
            var found = Data(count: expected.count)
            let n = found.withUnsafeMutableBytes {
                pread(fd, $0.baseAddress, $0.count, off_t(markerAt))
            }
            guard n == expected.count, found == expected else { continue }
            unlinkIfSame(path, fd: fd)
        }
    }

    private static func unlinkIfSame(_ path: String, fd: Int32) {
        var owned = stat(), current = stat()
        guard fstat(fd, &owned) == 0, lstat(path, &current) == 0,
              current.st_dev == owned.st_dev, current.st_ino == owned.st_ino else { return }
        _ = unlink(path)
    }

    deinit {
        guard fd >= 0 else { return }
        Self.unlinkIfSame(path, fd: fd)
        close(fd)
    }
}
