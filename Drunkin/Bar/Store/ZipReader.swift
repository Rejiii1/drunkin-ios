import Compression
import Foundation

/// Just enough zip to read the web app's export.zip: the central directory,
/// stored or deflated entries. Bounded so a hostile file can't blow up memory.
enum ZipReader {
    enum Failure: Error { case notAZip, tooBig, unsupported }

    static let maxEntries = 20_000
    static let maxEntryBytes = 60_000_000
    static let maxTotalBytes = 600_000_000

    static func isZip(_ d: Data) -> Bool { d.count >= 4 && d.prefix(4).elementsEqual([0x50, 0x4B, 0x03, 0x04]) }

    /// Entry names to bytes. `want` filters by name before anything is inflated.
    static func entries(_ d: Data, want: (String) -> Bool = { _ in true }) throws -> [String: Data] {
        let b = [UInt8](d)
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { i + 3 < b.count ? u16(i) | u16(i + 2) << 16 : 0 }

        var eocd = -1
        var i = b.count - 22
        let stop = max(0, b.count - 22 - 65_557)
        while i >= stop {
            if b[i] == 0x50 && b[i + 1] == 0x4B && b[i + 2] == 0x05 && b[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw Failure.notAZip }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        guard count <= maxEntries else { throw Failure.tooBig }

        var out: [String: Data] = [:]
        var total = 0
        for _ in 0..<count {
            guard u32(p) == 0x02014B50 else { throw Failure.notAZip }
            let method = u16(p + 10)
            let csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), xlen = u16(p + 30), clen = u16(p + 32)
            let local = u32(p + 42)
            guard p + 46 + nlen <= b.count else { throw Failure.notAZip }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            p += 46 + nlen + xlen + clen

            guard want(name), !name.hasSuffix("/") else { continue }
            guard usize <= maxEntryBytes, csize <= maxEntryBytes else { throw Failure.tooBig }
            total += usize
            guard total <= maxTotalBytes else { throw Failure.tooBig }
            guard u32(local) == 0x04034B50 else { throw Failure.notAZip }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start >= 0, start + csize <= b.count else { throw Failure.notAZip }
            let raw = Data(b[start..<(start + csize)])
            switch method {
            case 0: out[name] = raw
            case 8: out[name] = try inflate(raw, size: usize)
            default: throw Failure.unsupported
            }
        }
        return out
    }

    private static func inflate(_ data: Data, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var dst = [UInt8](repeating: 0, count: size)
        let n = data.withUnsafeBytes { src -> Int in
            guard let base = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(&dst, size, base, data.count, nil, COMPRESSION_ZLIB)
        }
        guard n == size else { throw Failure.notAZip }
        return Data(dst)
    }
}
