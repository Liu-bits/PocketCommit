//
//  XZStreamDecoder.swift
//  PocketCommit
//
//  从 MiniXcode main（commit 95b1ad6）搬入的 XZ 解码器，按 PocketCommit 适配。
//  来源：https://github.com/Liu-bits/MiniXcode （AGPL-3.0，与本项目许可一致）
//
//  Pure Swift .xz (LZMA2) decoder for pbzx 'x' chunks in Xcode .xip files.
//  Apple Compression framework 的 COMPRESSION_LZMA 不保证接受 XZ 容器；
//  真实 .xip 的 pbzx 'x' 块是完整 XZ 流（见 unpbzx / iosbox 的 xz 解码），
//  因此这里按 XZ 规范独立实现容器解析 + LZMA2/LZMA 解码，用于 pbzx 'x' 与
//  任何以 XZ magic 开头的 LZMA 数据；非 XZ 的 LZMA 数据仍回退系统
//  COMPRESSION_LZMA。
//
//  协议与开源参考（只参考协议事实/公开算法结构，独立实现，未拷贝源码）：
//  - The .xz File Format 1.2.1（https://tukaani.org/xz/xz-file-format.txt，
//    该规范文档已放入 public domain）：Stream Header/Footer、Block Header、
//    Filter Flags（LZMA2 id 0x21）、Index、CRC32/CRC64/SHA-256 Check。
//  - XZ Utils / LZMA SDK 的 LZMA 范围编码与概率模型算法事实（XZ Utils 为
//    0BSD/public domain 系；LZMA SDK 为 public domain）。
//  - SWCompression（https://github.com/tsolomko/SWCompression，MIT License，
//    Copyright (c) 2026 Timofey Solomko）：核对 XZ/LZMA2/LZMA 解码器结构、
//    LZMA2 控制字节与 LZMA 概率布局。
//
//  MIT License (SWCompression notice):
//  Permission is hereby granted, free of charge, to any person obtaining a copy
//  of this software and associated documentation files (the "Software"), to deal
//  in the Software without restriction, including without limitation the rights
//  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//  copies of the Software, and to permit persons to whom the Software is
//  furnished to do so, subject to the following conditions:
//  The above copyright notice and this permission notice shall be included in all
//  copies or substantial portions of the Software.
//  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//  SOFTWARE.
//

import Foundation

enum XZStreamDecoder {

    struct Failure: Error {
        let detail: String
    }

    /// 单次解码输出上限。真实 Xcode .xip 的 pbzx 块常见 16 MiB；
    /// AEA segment 上限 64 MiB；超过上限直接报真实原因，避免 iOS 内存被杀。
    static let maxDecodedBytes = 64 * 1024 * 1024

    private static let xzMagic: [UInt8] = [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]

    static func hasXZMagic(_ data: Data) -> Bool {
        XZStreamDecoder.hasXZMagic(Array(data.prefix(xzMagic.count)))
    }

    static func hasXZMagic(_ bytes: [UInt8]) -> Bool {
        bytes.count >= xzMagic.count && Array(bytes.prefix(xzMagic.count)) == xzMagic
    }

    static func decode(_ data: Data, expectedSize: UInt64?, context: String) throws -> Data {
        if let expectedSize, expectedSize > UInt64(maxDecodedBytes) {
            throw XcodeArchiveError.decompressionFailed(
                context: "\(context)：XZ 声明解压大小 \(expectedSize) 字节超过内存上限 \(maxDecodedBytes) 字节"
            )
        }
        let bytes = [UInt8](data)
        do {
            return try decodeStreams(bytes, expectedSize: expectedSize)
        } catch let failure as Failure {
            throw XcodeArchiveError.decompressionFailed(
                context: "\(context)：\(failure.detail)"
            )
        }
    }

    // MARK: - 流 / 块 / Index / Footer

