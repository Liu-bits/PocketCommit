import Foundation
import Compression

/// 最小 ZIP 读取器：只支持 stored / deflate（GitHub 产物与日志都是这两种）。
/// 不引入第三方依赖。解压 IPA 产物、读 Actions 日志 zip 都用它。
enum ZipExtractor {
    struct Entry {
        let name: String
        let data: Data
    }

    enum ZipError: LocalizedError {
        case invalid
        case unsupportedMethod(UInt16)
        case inflateFailed
        case tooLarge
        case encrypted
        var errorDescription: String? {
            switch self {
            case .invalid: return NSLocalizedString("压缩包格式无法识别", comment: "")
            case .unsupportedMethod(let m): return String(format: NSLocalizedString("不支持的压缩方式（%lld）", comment: ""), Int(m))
            case .inflateFailed: return NSLocalizedString("解压失败，文件可能损坏", comment: "")
            case .tooLarge: return NSLocalizedString("压缩包太大了（ZIP64 或单文件过大），暂不支持解压", comment: "")
            case .encrypted: return NSLocalizedString("压缩包已加密，暂不支持解压", comment: "")
            }
        }
    }

    /// 单文件解压后上限：防损坏/恶意包头声明天文数字把内存撑爆。
    static let maxEntryBytes = 1_500_000_000

    static func extractAll(from zipData: Data) throws -> [Entry] {
        let bytes = [UInt8](zipData)
        guard bytes.count > 22 else { throw ZipError.invalid }

        // 找 End Of Central Directory（签名 0x06054b50），从尾部回扫注释区
        var eocd = -1
        let minPos = max(0, bytes.count - 22 - 65536)
        var i = bytes.count - 22
        while i >= minPos {
            if readU32(bytes, i) == 0x0605_4b50 {
                // 注释长度必须正好对上剩余字节，免得把注释里伪造的签名当真
                let commentLen = Int(readU16(bytes, i + 20))
                if i + 22 + commentLen == bytes.count { eocd = i; break }
            }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.invalid }
        let total = Int(readU16(bytes, eocd + 10))
        var offset = Int(readU32(bytes, eocd + 16))
        // ZIP64 的哨兵值：条数/偏移超出普通格式，如实报错而不是读错位
        if total == 0xFFFF || offset == 0xFFFF_FFFF { throw ZipError.tooLarge }

        var entries: [Entry] = []
        for _ in 0..<total {
            guard offset + 46 <= bytes.count, readU32(bytes, offset) == 0x0201_4b50 else {
                throw ZipError.invalid
            }
            let flags = readU16(bytes, offset + 8)
            if flags & 0x1 != 0 { throw ZipError.encrypted }
            let method = readU16(bytes, offset + 10)
            let compressedSize = Int(readU32(bytes, offset + 20))
            let uncompressedSize = Int(readU32(bytes, offset + 24))
            if compressedSize == 0xFFFF_FFFF || uncompressedSize == 0xFFFF_FFFF
                || uncompressedSize > maxEntryBytes {
                throw ZipError.tooLarge
            }
            let nameLen = Int(readU16(bytes, offset + 28))
            let extraLen = Int(readU16(bytes, offset + 30))
            let commentLen = Int(readU16(bytes, offset + 32))
            let localOffset = Int(readU32(bytes, offset + 42))
            if localOffset == 0xFFFF_FFFF { throw ZipError.tooLarge }
            let nameStart = offset + 46
            guard nameStart + nameLen <= bytes.count else { throw ZipError.invalid }
            let nameBytes = Array(bytes[nameStart..<(nameStart + nameLen)])
            // 非 UTF-8 文件名退回 Latin-1，至少名字不为空、IPA 还能认出来
            let name = String(bytes: nameBytes, encoding: .utf8)
                ?? String(bytes: nameBytes, encoding: .isoLatin1) ?? ""
            offset = nameStart + nameLen + extraLen + commentLen

            if name.hasSuffix("/") { continue }  // 目录

            // 本地文件头
            guard localOffset + 30 <= bytes.count,
                  readU32(bytes, localOffset) == 0x0403_4b50 else { throw ZipError.invalid }
            let localNameLen = Int(readU16(bytes, localOffset + 26))
            let localExtraLen = Int(readU16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            guard dataStart + compressedSize <= bytes.count else { throw ZipError.invalid }
            let compressed = Data(bytes[dataStart..<(dataStart + compressedSize)])

            let data: Data
            switch method {
            case 0:
                data = compressed
            case 8:
                data = try inflate(compressed, expectedSize: uncompressedSize)
            default:
                throw ZipError.unsupportedMethod(method)
            }
            entries.append(Entry(name: name, data: data))
        }
        return entries
    }

    static func extractTextEntries(from zipData: Data) throws -> [(name: String, text: String)] {
        try extractAll(from: zipData).compactMap { entry in
            guard let text = String(data: entry.data, encoding: .utf8) else { return nil }
            return (entry.name, text)
        }
    }

    /// 从产物 zip 里取出 IPA（只留 IPA 本身）。没有 IPA 时返回 nil。
    static func extractIPA(from zipData: Data) throws -> (name: String, data: Data)? {
        let entries = try extractAll(from: zipData)
        guard let ipa = entries.first(where: { $0.name.lowercased().hasSuffix(".ipa") }) else {
            return nil
        }
        return ((ipa.name as NSString).lastPathComponent, ipa.data)
    }

    private static func inflate(_ data: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                guard let dstBase = dst.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let srcBase = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                // COMPRESSION_ZLIB 在 Apple Compression 框架里是 raw DEFLATE
                return compression_decode_buffer(dstBase, expectedSize,
                                                 srcBase, data.count,
                                                 nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { throw ZipError.inflateFailed }
        return output
    }

    private static func readU16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }
    private static func readU32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }
}