    private static func decodeStreams(_ bytes: [UInt8], expectedSize: UInt64?) throws -> Data {
        guard !bytes.isEmpty else {
            throw Failure(detail: "XZ 数据为空")
        }
        let maxOutput = expectedSize.map { Int(clamping: $0) } ?? maxDecodedBytes
        var reader = ByteReader(bytes)
        var output = Data()
        if let expectedSize {
            output.reserveCapacity(min(Int(clamping: expectedSize), 4 * 1024 * 1024))
        }
        var sawStream = false
        while reader.remaining > 0 {
            guard reader.remaining >= 12 else {
                throw Failure(detail: "XZ 流尾部只剩 \(reader.remaining) 字节，不足以构成 Stream Header/Footer")
            }
            let magic = try reader.readBytes(6, "XZ Stream Header magic")
            guard magic == xzMagic else {
                throw Failure(detail: "XZ magic 不匹配：\(hex(magic))")
            }
            let flagsBytes = try reader.readBytes(2, "XZ Stream Flags")
            let streamFlags = UInt16(flagsBytes[0]) | (UInt16(flagsBytes[1]) << 8)
            let flagsCRC = try reader.readUInt32LE("XZ Stream Header CRC32")
            guard crc32(flagsBytes) == flagsCRC else {
                throw Failure(detail: "XZ Stream Header CRC32 校验失败")
            }
            guard flagsBytes[0] == 0, (flagsBytes[1] & 0xF0) == 0 else {
                throw Failure(detail: "XZ Stream Flags 保留位不是 0：\(hex(flagsBytes))")
            }
            let checkType = flagsBytes[1] & 0x0F
            guard let checkSize = checkByteCount(for: checkType) else {
                throw Failure(detail: "不支持的 XZ 校验类型 0x\(String(checkType, radix: 16))")
            }
            sawStream = true

            var blocks: [(unpaddedSize: Int, uncompressedSize: Int)] = []
            var indexSize = 0
            while true {
                let blockHeaderByte = try reader.readByte("XZ Block Header/Index Indicator")
                if blockHeaderByte == 0 {
                    indexSize = try parseIndex(
                        bytes: bytes, reader: &reader, blocks: blocks
                    )
                    break
                }
                let outputCount = output.count
                try parseBlock(
                    bytes: bytes,
                    reader: &reader,
                    blockHeaderByte: blockHeaderByte,
                    checkType: checkType,
                    checkSize: checkSize,
                    maxOutput: maxOutput,
                    outputCount: outputCount,
                    output: &output,
                    blocks: &blocks
                )
                guard output.count <= maxOutput else {
                    throw Failure(detail: "XZ 解压结果 \(output.count) 字节超过声明/内存上限 \(maxOutput) 字节")
                }
            }
            try parseFooter(
                reader: &reader,
                streamFlags: streamFlags,
                indexSize: indexSize
            )
            // Stream Padding：仅允许 0 字节且长度为 4 的倍数。
            let paddingStart = reader.offset
            while reader.offset < reader.end, bytes[reader.offset] == 0 {
                reader.offset += 1
            }
            let paddingCount = reader.offset - paddingStart
            if paddingCount % 4 != 0 {
                throw Failure(detail: "XZ Stream Padding \(paddingCount) 字节不是 4 的倍数")
            }
        }
        guard sawStream else {
            throw Failure(detail: "没有可解码的 XZ 流")
        }
        if let expectedSize, UInt64(output.count) != expectedSize {
            throw Failure(
                detail: "XZ 解压得到 \(output.count) 字节，与声明大小 \(expectedSize) 字节不符"
            )
        }
        return output
    }

    private static func parseBlock(
        bytes: [UInt8],
        reader: inout ByteReader,
        blockHeaderByte: UInt8,
        checkType: UInt8,
        checkSize: Int,
        maxOutput: Int,
        outputCount: Int,
        output: inout Data,
        blocks: inout [(unpaddedSize: Int, uncompressedSize: Int)]
    ) throws {
        let blockStart = reader.offset - 1
        let headerSize = (Int(blockHeaderByte) + 1) * 4
        let headerEnd = blockStart + headerSize
        guard headerEnd <= bytes.count else {
            throw Failure(detail: "XZ Block Header 被截断：需要到偏移 \(headerEnd)，文件只有 \(bytes.count) 字节")
        }
        let storedHeaderCRC = readUInt32LE(bytes, headerEnd - 4)
        guard crc32(bytes[blockStart..<(headerEnd - 4)]) == storedHeaderCRC else {
            throw Failure(detail: "XZ Block Header CRC32 校验失败 @\(blockStart)")
        }
        var headerReader = ByteReader(bytes, offset: blockStart + 1, end: headerEnd - 4)
        let blockFlags = try headerReader.readByte("XZ Block Flags")
        guard (blockFlags & 0x3C) == 0 else {
            throw Failure(detail: "XZ Block Flags 保留位不是 0：0x\(String(blockFlags, radix: 16))")
        }
        let filterCount = Int(blockFlags & 0x03) + 1
        let compressedSizeInHeader: Int?
        if (blockFlags & 0x40) != 0 {
            compressedSizeInHeader = try headerReader.readVarInt("XZ Compressed Size")
        } else {
            compressedSizeInHeader = nil
        }
        let uncompressedSizeInHeader: Int?
        if (blockFlags & 0x80) != 0 {
            uncompressedSizeInHeader = try headerReader.readVarInt("XZ Uncompressed Size")
        } else {
            uncompressedSizeInHeader = nil
        }
        guard filterCount == 1 else {
            throw Failure(detail: "不支持的 XZ 过滤器链：\(filterCount) 个过滤器")
        }
        let filterID = try headerReader.readVarInt("XZ Filter ID")
        let propertiesSize = try headerReader.readVarInt("XZ Filter Properties Size")
        guard filterID == 0x21, propertiesSize == 1 else {
            throw Failure(
                detail: "不支持的 XZ 过滤器：id=0x\(String(filterID, radix: 16))，properties=\(propertiesSize)（只支持 LZMA2）"
            )
        }
        let dictionaryProperty = try headerReader.readByte("XZ LZMA2 字典属性")
        while headerReader.offset < headerReader.end {
            guard try headerReader.readByte("XZ Block Header Padding") == 0 else {
                throw Failure(detail: "XZ Block Header Padding 不是 0")
            }
        }

        reader.offset = headerEnd
        let compressedStart = reader.offset
        let compressedLimit: Int
        if let declared = compressedSizeInHeader {
            guard declared > 0, declared <= bytes.count - compressedStart else {
                throw Failure(detail: "XZ Block 声明的压缩大小 \(declared) 超出输入范围")
            }
            compressedLimit = compressedStart + declared
        } else {
            compressedLimit = bytes.count
        }
        var blockReader = ByteReader(bytes, offset: compressedStart, end: compressedLimit)
        let lzma = XZLZMADecoder()
        try lzma.setDictionarySize(dictionaryProperty)
        let blockOutput = try decodeLZMA2(
            bytes: bytes,
            reader: &blockReader,
            lzma: lzma,
            maxOutput: max(maxOutput - outputCount, 0)
        )
        reader.offset = blockReader.offset
        let compressedConsumed = reader.offset - compressedStart
        if let declared = compressedSizeInHeader, declared != compressedConsumed {
            throw Failure(detail: "XZ Block 压缩大小不符：声明 \(declared)，实际 \(compressedConsumed)")
        }
        if let declared = uncompressedSizeInHeader, declared != blockOutput.count {
            throw Failure(detail: "XZ Block 解压大小不符：声明 \(declared)，实际 \(blockOutput.count)")
        }
        if outputCount + blockOutput.count > maxOutput {
            throw Failure(detail: "XZ Block 解压结果超过声明/内存上限 \(maxOutput) 字节")
        }

        // Block Padding 使 Block 总长按 4 字节对齐（Check 长度本身是 4 的倍数）。
        let paddingCount = (4 - (compressedConsumed % 4)) % 4
        for _ in 0..<paddingCount {
            guard try reader.readByte("XZ Block Padding") == 0 else {
                throw Failure(detail: "XZ Block Padding 不是 0")
            }
        }
        let storedCheck = try reader.readBytes(checkSize, "XZ Block Check")
        try verifyCheck(checkType: checkType, output: blockOutput, stored: storedCheck)
        let unpaddedSize = headerSize + compressedConsumed + checkSize
        blocks.append((unpaddedSize: unpaddedSize, uncompressedSize: blockOutput.count))
        output.append(blockOutput)
    }

    private static func parseIndex(
        bytes: [UInt8],
        reader: inout ByteReader,
        blocks: [(unpaddedSize: Int, uncompressedSize: Int)]
    ) throws -> Int {
        // Index Indicator 0x00 已被消费，indexStart 指向它。
        let indexStart = reader.offset - 1
        let recordCount = try reader.readVarInt("XZ Index 记录数")
        guard recordCount == blocks.count else {
            throw Failure(detail: "XZ Index 记录数 \(recordCount) 与已解码 Block 数 \(blocks.count) 不符")
        }
        for block in blocks {
            let unpadded = try reader.readVarInt("XZ Index Unpadded Size")
            let uncompressed = try reader.readVarInt("XZ Index Uncompressed Size")
            guard unpadded == block.unpaddedSize else {
                throw Failure(detail: "XZ Index Unpadded Size 不符：记录 \(unpadded)，实际 \(block.unpaddedSize)")
            }
            guard uncompressed == block.uncompressedSize else {
                throw Failure(detail: "XZ Index Uncompressed Size 不符：记录 \(uncompressed)，实际 \(block.uncompressedSize)")
            }
        }
        while (reader.offset - indexStart) % 4 != 0 {
            guard try reader.readByte("XZ Index Padding") == 0 else {
                throw Failure(detail: "XZ Index Padding 不是 0")
            }
        }
        let crcPosition = reader.offset
        let storedCRC = try reader.readUInt32LE("XZ Index CRC32")
        guard crc32(bytes[indexStart..<crcPosition]) == storedCRC else {
            throw Failure(detail: "XZ Index CRC32 校验失败")
        }
        return reader.offset - indexStart
    }

    private static func parseFooter(
        reader: inout ByteReader,
        streamFlags: UInt16,
        indexSize: Int
    ) throws {
        let footer = try reader.readBytes(12, "XZ Stream Footer")
        let storedCRC = readUInt32LE(footer, 0)
        let backwardSize = readUInt32LE(footer, 4)
        let footerFlags = UInt16(footer[8]) | (UInt16(footer[9]) << 8)
        guard crc32(footer[4..<10]) == storedCRC else {
            throw Failure(detail: "XZ Stream Footer CRC32 校验失败")
        }
        guard (Int(backwardSize) + 1) * 4 == indexSize else {
            throw Failure(detail: "XZ Stream Footer Backward Size 与 Index 大小不符")
        }
        guard footerFlags == streamFlags else {
            throw Failure(detail: "XZ Stream Footer Flags 与 Header 不一致")
        }
        guard footer[10] == 0x59, footer[11] == 0x5A else {
            throw Failure(detail: "XZ Stream Footer magic 不是 YZ")
        }
    }

    private static func checkByteCount(for checkType: UInt8) -> Int? {
        switch checkType {
        case 0x00: return 0
        case 0x01: return 4
        case 0x04: return 8
        case 0x0A: return 32
        default: return nil
        }
    }

    private static func verifyCheck(checkType: UInt8, output: Data, stored: [UInt8]) throws {
        switch checkType {
        case 0x00:
            return
        case 0x01:
            guard stored.count == 4, crc32(output) == readUInt32LE(stored, 0) else {
                throw Failure(detail: "XZ Block CRC32 校验失败")
            }
        case 0x04:
            guard stored.count == 8, crc64(output) == readUInt64LE(stored, 0) else {
                throw Failure(detail: "XZ Block CRC64 校验失败")
            }
        case 0x0A:
            guard stored.count == 32, ArchiveSHA256.hash(output) == Data(stored) else {
                throw Failure(detail: "XZ Block SHA-256 校验失败")
            }
        default:
            throw Failure(detail: "不支持的 XZ 校验类型 0x\(String(checkType, radix: 16))")
        }
    }

    // MARK: - LZMA2

    private static func decodeLZMA2(
        bytes: [UInt8],
        reader: inout ByteReader,
        lzma: XZLZMADecoder,
        maxOutput: Int
    ) throws -> Data {
        while true {
            let control = try reader.readByte("LZMA2 控制字节")
            switch control {
            case 0x00:
                return lzma.out
            case 0x01, 0x02:
                if control == 0x01 {
                    lzma.resetDictionary()
                }
                let sizeMinusOneRaw = try reader.readUInt16BE("LZMA2 未压缩块大小")
                let size = Int(sizeMinusOneRaw) + 1
                guard lzma.out.count + size <= maxOutput else {
                    throw Failure(detail: "LZMA2 未压缩块使输出超过声明/内存上限 \(maxOutput) 字节")
                }
                let raw = try reader.readBytes(size, "LZMA2 未压缩数据")
                lzma.appendUncompressed(raw)
            case 0x03...0x7F:
                throw Failure(detail: "LZMA2 控制字节无效：0x\(String(control, radix: 16))")
            default:
                let uncompressedHigh = Int(control & 0x1F)
                let uncompressedMid = Int(try reader.readByte("LZMA2 未压缩大小"))
                let uncompressedLow = Int(try reader.readByte("LZMA2 未压缩大小"))
                let uncompressedSize = (uncompressedHigh << 16) + (uncompressedMid << 8) + uncompressedLow + 1
                let compressedHigh = Int(try reader.readByte("LZMA2 压缩大小"))
                let compressedLow = Int(try reader.readByte("LZMA2 压缩大小"))
                let compressedSize = (compressedHigh << 8) + compressedLow + 1
                let reset = Int((control >> 5) & 0x03)
                let propertyByte: UInt8?
                if reset >= 2 {
                    propertyByte = try reader.readByte("LZMA2 属性字节")
                } else {
                    propertyByte = nil
                }
                guard compressedSize <= reader.end - reader.offset else {
                    throw Failure(
                        detail: "LZMA2 压缩块需要 \(compressedSize) 字节，只剩 \(reader.end - reader.offset) 字节"
                    )
                }
                let chunkStart = reader.offset
                try lzma.decodeChunk(
                    bytes: bytes,
                    start: chunkStart,
                    end: chunkStart + compressedSize,
                    uncompressedSize: uncompressedSize,
                    reset: reset,
                    propertyByte: propertyByte,
                    maxOutput: maxOutput
                )
                reader.offset = chunkStart + compressedSize
            }
        }
    }

    // MARK: - 校验和

    private static let crc32Table: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for index in 0..<256 {
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) != 0 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
            }
            table[index] = value
        }
        return table
    }()

    private static let crc64Table: [UInt64] = {
        var table = [UInt64](repeating: 0, count: 256)
        for index in 0..<256 {
            var value = UInt64(index)
            for _ in 0..<8 {
                value = (value & 1) != 0
                    ? (0xC96C_5795_D787_0F42 ^ (value >> 1)) : (value >> 1)
            }
            table[index] = value
        }
        return table
    }()

    private static func crc32<S: Sequence>(_ data: S) -> UInt32 where S.Element == UInt8 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crc32Table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func crc64<S: Sequence>(_ data: S) -> UInt64 where S.Element == UInt8 {
        var crc: UInt64 = 0xFFFF_FFFF_FFFF_FFFF
        for byte in data {
            crc = crc64Table[Int((crc ^ UInt64(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF_FFFF_FFFF
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 字节读取

private struct ByteReader {
    let bytes: [UInt8]
    var offset: Int
    let end: Int

    init(_ bytes: [UInt8], offset: Int = 0, end: Int? = nil) {
        self.bytes = bytes
        self.offset = offset
        self.end = end ?? bytes.count
    }

    var remaining: Int { end - offset }

    mutating func readByte(_ what: String) throws -> UInt8 {
        guard offset < end else {
            throw XZStreamDecoder.Failure(detail: "\(what)：数据提前结束")
        }
        let value = bytes[offset]
        offset += 1
        return value
    }

    mutating func readBytes(_ count: Int, _ what: String) throws -> [UInt8] {
        guard count >= 0, count <= end - offset else {
            throw XZStreamDecoder.Failure(
                detail: "\(what)：需要 \(count) 字节，只剩 \(end - offset) 字节"
            )
        }
        let value = Array(bytes[offset..<(offset + count)])
        offset += count
        return value
    }

    mutating func readUInt16BE(_ what: String) throws -> UInt16 {
        let data = try readBytes(2, what)
        return (UInt16(data[0]) << 8) | UInt16(data[1])
    }

    mutating func readUInt32LE(_ what: String) throws -> UInt32 {
        let data = try readBytes(4, what)
        return UInt32(data[0]) | (UInt32(data[1]) << 8)
            | (UInt32(data[2]) << 16) | (UInt32(data[3]) << 24)
    }

    mutating func readVarInt(_ what: String) throws -> Int {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        for _ in 0..<9 {
            let byte = try readByte(what)
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                guard result <= UInt64(Int.max) else {
                    throw XZStreamDecoder.Failure(detail: "\(what)：变长整数超出范围")
                }
                return Int(result)
            }
            shift += 7
        }
        throw XZStreamDecoder.Failure(detail: "\(what)：变长整数超过 9 字节")
    }
}

private func readUInt32LE(_ bytes: [UInt8], _ offset: Int = 0) -> UInt32 {
    UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
        | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
}

private func readUInt64LE(_ bytes: [UInt8], _ offset: Int = 0) -> UInt64 {
    var value: UInt64 = 0
    for index in 0..<8 {
        value |= UInt64(bytes[offset + index]) << UInt64(index * 8)
    }
    return value
}

// MARK: - LZMA 范围解码器

private struct XZRangeDecoder {
    let bytes: [UInt8]
    var offset: Int
    let end: Int
    var range: UInt32 = 0xFFFF_FFFF
    var code: UInt32 = 0

    init(bytes: [UInt8], start: Int, end: Int) throws {
        guard start >= 0, end <= bytes.count, start + 5 <= end else {
            throw XZStreamDecoder.Failure(detail: "LZMA 范围解码器初始化数据不足")
        }
        guard bytes[start] == 0 else {
            throw XZStreamDecoder.Failure(detail: "LZMA 范围解码器首字节不是 0")
        }
        self.bytes = bytes
        self.offset = start + 5
        self.end = end
        self.code = (UInt32(bytes[start + 1]) << 24) | (UInt32(bytes[start + 2]) << 16)
            | (UInt32(bytes[start + 3]) << 8) | UInt32(bytes[start + 4])
    }

    private mutating func nextByte() throws -> UInt32 {
        guard offset < end else {
            throw XZStreamDecoder.Failure(detail: "LZMA 压缩数据提前结束")
        }
        let value = UInt32(bytes[offset])
        offset += 1
        return value
    }

    private mutating func normalize() throws {
        if range < 0x0100_0000 {
            range = range &<< 8
            code = (code &<< 8) | (try nextByte())
        }
    }

    mutating func decodeBit(_ probs: inout [Int], _ index: Int) throws -> Int {
        try normalize()
        let prob = probs[index]
        let bound = (range >> 11) &* UInt32(prob)
        if code < bound {
            probs[index] = prob + ((2048 - prob) >> 5)
            range = bound
            return 0
        }
        probs[index] = prob - (prob >> 5)
        code = code &- bound
        range = range &- bound
        return 1
    }

    mutating func decodeDirectBits(_ count: Int) throws -> Int {
        var result: UInt32 = 0
        for _ in 0..<count {
            try normalize()
            range >>= 1
            if code >= range {
                code = code &- range
                result = (result &<< 1) | 1
            } else {
                result = result &<< 1
            }
        }
        return Int(result)
    }
}

// MARK: - LZMA 概率树 / 长度解码

private func decodeBitTree(
    _ rangeDecoder: inout XZRangeDecoder,
    _ probs: inout [Int],
    bits: Int
) throws -> Int {
    var symbol = 1
    for _ in 0..<bits {
        symbol = (symbol << 1) | (try rangeDecoder.decodeBit(&probs, symbol))
    }
    return symbol - (1 << bits)
}

private func decodeReverseBitTree(
    _ rangeDecoder: inout XZRangeDecoder,
    _ probs: inout [Int],
    startIndex: Int,
    bits: Int
) throws -> Int {
    var symbol = 0
    var model = 1
    for index in 0..<bits {
        let bit = try rangeDecoder.decodeBit(&probs, startIndex + model)
        model = (model << 1) | bit
        symbol |= bit << index
    }
    return symbol
}

private final class XZLenDecoder {
    // 单概率也放进 [Int]，统一传给 decodeBit(_ probs: inout [Int], _ index: Int)。
    var choice = [1024]
    var choice2 = [1024]
    var low: [[Int]]
    var mid: [[Int]]
    var high: [Int]

    init() {
        low = Array(repeating: Array(repeating: 1024, count: 8), count: 16)
        mid = Array(repeating: Array(repeating: 1024, count: 8), count: 16)
        high = Array(repeating: 1024, count: 256)
    }

    func reset() {
        choice = [1024]
        choice2 = [1024]
        low = Array(repeating: Array(repeating: 1024, count: 8), count: 16)
        mid = Array(repeating: Array(repeating: 1024, count: 8), count: 16)
        high = Array(repeating: 1024, count: 256)
    }

    func decode(_ rangeDecoder: inout XZRangeDecoder, posState: Int) throws -> Int {
        if try rangeDecoder.decodeBit(&choice, 0) == 0 {
            return try decodeBitTree(&rangeDecoder, &low[posState], bits: 3)
        }
        if try rangeDecoder.decodeBit(&choice2, 0) == 0 {
            return 8 + (try decodeBitTree(&rangeDecoder, &mid[posState], bits: 3))
        }
        return 16 + (try decodeBitTree(&rangeDecoder, &high, bits: 8))
    }
}

// MARK: - LZMA 解码器（单个 XZ Block 的 LZMA2 流）

private final class XZLZMADecoder {
    private var lc = 3
    private var lp = 0
    private var pb = 2
    private var dictionarySize = 1 << 24
    private var dictionaryStart = 0
    private var state = 0
    private var rep0 = 0
    private var rep1 = 0
    private var rep2 = 0
    private var rep3 = 0
    private var probabilities = [Int]()
    private var literalProbabilities = [[Int]]()
    private var posSlotDecoders = [[Int]]()
    private var alignProbabilities = [Int]()
    private var posDecoders = [Int]()
    private let lengthDecoder = XZLenDecoder()
    private let repLengthDecoder = XZLenDecoder()

    var out = Data()

    init() {
        resetState()
    }

    func setDictionarySize(_ propertyByte: UInt8) throws {
        let bits = Int(propertyByte & 0x3F)
        guard (propertyByte & 0xC0) == 0, bits <= 40 else {
            throw XZStreamDecoder.Failure(
                detail: "LZMA2 字典属性无效：0x\(String(propertyByte, radix: 16))"
            )
        }
        if bits == 40 {
            dictionarySize = Int(UInt32.max)
        } else {
            let base = UInt64(2 | (bits & 1))
            let size = base << UInt64(bits / 2 + 11)
            dictionarySize = Int(min(size, UInt64(Int.max)))
        }
    }

    func resetDictionary() {
        dictionaryStart = out.count
    }

    func resetState() {
        state = 0
        rep0 = 0
        rep1 = 0
        rep2 = 0
        rep3 = 0
        probabilities = Array(repeating: 1024, count: 432)
        literalProbabilities = Array(
            repeating: Array(repeating: 1024, count: 0x300),
            count: 1 << (lc + lp)
        )
        posSlotDecoders = Array(
            repeating: Array(repeating: 1024, count: 64),
            count: 4
        )
        alignProbabilities = Array(repeating: 1024, count: 16)
        posDecoders = Array(repeating: 1024, count: 115)
        lengthDecoder.reset()
        repLengthDecoder.reset()
    }

    private func updateProperties(_ propertyByte: UInt8) throws {
        let value = Int(propertyByte)
        guard value < 9 * 5 * 5 else {
            throw XZStreamDecoder.Failure(detail: "LZMA 属性字节无效：\(value)")
        }
        let newLC = value % 9
        let newLP = (value / 9) % 5
        let newPB = (value / 9) / 5
        guard newLC + newLP <= 4, newPB <= 4 else {
            throw XZStreamDecoder.Failure(
                detail: "LZMA 属性超出范围：lc=\(newLC) lp=\(newLP) pb=\(newPB)"
            )
        }
        lc = newLC
        lp = newLP
        pb = newPB
    }

    func appendUncompressed(_ bytes: [UInt8]) {
        out.append(contentsOf: bytes)
        if out.count - dictionaryStart > dictionarySize {
            dictionaryStart = out.count - dictionarySize
        }
    }

    private func put(_ byte: UInt8) {
        out.append(byte)
        if out.count - dictionaryStart > dictionarySize {
            dictionaryStart += 1
        }
    }

    private func byte(atDistance distance: Int) throws -> UInt8 {
        guard distance > 0, distance <= out.count - dictionaryStart, distance <= dictionarySize else {
            throw XZStreamDecoder.Failure(detail: "LZMA 匹配距离 \(distance) 超出字典窗口")
        }
        return out[out.startIndex + (out.count - distance)]
    }

    func decodeChunk(
        bytes: [UInt8],
        start: Int,
        end: Int,
        uncompressedSize: Int,
        reset: Int,
        propertyByte: UInt8?,
        maxOutput: Int
    ) throws {
        switch reset {
        case 0:
            break
        case 1:
            resetState()
        case 2, 3:
            guard let propertyByte else {
                throw XZStreamDecoder.Failure(detail: "LZMA2 重置块缺少属性字节")
            }
            try updateProperties(propertyByte)
            resetState()
            if reset == 3 {
                resetDictionary()
            }
        default:
            throw XZStreamDecoder.Failure(detail: "LZMA2 重置模式无效：\(reset)")
        }
        let target = out.count + uncompressedSize
        guard target <= maxOutput else {
            throw XZStreamDecoder.Failure(
                detail: "LZMA2 块解压后 \(target) 字节超过声明/内存上限 \(maxOutput) 字节"
            )
        }
        var rangeDecoder = try XZRangeDecoder(bytes: bytes, start: start, end: end)
        let posMask = (1 << pb) - 1

        while out.count < target {
            let posState = out.count & posMask
            if try rangeDecoder.decodeBit(&probabilities, (state << 4) + posState) == 0 {
                let previousByte = out.count > dictionaryStart ? Int(out[out.startIndex + out.count - 1]) : 0
                let literalState = ((out.count & ((1 << lp) - 1)) << lc) + (previousByte >> (8 - lc))
                var symbol = 1
                if state >= 7 {
                    var matchByte = Int(try byte(atDistance: rep0 + 1))
                    while symbol < 0x100 {
                        let matchBit = (matchByte >> 7) & 1
                        matchByte = (matchByte << 1) & 0xFF
                        let bit = try rangeDecoder.decodeBit(
                            &literalProbabilities[literalState],
                            ((1 + matchBit) << 8) + symbol
                        )
                        symbol = (symbol << 1) | bit
                        if matchBit != bit {
                            break
                        }
                    }
                }
                while symbol < 0x100 {
                    symbol = (symbol << 1)
                        | (try rangeDecoder.decodeBit(&literalProbabilities[literalState], symbol))
                }
                put(UInt8(symbol - 0x100))
                if state < 4 {
                    state = 0
                } else if state < 10 {
                    state -= 3
                } else {
                    state -= 6
                }
                continue
            }

            var length: Int
            if try rangeDecoder.decodeBit(&probabilities, 192 + state) != 0 {
                guard out.count > dictionaryStart else {
                    throw XZStreamDecoder.Failure(detail: "LZMA 重复匹配时字典为空")
                }
                if try rangeDecoder.decodeBit(&probabilities, 204 + state) == 0 {
                    if try rangeDecoder.decodeBit(
                        &probabilities, 240 + (state << 4) + posState
                    ) == 0 {
                        state = state < 7 ? 9 : 11
                        put(try byte(atDistance: rep0 + 1))
                        continue
                    }
                } else {
                    let distance: Int
                    if try rangeDecoder.decodeBit(&probabilities, 216 + state) == 0 {
                        distance = rep1
                    } else {
                        if try rangeDecoder.decodeBit(&probabilities, 228 + state) == 0 {
                            distance = rep2
                        } else {
                            distance = rep3
                            rep3 = rep2
                        }
                        rep2 = rep1
                    }
                    rep1 = rep0
                    rep0 = distance
                }
                length = try repLengthDecoder.decode(&rangeDecoder, posState: posState)
                state = state < 7 ? 8 : 11
            } else {
                rep3 = rep2
                rep2 = rep1
                rep1 = rep0
                length = try lengthDecoder.decode(&rangeDecoder, posState: posState)
                state = state < 7 ? 7 : 10
                let lengthState = min(length, 3)
                let posSlot = try decodeBitTree(&rangeDecoder, &posSlotDecoders[lengthState], bits: 6)
                if posSlot < 4 {
                    rep0 = posSlot
                } else {
                    let directBitCount = (posSlot >> 1) - 1
                    var distance = (2 | (posSlot & 1)) << directBitCount
                    if posSlot < 14 {
                        // posDecoders 的下标从 base - posSlot - 1 起算，
                        // decodeReverseBitTree 的 model 从 1 开始（posSlot=4 时
                        // startIndex 为 -1，首个访问下标正好是 0）。
                        distance += try decodeReverseBitTree(
                            &rangeDecoder,
                            &posDecoders,
                            startIndex: distance - posSlot - 1,
                            bits: directBitCount
                        )
                    } else {
                        distance += (try rangeDecoder.decodeDirectBits(directBitCount - 4)) << 4
                        distance += try decodeReverseBitTree(
                            &rangeDecoder,
                            &alignProbabilities,
                            startIndex: 0,
                            bits: 4
                        )
                    }
                    rep0 = distance
                }
                if rep0 == 0xFFFF_FFFF {
                    throw XZStreamDecoder.Failure(detail: "LZMA 结束标记不在预期位置")
                }
                guard out.count > dictionaryStart else {
                    throw XZStreamDecoder.Failure(detail: "LZMA 匹配时字典为空")
                }
                let distance = rep0 + 1
                guard distance <= out.count - dictionaryStart, distance <= dictionarySize else {
                    throw XZStreamDecoder.Failure(detail: "LZMA 匹配距离 \(distance) 超出字典窗口")
                }
            }

            length += 2
            guard out.count + length <= target else {
                throw XZStreamDecoder.Failure(detail: "LZMA 匹配长度超过 LZMA2 块声明大小")
            }
            for _ in 0..<length {
                put(try byte(atDistance: rep0 + 1))
            }
        }
    }
}
