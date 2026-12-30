//
//  XcodeArchive.swift
//  PocketCommit
//
//  从 MiniXcode main（commit 95b1ad6）搬入的 aea/xip 提取核心，按 PocketCommit 适配。
//  来源：https://github.com/Liu-bits/MiniXcode （AGPL-3.0，与本项目许可一致）
//  只搬提取核心；MiniXcode 的 UI、工程文件与 dev 分支未验收改动不在本文件内。
//
//  用户自备的官方 Xcode 安装包真解析：
//    .aea  AEA1 头 -> profile -> auth data (binary plist / 证书链 DER)
//          -> root header -> cluster/segment 表 -> 段解压 -> Apple Archive (AA01)
//    .xip  xar 头 -> zlib XML TOC -> heap -> Content (pbzx 分块) -> cpio (odc/newc)
//
//  设计原则：
//  - inspect() 只读头与目录，不解压 GB 级 payload，可先给用户看清包里有什么。
//  - scanEntries() / extract() 才逐段/逐块解压，且只保留 iPhoneOS.sdk 路径
//    （SDKPathFilter），其余文件只计数、不落盘。
//  - 签名链校验（AEA ECDSA / xar RSA）本文件尚未实现：证书链会被解析并
//    展示，但 info.warnings 与提取计划会明说「未校验」，绝不假装已验签。
//    接入 Security/CryptoKit 后应在 extract 前补上这一步。
//  - 依赖 Foundation + 系统 Compression 框架（LZFSE / zlib / LZ4 及非 XZ
//    的 LZMA 解压）与内置 XZStreamDecoder（pbzx/AEA 的 XZ 流），iOS 16+。
//
//  协议来源与许可核对（2026-12，只参考协议事实与流程思路，独立实现）：
//  - libNeoAppleArchive（https://github.com/0xilis/libNeoAppleArchive，
//    MIT License，Copyright (c) 2024 Snoolie K）：核对 AA01 条目头
//    （magic、u16 头长、3 字节键+类型、字段后 blob 顺序）、AEA profile 0
//    布局（签名+key seed、main salt、root header MAC/数据、cluster 段头表
//    与 HMAC 区、segment 头 8 字节+校验和）和 profile 编号。
//  - kinnay/AEA（https://github.com/kinnay/AEA，MIT License，
//    Copyright (c) 2024 Yannik Marchand）：核对 AEA 容器/分段/簇布局、
//    checksum/compression 算法编号和「压缩后不小于原始大小则原样存放」。
//  - mrowlinson/applearchive-cleanroom（0BSD License，
//    Copyright (c) 2026 Michael Rowlinson）：核对 pbzx 分块与 XZ 流格式事实。
//  - zhangyoufu/unpbzx（https://github.com/zhangyoufu/unpbzx，MIT License，
//    Copyright (c) 2018 Youfu Zhang）：核对 pbzx 块头、原样存放判定与
//    pbzx 块内为 XZ 流的协议事实。
//  - MobAI-App/iosbox（https://github.com/MobAI-App/iosbox，MIT License，
//    Copyright (c) 2026 MobAI-App）：核对 .xip 的 xar -> Content -> pbzx ->
//    cpio 流程，以及边解码边上报进度的做法。
//  - The .xz File Format 1.2.1（https://tukaani.org/xz/xz-file-format.txt，
//    public domain）：核对 XZ Stream Header/Footer、Block、Index、Check 布局。
//  - SWCompression（https://github.com/tsolomko/SWCompression，MIT License，
//    Copyright (c) 2026 Timofey Solomko）：核对 XZ/LZMA2/LZMA 解码器结构与
//    概率布局，详见 XZStreamDecoder.swift 文件头与 MIT 声明。
//  - XZ Utils / LZMA SDK（XZ Utils 为 0BSD/public domain 系，LZMA SDK 为
//    public domain）：核对 LZMA 范围编码与概率模型算法事实。
//  未使用 GPL、非商用、source-available 或协议不明项目的代码。
//
//  进度与取消：扫描阶段逐条上报已扫描条目数、已处理字节/总字节、当前路径；
//  写出阶段按文件块上报，界面按节流刷新；取消/失败只清理临时目录，
//  不破坏原来已就绪的 SDK。
//

import Foundation
import Compression

// MARK: - 错误

public enum XcodeArchiveError: Error, Equatable, LocalizedError, Sendable {
    case fileTooSmall(byteCount: UInt64)
    case unrecognizedMagic(String)
    case truncated(context: String, needed: UInt64, available: UInt64)
    case malformed(context: String, detail: String)
    case unsupportedProfile(Int)
    case encryptedArchiveRequiresKey(profile: Int)
    case unsupportedCompression(String)
    case decompressionFailed(context: String)
    case checksumMismatch(context: String)
    case missingContentEntry
    case unsafePath(String)
    case cancelled
    case ioFailure(String)

    public var errorDescription: String? {
        switch self {
        case .fileTooSmall(let count):
            return "文件太小（\(count) 字节），不像 Xcode 安装包"
        case .unrecognizedMagic(let magic):
            return "无法识别的文件头：\(magic)，只支持 Xcode .aea / .xip"
        case .truncated(let context, let needed, let available):
            return "\(context) 被截断：需要 \(needed) 字节，只剩 \(available) 字节"
        case .malformed(let context, let detail):
            return "\(context) 格式异常：\(detail)"
        case .unsupportedProfile(let profile):
            return "不支持的 AEA profile：\(profile)"
        case .encryptedArchiveRequiresKey(let profile):
            return "AEA profile \(profile) 是加密包，需要密钥；官方 Xcode .aea 应为 profile 0（签名未加密）"
        case .unsupportedCompression(let name):
            return "不支持的压缩方式：\(name)"
        case .decompressionFailed(let context):
            return "解压失败：\(context)"
        case .checksumMismatch(let context):
            return "校验和不匹配，文件可能已损坏：\(context)"
        case .missingContentEntry:
            return "xar 目录里没有 Content 条目，不像 Xcode .xip"
        case .unsafePath(let path):
            return "归档内路径不安全，已拒绝：\(path)"
        case .cancelled:
            return "已取消"
        case .ioFailure(let detail):
            return "文件读写失败：\(detail)"
        }
    }
}

// MARK: - 压缩方式

/// AEA segment / pbzx block 共用的算法字符（compression_tool 约定）：
/// 'e' LZFSE、'x' LZMA(XZ)、'z' zlib、'4' LZ4、'-' 不压缩。
public enum ArchiveCompression: String, Codable, Equatable, Sendable {
    case none
    case lzfse
    case lzma
    case zlib
    case lz4
    case lzbitmap
    case unknown

    public init(algorithmByte: UInt8) {
        switch algorithmByte {
        case UInt8(ascii: "e"): self = .lzfse
        case UInt8(ascii: "x"): self = .lzma
        case UInt8(ascii: "z"): self = .zlib
        case UInt8(ascii: "4"): self = .lz4
        case UInt8(ascii: "b"): self = .lzbitmap
        case UInt8(ascii: "-"), 0: self = .none
        default: self = .unknown
        }
    }

    public var displayName: String {
        switch self {
        case .none: return "不压缩"
        case .lzfse: return "LZFSE"
        case .lzma: return "LZMA (XZ)"
        case .zlib: return "zlib"
        case .lz4: return "LZ4"
        case .lzbitmap: return "LZBITMAP"
        case .unknown: return "未知"
        }
    }

    /// Compression 框架是否能解。LZBITMAP 无公开解码接口，明说不支持。
    public var isDecodableByCompressionFramework: Bool {
        switch self {
        case .none, .lzfse, .lzma, .zlib, .lz4: return true
        case .lzbitmap, .unknown: return false
        }
    }
}

// MARK: - SHA-256（纯 Swift，Foundation 无公开 SHA 接口时自备）

/// 增量 SHA-256，用于 AEA segment 校验和与 xar TOC 校验。
/// 只做完整性校验，不替代签名验证。
public struct ArchiveSHA256: Sendable {
    private var state: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]
    private var buffer: [UInt8] = []
    private var totalLength: UInt64 = 0

    private static let roundConstants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    public init() {}

    public mutating func update(_ data: Data) {
        guard !data.isEmpty else { return }
        totalLength &+= UInt64(data.count)
        // 线性时间：只在 buffer 里保留不足 64 字节的尾巴，完整块直接原地处理。
        // 旧实现把整段追加进 buffer 再逐块 removeFirst(64)，对 1 MiB 段会
        // 搬移约 8 GiB 内存（O(n²)），这是 AEA 扫描长时间停在 0% 的根因。
        let bytes = [UInt8](data)
        var index = 0
        if !buffer.isEmpty {
            let take = min(64 - buffer.count, bytes.count)
            buffer.append(contentsOf: bytes[0..<take])
            index += take
            if buffer.count == 64 {
                processBlock(buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        while index + 64 <= bytes.count {
            processBlock(bytes, start: index)
            index += 64
        }
        if index < bytes.count {
            buffer.append(contentsOf: bytes[index..<bytes.count])
        }
    }

    public mutating func finalize() -> Data {
        let bitLength = totalLength &* 8
        buffer.append(0x80)
        while buffer.count % 64 != 56 {
            buffer.append(0)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            buffer.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
        }
        while buffer.count >= 64 {
            processBlock(Array(buffer.prefix(64)))
            buffer.removeFirst(64)
        }
        var digest = Data()
        for word in state {
            digest.append(UInt8(truncatingIfNeeded: word >> 24))
            digest.append(UInt8(truncatingIfNeeded: word >> 16))
            digest.append(UInt8(truncatingIfNeeded: word >> 8))
            digest.append(UInt8(truncatingIfNeeded: word))
        }
        return digest
    }

    public static func hash(_ data: Data) -> Data {
        var hasher = ArchiveSHA256()
        hasher.update(data)
        return hasher.finalize()
    }

    public static func hexDigest(of data: Data) -> String {
        hash(data).map { String(format: "%02x", $0) }.joined()
    }

    private mutating func processBlock(_ block: [UInt8], start: Int = 0) {
        var w = [UInt32](repeating: 0, count: 64)
        for index in 0..<16 {
            let offset = start + index * 4
            w[index] = (UInt32(block[offset]) << 24)
                | (UInt32(block[offset + 1]) << 16)
                | (UInt32(block[offset + 2]) << 8)
                | UInt32(block[offset + 3])
        }
        for index in 16..<64 {
            let s0 = rotateRight(w[index - 15], 7) ^ rotateRight(w[index - 15], 18) ^ (w[index - 15] >> 3)
            let s1 = rotateRight(w[index - 2], 17) ^ rotateRight(w[index - 2], 19) ^ (w[index - 2] >> 10)
            w[index] = w[index - 16] &+ s0 &+ w[index - 7] &+ s1
        }
        var a = state[0], b = state[1], c = state[2], d = state[3]
        var e = state[4], f = state[5], g = state[6], h = state[7]
        for index in 0..<64 {
            let sum1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
            let choose = (e & f) ^ (~e & g)
            let temp1 = h &+ sum1 &+ choose &+ ArchiveSHA256.roundConstants[index] &+ w[index]
            let sum0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
            let majority = (a & b) ^ (a & c) ^ (b & c)
            let temp2 = sum0 &+ majority
            h = g; g = f; f = e
            e = d &+ temp1
            d = c; c = b; b = a
            a = temp1 &+ temp2
        }
        state[0] &+= a; state[1] &+= b; state[2] &+= c; state[3] &+= d
        state[4] &+= e; state[5] &+= f; state[6] &+= g; state[7] &+= h
    }

    private func rotateRight(_ value: UInt32, _ amount: UInt32) -> UInt32 {
        (value >> amount) | (value << (32 - amount))
    }
}

extension Data {
    var archiveHexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 随机读文件

/// 按偏移读文件的薄封装。安装包有 2 GB 级，绝不整文件载入内存；
/// 所有解析都走这里的小块随机读。
final class ArchiveFileReader {
    let url: URL
    let fileSize: UInt64
    private let handle: FileHandle

    init(url: URL) throws {
        self.url = url
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            fileSize = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw XcodeArchiveError.ioFailure(error.localizedDescription)
        }
    }

    deinit {
        try? handle.close()
    }

    func read(offset: UInt64, length: Int, context: String) throws -> Data {
        guard length >= 0 else {
            throw XcodeArchiveError.malformed(context: context, detail: "负长度 \(length)")
        }
        guard offset <= fileSize, UInt64(length) <= fileSize - offset else {
            throw XcodeArchiveError.truncated(
                context: context,
                needed: offset &+ UInt64(length),
                available: fileSize
            )
        }
        if length == 0 { return Data() }
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.read(upToCount: length) ?? Data()
            guard data.count == length else {
                throw XcodeArchiveError.truncated(
                    context: context, needed: UInt64(length), available: UInt64(data.count)
                )
            }
            return data
        } catch let error as XcodeArchiveError {
            throw error
        } catch {
            throw XcodeArchiveError.ioFailure(error.localizedDescription)
        }
    }

    func readUInt8(offset: UInt64, context: String) throws -> UInt8 {
        try read(offset: offset, length: 1, context: context)[0]
    }

    func readUInt16LE(offset: UInt64, context: String) throws -> UInt16 {
        let data = try read(offset: offset, length: 2, context: context)
        return UInt16(data[0]) | (UInt16(data[1]) << 8)
    }

    func readUInt16BE(offset: UInt64, context: String) throws -> UInt16 {
        let data = try read(offset: offset, length: 2, context: context)
        return (UInt16(data[0]) << 8) | UInt16(data[1])
    }

    func readUInt32LE(offset: UInt64, context: String) throws -> UInt32 {
        let data = try read(offset: offset, length: 4, context: context)
        return UInt32(data[0]) | (UInt32(data[1]) << 8)
            | (UInt32(data[2]) << 16) | (UInt32(data[3]) << 24)
    }

    func readUInt32BE(offset: UInt64, context: String) throws -> UInt32 {
        let data = try read(offset: offset, length: 4, context: context)
        return (UInt32(data[0]) << 24) | (UInt32(data[1]) << 16)
            | (UInt32(data[2]) << 8) | UInt32(data[3])
    }

    func readUInt64BE(offset: UInt64, context: String) throws -> UInt64 {
        let data = try read(offset: offset, length: 8, context: context)
        var value: UInt64 = 0
        for byte in data { value = (value << 8) | UInt64(byte) }
        return value
    }

    func readUInt64LE(offset: UInt64, context: String) throws -> UInt64 {
        let data = try read(offset: offset, length: 8, context: context)
        var value: UInt64 = 0
        for (index, byte) in data.enumerated() {
            value |= UInt64(byte) << UInt64(index * 8)
        }
        return value
    }

    func readASCII(offset: UInt64, length: Int, context: String) throws -> String {
        let data = try read(offset: offset, length: length, context: context)
        return String(bytes: [UInt8](data), encoding: .ascii) ?? ""
    }
}

// MARK: - Compression 框架流式解压

/// 用系统 Compression 框架逐块解压，输出通过 sink 分块交付，
/// 不把整段解压结果攒在内存里（AEA segment 1 MiB、pbzx chunk 16 MiB，
/// 输出块固定 256 KiB）。
public enum ArchiveStreamDecoder {
    public static let outputBlockSize = 256 * 1024

    /// 解压一段完整数据（一个 AEA segment 或一个 pbzx chunk）。
    /// - expectedSize: 已知解压后大小时传入，解完严格核对，不符报错。
    public static func decode(
        _ data: Data,
        compression: ArchiveCompression,
        expectedSize: UInt64?,
        context: String,
        sink: (Data) throws -> Void
    ) throws {
        switch compression {
        case .none:
            if let expectedSize, UInt64(data.count) != expectedSize {
                throw XcodeArchiveError.decompressionFailed(
                    context: "\(context)：未压缩数据 \(data.count) 字节与声明 \(expectedSize) 不符"
                )
            }
            try sink(data)
            return
        case .lzbitmap, .unknown:
            throw XcodeArchiveError.unsupportedCompression(compression.displayName)
        case .lzfse, .lzma, .zlib, .lz4:
            break
        }

        // 真实 .xip 的 pbzx 'x' 块和部分 AEA 'x' segment 是完整 XZ 容器，
        // 系统 COMPRESSION_LZMA 不保证接受 XZ 头/CRC/索引，改用内置 XZ 解码器。
        // 非 XZ magic 的 LZMA 数据仍回退系统 COMPRESSION_LZMA。
        if compression == .lzma, XZStreamDecoder.hasXZMagic(data) {
            let decoded = try XZStreamDecoder.decode(
                data, expectedSize: expectedSize, context: context
            )
            try sink(decoded)
            return
        }

        var input = data
        if compression == .zlib, input.count >= 2, input[input.startIndex] == 0x78 {
            // xar TOC / pbz 'z' 是带 2 字节头的 zlib 流；
            // Compression 的 COMPRESSION_ZLIB 解的是 raw DEFLATE，去头后解，
            // 尾部 Adler-32 会在 DEFLATE 流结束时被自然忽略。
            input = Data(input.dropFirst(2))
        }
        guard !input.isEmpty else {
            if expectedSize == 0 { return }
            throw XcodeArchiveError.decompressionFailed(context: "\(context)：压缩数据为空")
        }

        let algorithm: compression_algorithm
        switch compression {
        case .lzfse: algorithm = COMPRESSION_LZFSE
        case .lzma: algorithm = COMPRESSION_LZMA
        case .zlib: algorithm = COMPRESSION_ZLIB
        case .lz4: algorithm = COMPRESSION_LZ4
        case .none, .lzbitmap, .unknown: algorithm = COMPRESSION_LZFSE // 不可达，上面已处理
        }

        let streamPointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPointer.deallocate() }
        let initStatus = compression_stream_init(streamPointer, COMPRESSION_STREAM_DECODE, algorithm)
        guard initStatus == COMPRESSION_STATUS_OK else {
            throw XcodeArchiveError.decompressionFailed(context: "\(context)：解压流初始化失败")
        }
        defer { _ = compression_stream_destroy(streamPointer) }

        var producedTotal: UInt64 = 0
        var outputBuffer = [UInt8](repeating: 0, count: outputBlockSize)

        try input.withUnsafeBytes { rawBuffer in
            guard let sourceBase = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                throw XcodeArchiveError.decompressionFailed(context: "\(context)：输入为空")
            }
            streamPointer.pointee.src_ptr = sourceBase
            streamPointer.pointee.src_size = input.count

            var finished = false
            while !finished {
                let produced: Int = try outputBuffer.withUnsafeMutableBufferPointer { destination in
                    guard let destinationBase = destination.baseAddress else {
                        throw XcodeArchiveError.decompressionFailed(context: "\(context)：输出缓冲为空")
                    }
                    streamPointer.pointee.dst_ptr = destinationBase
                    streamPointer.pointee.dst_size = destination.count
                    let srcSizeBefore = streamPointer.pointee.src_size
                    let flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                    let status = compression_stream_process(streamPointer, flags)
                    let written = destination.count - streamPointer.pointee.dst_size
                    switch status {
                    case COMPRESSION_STATUS_OK:
                        // 既没产出也没消费输入 = 流卡死，继续循环只会死转。
                        if written == 0,
                           streamPointer.pointee.src_size == srcSizeBefore {
                            throw XcodeArchiveError.decompressionFailed(
                                context: "\(context)：压缩流无进展"
                            )
                        }
                        // 输入已耗尽但流未结束且输出没写满 = 数据被截断。
                        if streamPointer.pointee.src_size == 0, written < destination.count {
                            throw XcodeArchiveError.decompressionFailed(
                                context: "\(context)：压缩流提前结束"
                            )
                        }
                    case COMPRESSION_STATUS_END:
                        finished = true
                    default:
                        throw XcodeArchiveError.decompressionFailed(
                            context: "\(context)：Compression 返回错误状态"
                        )
                    }
                    return written
                }
                if produced > 0 {
                    producedTotal &+= UInt64(produced)
                    if let expectedSize, producedTotal > expectedSize {
                        throw XcodeArchiveError.decompressionFailed(
                            context: "\(context)：解压结果超过声明大小 \(expectedSize)"
                        )
                    }
                    try sink(Data(outputBuffer.prefix(produced)))
                }
            }
        }

        if let expectedSize, producedTotal != expectedSize {
            throw XcodeArchiveError.decompressionFailed(
                context: "\(context)：解压得到 \(producedTotal) 字节，声明为 \(expectedSize)"
            )
        }
    }

    /// 便捷版：解压到 Data。只适合小块（TOC、单个 segment），
    /// 大 payload 必须用 sink 版流式写盘。
    public static func decodeToData(
        _ data: Data,
        compression: ArchiveCompression,
        expectedSize: UInt64?,
        context: String
    ) throws -> Data {
        var result = Data()
        if let expectedSize, expectedSize <= 64 * 1024 * 1024 {
            result.reserveCapacity(Int(expectedSize))
        }
        try decode(data, compression: compression, expectedSize: expectedSize, context: context) { chunk in
            result.append(chunk)
        }
        return result
    }

    /// 数据是否以 LZFSE 块 magic 开头（bvx1/bvx2/bvxn/bvx$）。
    /// AEA 中压不动的 segment 会原样存放，靠这个判断走直通还是解压。
    public static func looksLikeLZFSE(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let prefix = [UInt8](data.prefix(4))
        return prefix[0] == UInt8(ascii: "b") && prefix[1] == UInt8(ascii: "v")
            && prefix[2] == UInt8(ascii: "x")
    }

    /// 数据是否以 XZ magic 开头（FD 37 7A 58 5A 00）。
    public static func looksLikeXZ(_ data: Data) -> Bool {
        XZStreamDecoder.hasXZMagic(data)
    }
}

// MARK: - AEA 模型

/// AEA profile（aea(1) 定义的六种）。官方 Xcode .aea 是 profile 0。
public enum AEAProfile: Int, Codable, Equatable, Sendable, CaseIterable {
    case signedOnly = 0
    case symmetricKey = 1
    case symmetricKeySigned = 2
    case asymmetricKey = 3
    case asymmetricKeySigned = 4
    case password = 5

    public var identifier: String {
        switch self {
        case .signedOnly: return "hkdf_sha256_hmac__none__ecdsa_p256"
        case .symmetricKey: return "hkdf_sha256_aesctr_hmac__symmetric__none"
        case .symmetricKeySigned: return "hkdf_sha256_aesctr_hmac__symmetric__ecdsa_p256"
        case .asymmetricKey: return "hkdf_sha256_aesctr_hmac__asymmetric__none"
        case .asymmetricKeySigned: return "hkdf_sha256_aesctr_hmac__asymmetric__ecdsa_p256"
        case .password: return "hkdf_sha256_aesctr_hmac__scrypt__none"
        }
    }

    /// profile 0 不加密、只有签名；其余 profile 都需要密钥才能读 payload。
    public var isEncrypted: Bool { self != .signedOnly }
    public var isSigned: Bool {
        switch self {
        case .signedOnly, .symmetricKeySigned, .asymmetricKeySigned: return true
        case .symmetricKey, .asymmetricKey, .password: return false
        }
    }
}

/// auth data（binary plist）里的一条记录。
public struct AEAAuthEntry: Equatable, Sendable {
    public var key: String
    public var byteCount: Int
    /// 值类型描述，例如 "Data" / "String" / "Array"。
    public var valueKind: String

    public var isCertificateChain: Bool {
        key == "com.apple.ias.signature.certificate-chain"
    }
}

/// 从证书链 DER 中切出的一张证书的摘要。
/// printableStrings 是启发式提取的可打印字符串（通常含颁发者/主体名），
/// 只用于展示；证书链是否真的链到 Apple Root CA 尚未校验。
public struct AEACertificateSummary: Equatable, Sendable {
    public var index: Int
    public var derByteCount: Int
    public var sha256Hex: String
    public var printableStrings: [String]
}

/// AEA root header（仅 profile 0 为明文可直接读）。
public struct AEARootHeader: Equatable, Sendable {
    /// 解压后 payload 总大小（Apple Archive 字节数）。
    public var rawSize: UInt64
    /// 容器总大小，应等于文件大小。
    public var containerSize: UInt64
    /// 每个 segment 解压后大小，官方默认 1 MiB。
    public var segmentSize: UInt32
    /// 每个 cluster 的 segment 数，官方默认 256。
    public var segmentsPerCluster: UInt32
    public var compression: ArchiveCompression
    /// 校验和模式原始字节：0 无、1 murmur64、2 SHA-256。
    public var checksumModeRaw: UInt8

    public var checksumModeName: String {
        switch checksumModeRaw {
        case 0: return "无"
        case 1: return "murmur64"
        case 2: return "SHA-256"
        default: return "未知(\(checksumModeRaw))"
        }
    }

    public var segmentCount: UInt64 {
        guard segmentSize > 0 else { return 0 }
        return (rawSize + UInt64(segmentSize) - 1) / UInt64(segmentSize)
    }

    public var clusterCount: UInt64 {
        guard segmentsPerCluster > 0 else { return 0 }
        return (segmentCount + UInt64(segmentsPerCluster) - 1) / UInt64(segmentsPerCluster)
    }
}

/// 一个 AEA segment 在文件中的位置与声明大小。
public struct AEASegment: Equatable, Sendable {
    public var index: Int
    public var clusterIndex: Int
    /// segment 数据在 .aea 文件中的绝对偏移。
    public var fileOffset: UInt64
    public var compressedSize: UInt32
    public var originalSize: UInt32
    /// segment 头里存的解压后数据校验和（SHA-256 模式时为 32 字节）。
    public var checksum: Data
}

public struct AEACluster: Equatable, Sendable {
    public var index: Int
    /// 本 cluster 的 segment 头表在文件中的偏移。
    public var headerOffset: UInt64
    /// 本 cluster 的 segment 数据起始偏移（头表 + HMAC 区之后）。
    public var payloadOffset: UInt64
    public var segmentRange: Range<Int>
}

public struct AEAInfo: Equatable, Sendable {
    public var profileRaw: UInt32
    public var profile: AEAProfile?
    public var scryptStrength: UInt8
    public var authDataSize: UInt32
    public var authEntries: [AEAAuthEntry]
    public var certificates: [AEACertificateSummary]
    /// profile 0 且 root header 通过合理性校验时才有值。
    public var rootHeader: AEARootHeader?
    public var clusters: [AEACluster]
    public var segments: [AEASegment]
    /// 最后一个 cluster 之后到文件尾的填充字节数。
    public var trailingPaddingByteCount: UInt64

    public var isEncrypted: Bool { profile?.isEncrypted ?? true }
    public var totalCompressedSegmentBytes: UInt64 {
        segments.reduce(0) { $0 + UInt64($1.compressedSize) }
    }
}

// MARK: - xar / pbzx 模型

public enum XarChecksumAlgorithm: UInt32, Codable, Equatable, Sendable {
    case none = 0
    case sha1 = 1
    case md5 = 2
    case sha256 = 3
    case sha512 = 4

    public var displayName: String {
        switch self {
        case .none: return "无"
        case .sha1: return "SHA-1"
        case .md5: return "MD5"
        case .sha256: return "SHA-256"
        case .sha512: return "SHA-512"
        }
    }
}

/// xar TOC 里的一个条目。offset/length 是 heap 内偏移，absoluteOffset 已换算。
public struct XarEntry: Equatable, Sendable {
    public var id: String?
    public var path: String
    public var type: String
    public var heapOffset: UInt64
    public var absoluteOffset: UInt64
    /// heap 中存放的字节数。
    public var storedLength: UInt64
    /// 解码后大小。
    public var decodedSize: UInt64
    /// encoding style，例如 "application/octet-stream" / "application/x-bzip2"。
    public var encodingStyle: String?
    public var extractedChecksumHex: String?
    public var archivedChecksumHex: String?

    public var name: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}

public struct XarInfo: Equatable, Sendable {
    public var headerSize: UInt16
    public var version: UInt16
    public var tocCompressedLength: UInt64
    public var tocUncompressedLength: UInt64
    public var checksumAlgorithmRaw: UInt32
    public var heapOffset: UInt64
    public var entries: [XarEntry]
    /// TOC 中声明的 checksum 位置（heap 内）与 style。
    public var tocChecksumStyle: String?
    public var tocChecksumHeapOffset: UInt64?
    public var tocChecksumSize: UInt64?
    /// 是否真的校验过 TOC checksum（目前只校验 SHA-256）。
    public var tocChecksumVerified: Bool
    /// 签名条目是否存在（存在不等于已验签）。
    public var hasSignature: Bool
    public var signatureStyle: String?
    public var signatureCreationTime: String?

    public var checksumAlgorithm: XarChecksumAlgorithm? {
        XarChecksumAlgorithm(rawValue: checksumAlgorithmRaw)
    }

    public var contentEntry: XarEntry? {
        entries.first { $0.name == "Content" && $0.type == "file" }
    }

    public var metadataEntry: XarEntry? {
        entries.first { $0.name == "Metadata" && $0.type == "file" }
    }
}

/// pbzx 的一个分块。compressedSize == originalSize 时为原样存放。
public struct PBZXChunk: Equatable, Sendable {
    public var index: Int
    /// chunk 数据在文件中的绝对偏移（16 字节块头之后）。
    public var fileOffset: UInt64
    public var originalSize: UInt64
    public var compressedSize: UInt64

    public var isStored: Bool { compressedSize == originalSize }
}

public struct PBZXInfo: Equatable, Sendable {
    /// pbz 后的算法字符：'x' LZMA、'z' zlib、'4' LZ4、'e' LZFSE。
    public var compression: ArchiveCompression
    public var blockSize: UInt64
    public var chunks: [PBZXChunk]
    /// pbzx 流在文件中的起始偏移与总长（Content 条目范围）。
    public var streamOffset: UInt64
    public var streamLength: UInt64

    public var totalOriginalSize: UInt64 {
        chunks.reduce(0) { $0 + $1.originalSize }
    }
    public var totalCompressedSize: UInt64 {
        chunks.reduce(0) { $0 + $1.compressedSize }
    }
    public var storedChunkCount: Int {
        chunks.filter(\.isStored).count
    }
}

// MARK: - 归档总览

public struct XcodeArchiveInfo: Equatable, Sendable {
    public var fileName: String
    public var fileSize: UInt64
    public var format: ArchiveSourceFormat
    public var aea: AEAInfo?
    public var xar: XarInfo?
    public var pbzx: PBZXInfo?
    /// 内层 payload 描述，例如 "Apple Archive (AA01)" / "cpio (odc)"。
    /// inspect 阶段尚未解压内层时，cpio 变体只能在 scanEntries 时确认，
    /// 这里写的是按格式推断并标注。
    public var innerPayloadDescription: String
    /// 必须展示给用户的诚实警告：未验签、加密需密钥、未知压缩等。
    public var warnings: [String]

    public var summary: String {
        switch format {
        case .aea:
            guard let aea else { return "\(fileName)：AEA（解析不完整）" }
            let profileText = aea.profile.map { "profile \($0.rawValue)" } ?? "未知 profile"
            if let root = aea.rootHeader {
                return "\(fileName)：AEA 安装包，\(root.compression.displayName)，"
                    + "\(aea.segments.count) 个分段，解压后 \(root.rawSize) 字节"
            }
            return "\(fileName)：AEA 安装包（\(profileText)）"
        case .xip:
            let entryCount = xar?.entries.count ?? 0
            let chunkCount = pbzx?.chunks.count ?? 0
            return "\(fileName)：xip (xar \(entryCount) 条目，pbzx \(chunkCount) 块)"
        case .unknown:
            return "\(fileName)：未知格式"
        }
    }
}

// MARK: - 内层条目与路径过滤

public enum ArchiveEntryKind: String, Codable, Equatable, Sendable {
    case file
    case directory
    case symlink
    case other
}

/// 内层归档（AA01 / cpio）中的一个条目。
/// dataOffset 是在「解压后 payload 流」中的偏移，不是文件偏移。
public struct ArchiveEntry: Equatable, Sendable {
    public var path: String
    public var kind: ArchiveEntryKind
    public var size: UInt64
    public var mode: UInt32
    public var linkTarget: String?
    public var dataOffset: UInt64
    /// 条目来自哪种内层格式："AA01" 或 "cpio"。
    public var innerFormat: String
}

/// 只提取 iPhoneOS.sdk 的路径过滤器。
/// 归档内路径形如：
///   Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/...
/// 命中后落盘为 <destination>/iPhoneOS.sdk/...，不把整个 Xcode.app 搬进来。
public struct SDKPathFilter: Codable, Equatable, Sendable {
    /// 必须作为完整路径组件出现的目录名。
    public var requiredComponent: String
    /// true 时落盘路径从 requiredComponent 开始；
    /// false 时保留完整归档内路径（仍做安全校验）。
    public var stripThroughComponent: Bool

    public init(requiredComponent: String = "iPhoneOS.sdk", stripThroughComponent: Bool = true) {
        self.requiredComponent = requiredComponent
        self.stripThroughComponent = stripThroughComponent
    }

    public static let iPhoneOSSDK = SDKPathFilter()

    /// 归一化归档内路径：去掉 "./" 前缀与结尾 "/"，统一分隔符。
    public static func normalized(_ path: String) -> String {
        var result = path.replacingOccurrences(of: "\\", with: "/")
        while result.hasPrefix("./") { result.removeFirst(2) }
        while result.hasPrefix("/") { result.removeFirst() }
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }

    public func matches(_ archivePath: String) -> Bool {
        destinationRelativePath(for: archivePath) != nil
    }

    /// 命中时返回落盘相对路径；不命中或路径不安全返回 nil。
    public func destinationRelativePath(for archivePath: String) -> String? {
        let normalized = SDKPathFilter.normalized(archivePath)
        guard !normalized.isEmpty else { return nil }
        let components = normalized.split(separator: "/").map(String.init)
        // 路径穿越一律拒绝，哪怕它包含 iPhoneOS.sdk。
        guard !components.contains("..") else { return nil }
        guard let index = components.firstIndex(of: requiredComponent) else { return nil }
        let kept = stripThroughComponent ? Array(components[index...]) : components
        let relative = kept.joined(separator: "/")
        guard ArchiveSlot.isSafeRelativePath(relative) else { return nil }
        return relative
    }
}

public struct ArchiveEntryScanResult: Equatable, Sendable {
    /// 命中过滤器的条目。
    public var matchedEntries: [ArchiveEntry]
    public var totalScannedCount: Int
    public var matchedByteCount: UInt64
    /// 被过滤掉（不提取）的条目数与字节数，让用户知道省了多少空间。
    public var skippedCount: Int
    public var skippedByteCount: UInt64
    /// 实际确认的内层格式，例如 "AA01" / "cpio-odc" / "cpio-newc"。
    public var innerFormat: String
}

/// 提取流程的阶段，界面直接显示当前阶段。
public enum ArchiveExtractionPhase: String, Codable, Equatable, Sendable {
    case scanning
    case extracting
    case verifying

    public var displayText: String {
        switch self {
        case .scanning: return "扫描内层条目"
        case .extracting: return "写出 SDK 文件"
        case .verifying: return "核对提取结果"
        }
    }
}

/// 一次扫描/提取的进度快照。扫描阶段的 processed/total 是解压后 payload
/// 的已扫描字节/总字节；写出阶段是已写出文件字节/命中 SDK 的文件总字节。
public struct ArchiveExtractionProgress: Equatable, Sendable {
    public var phase: ArchiveExtractionPhase
    public var currentPath: String
    public var scannedEntryCount: Int
    public var processedByteCount: UInt64
    public var totalByteCount: UInt64
    public var extractedFileCount: Int
    public var extractedByteCount: UInt64
    public var totalMatchedByteCount: UInt64
    public var fraction: Double

    public init(
        phase: ArchiveExtractionPhase,
        currentPath: String,
        scannedEntryCount: Int = 0,
        processedByteCount: UInt64 = 0,
        totalByteCount: UInt64 = 0,
        extractedFileCount: Int = 0,
        extractedByteCount: UInt64 = 0,
        totalMatchedByteCount: UInt64 = 0,
        fraction: Double = 0
    ) {
        self.phase = phase
        self.currentPath = currentPath
        self.scannedEntryCount = scannedEntryCount
        self.processedByteCount = processedByteCount
        self.totalByteCount = totalByteCount
        self.extractedFileCount = extractedFileCount
        self.extractedByteCount = extractedByteCount
        self.totalMatchedByteCount = totalMatchedByteCount
        self.fraction = min(max(fraction, 0), 1)
    }
}

public struct ArchiveExtractionReport: Equatable, Sendable {
    public var destinationPath: String
    public var extractedFileCount: Int
    public var extractedDirectoryCount: Int
    public var extractedSymlinkCount: Int
    public var extractedByteCount: UInt64
    public var skippedCount: Int
    public var skippedByteCount: UInt64
    /// 例如硬链接降级、指向 SDK 外的符号链接等必须告知用户的情况。
    public var warnings: [String]
    /// 提取后应填的槽位。frameworks / swiftStandardLibrary 在 SDK 内部，
    /// 可一并登记；signingTools 不在 SDK 内，仍为空，必须明说。
    public var slotsFilled: [ArchiveSlotKind]
    public var slotsStillEmpty: [ArchiveSlotKind]
}

// MARK: - 提取计划

public struct ArchiveExtractionStep: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case verifySignature
        case decodeSegments
        case decodeChunks
        case parseInnerArchive
        case filterPaths
        case writeFiles
        case verifySDK
    }

    public var kind: Kind
    public var title: String
    public var detail: String
    /// 这一步预计处理/产出的字节数；未知为 nil，不编造。
    public var estimatedByteCount: UInt64?

    public var id: String { kind.rawValue }
}

public struct ArchiveExtractionPlan: Equatable, Sendable {
    public var format: ArchiveSourceFormat
    public var filter: SDKPathFilter
    public var steps: [ArchiveExtractionStep]
    public var warnings: [String]
    /// 解压后 payload 总大小（AEA root header / pbzx 块表求和）。
    public var decompressedPayloadByteCount: UInt64?
    public var slotsToFill: [ArchiveSlotKind]
    public var slotsStillEmpty: [ArchiveSlotKind]
}

// MARK: - 解析入口

public enum XcodeArchive {

    /// 只读头与目录，判断格式并解析结构，不解压 payload。
    /// 格式以 magic 为准，不看扩展名。
    public static func inspect(url: URL) throws -> XcodeArchiveInfo {
        let reader = try ArchiveFileReader(url: url)
        guard reader.fileSize >= 12 else {
            throw XcodeArchiveError.fileTooSmall(byteCount: reader.fileSize)
        }
        let magic = try reader.read(offset: 0, length: 4, context: "文件头")
        let magicText = String(bytes: [UInt8](magic), encoding: .ascii) ?? magic.archiveHexString

        switch magicText {
        case "AEA1":
            return try inspectAEA(reader: reader, fileName: url.lastPathComponent)
        case "xar!":
            return try inspectXIP(reader: reader, fileName: url.lastPathComponent)
        default:
            throw XcodeArchiveError.unrecognizedMagic(magicText)
        }
    }

    // MARK: AEA 解析

    private static func inspectAEA(reader: ArchiveFileReader, fileName: String) throws -> XcodeArchiveInfo {
        // Prologue（小端）：magic(4) | profile 低 24 位 + scrypt strength(1) | authDataSize u32
        let profileWord = try reader.readUInt32LE(offset: 4, context: "AEA profile")
        let profileRaw = profileWord & 0x00FF_FFFF
        let scryptStrength = UInt8(truncatingIfNeeded: profileWord >> 24)
        let authDataSize = try reader.readUInt32LE(offset: 8, context: "AEA auth data 长度")
        let profile = AEAProfile(rawValue: Int(profileRaw))

        guard 12 + UInt64(authDataSize) <= reader.fileSize else {
            throw XcodeArchiveError.truncated(
                context: "AEA auth data",
                needed: 12 + UInt64(authDataSize),
                available: reader.fileSize
            )
        }

        var warnings: [String] = []
        var authEntries: [AEAAuthEntry] = []
        var certificates: [AEACertificateSummary] = []

        if authDataSize > 0 {
            // 官方 Xcode .aea 的 auth data 只有几 KB（证书链/键值条目）；
            // 异常超大值不整段读入内存，跳过摘要解析但保留后续 root header 解析。
            if authDataSize <= UInt32(64 * 1024 * 1024) {
                let authData = try reader.read(
                    offset: 12, length: Int(authDataSize), context: "AEA auth data"
                )
                let parsed = parseAuthData(authData)
                authEntries = parsed.entries
                certificates = parsed.certificates
            } else {
                warnings.append(
                    "AEA auth data 声明 \(authDataSize) 字节，超过 64 MiB 内存上限，已跳过其摘要解析"
                )
            }
        }

        var rootHeader: AEARootHeader?
        var clusters: [AEACluster] = []
        var segments: [AEASegment] = []
        var trailingPadding: UInt64 = 0

        if let profile, profile.isEncrypted {
            warnings.append(
                "AEA profile \(profile.rawValue)（\(profile.identifier)）为加密包，"
                    + "没有密钥无法读取 payload；官方 Xcode .aea 应为 profile 0"
            )
        } else if profile == .signedOnly {
            // profile 0 的 root header 是明文。偏移以 authDataSize 为基准
            // （已在公开的 profile 0 文件上验证的布局）：
            //   root header 字段始于 authDataSize + 0xEC
            //   首个 cluster 的 segment 头表始于 authDataSize + 0x13C
            //   每条 segment 头 40 字节：originalSize u32 LE、compressedSize u32 LE、校验和 32
            //   头表之后是 HMAC 区：32 + 32 * segmentsPerCluster
            //   随后是各 segment 数据顺序排列
            // 读到的字段必须通过合理性校验才采信，校验不过就明说并放弃
            // segment 表，绝不拿猜测的偏移去解压。
            let rootOffset = UInt64(authDataSize) + 0xEC
            if rootOffset + 26 <= reader.fileSize {
                let rawSize = try reader.readUInt64LE(offset: rootOffset, context: "AEA root header rawSize")
                let containerSize = try reader.readUInt64LE(offset: rootOffset + 8, context: "AEA root header containerSize")
                let segmentSize = try reader.readUInt32LE(offset: rootOffset + 16, context: "AEA root header segmentSize")
                let segmentsPerCluster = try reader.readUInt32LE(offset: rootOffset + 20, context: "AEA root header segmentsPerCluster")
                let compressionByte = try reader.readUInt8(offset: rootOffset + 24, context: "AEA root header compression")
                let checksumMode = try reader.readUInt8(offset: rootOffset + 25, context: "AEA root header checksumMode")
                let candidate = AEARootHeader(
                    rawSize: rawSize,
                    containerSize: containerSize,
                    segmentSize: segmentSize,
                    segmentsPerCluster: segmentsPerCluster,
                    compression: ArchiveCompression(algorithmByte: compressionByte),
                    checksumModeRaw: checksumMode
                )
                if isPlausible(rootHeader: candidate, fileSize: reader.fileSize) {
                    rootHeader = candidate
                    let scanned = try scanAEAClusters(
                        reader: reader, authDataSize: authDataSize, rootHeader: candidate
                    )
                    clusters = scanned.clusters
                    segments = scanned.segments
                    trailingPadding = scanned.trailingPadding
                    if containerSize != reader.fileSize {
                        warnings.append(
                            "AEA containerSize（\(containerSize)）与文件大小（\(reader.fileSize)）不一致，文件可能被截断或追加了数据"
                        )
                    }
                    if !candidate.compression.isDecodableByCompressionFramework {
                        warnings.append("AEA segment 压缩方式为 \(candidate.compression.displayName)，当前无法解压")
                    }
                } else {
                    warnings.append("AEA root header 未通过合理性校验，未采信 segment 表；文件可能不是官方 Xcode .aea 或格式已变更")
                }
            } else {
                warnings.append("文件太短，读不到 AEA root header")
            }
        } else {
            warnings.append("未知 AEA profile \(profileRaw)，无法解析 payload")
        }

        let aea = AEAInfo(
            profileRaw: profileRaw,
            profile: profile,
            scryptStrength: scryptStrength,
            authDataSize: authDataSize,
            authEntries: authEntries,
            certificates: certificates,
            rootHeader: rootHeader,
            clusters: clusters,
            segments: segments,
            trailingPaddingByteCount: trailingPadding
        )
        return XcodeArchiveInfo(
            fileName: fileName,
            fileSize: reader.fileSize,
            format: .aea,
            aea: aea,
            xar: nil,
            pbzx: nil,
            innerPayloadDescription: "Apple Archive (AA01)",
            warnings: warnings
        )
    }

    private static func isPlausible(rootHeader: AEARootHeader, fileSize: UInt64) -> Bool {
        guard rootHeader.segmentSize >= 4096,
              rootHeader.segmentSize <= 64 * 1024 * 1024,
              rootHeader.segmentsPerCluster >= 1,
              rootHeader.segmentsPerCluster <= 1024,
              rootHeader.rawSize > 0,
              rootHeader.containerSize > 0,
              rootHeader.containerSize <= fileSize else { return false }
        // 解压后大小不可能是容器的一百倍以上；防把随机字节当 header。
        return rootHeader.rawSize <= rootHeader.containerSize * 100
    }

    private static func scanAEAClusters(
        reader: ArchiveFileReader,
        authDataSize: UInt32,
        rootHeader: AEARootHeader
    ) throws -> (clusters: [AEACluster], segments: [AEASegment], trailingPadding: UInt64) {
        let perCluster = Int(rootHeader.segmentsPerCluster)
        let totalSegments = Int(rootHeader.segmentCount)
        // 每条 segment 头 = 原始大小 4 + 压缩大小 4 + 校验和。
        // 校验和长度由 root header 的校验模式决定（0 / 8 / 32），不是恒为 40 字节。
        let checksumByteCount: Int
        switch rootHeader.checksumModeRaw {
        case 0: checksumByteCount = 0
        case 1: checksumByteCount = 8
        default: checksumByteCount = 32
        }
        let entrySize = 8 + checksumByteCount
        var clusters: [AEACluster] = []
        var segments: [AEASegment] = []
        var headerOffset = UInt64(authDataSize) + 0x13C
        var segmentIndex = 0
        var clusterIndex = 0

        while segmentIndex < totalSegments {
            let countInCluster = min(perCluster, totalSegments - segmentIndex)
            let headerTableBytes = UInt64(perCluster) * UInt64(entrySize)
            let hmacBytes = 32 + UInt64(perCluster) * 32
            let payloadOffset = headerOffset + headerTableBytes + hmacBytes
            guard payloadOffset <= reader.fileSize else {
                throw XcodeArchiveError.truncated(
                    context: "AEA cluster \(clusterIndex) 头表",
                    needed: payloadOffset,
                    available: reader.fileSize
                )
            }
            var dataOffset = payloadOffset
            for position in 0..<countInCluster {
                let entryOffset = headerOffset + UInt64(position) * UInt64(entrySize)
                let originalSize = try reader.readUInt32LE(
                    offset: entryOffset, context: "AEA segment 头"
                )
                let compressedSize = try reader.readUInt32LE(
                    offset: entryOffset + 4, context: "AEA segment 头"
                )
                let checksum = checksumByteCount > 0
                    ? try reader.read(
                        offset: entryOffset + 8,
                        length: checksumByteCount,
                        context: "AEA segment 校验和"
                    )
                    : Data()
                // 格式约定压缩后不小于原始大小时原样存放，因此 compressedSize
                // 不应超过 originalSize；这里统一限制在 segmentSize 内，避免恶意
                // 头把单段读取/解压放大到内存上限以上。
                guard originalSize > 0, originalSize <= rootHeader.segmentSize,
                      compressedSize > 0, compressedSize <= rootHeader.segmentSize else {
                    throw XcodeArchiveError.malformed(
                        context: "AEA segment \(segmentIndex)",
                        detail: "originalSize=\(originalSize) compressedSize=\(compressedSize) 不合理（segmentSize=\(rootHeader.segmentSize)）"
                    )
                }
                guard dataOffset + UInt64(compressedSize) <= reader.fileSize else {
                    throw XcodeArchiveError.truncated(
                        context: "AEA segment \(segmentIndex) 数据",
                        needed: dataOffset + UInt64(compressedSize),
                        available: reader.fileSize
                    )
                }
                segments.append(AEASegment(
                    index: segmentIndex,
                    clusterIndex: clusterIndex,
                    fileOffset: dataOffset,
                    compressedSize: compressedSize,
                    originalSize: originalSize,
                    checksum: checksum
                ))
                dataOffset += UInt64(compressedSize)
                segmentIndex += 1
            }
            clusters.append(AEACluster(
                index: clusterIndex,
                headerOffset: headerOffset,
                payloadOffset: payloadOffset,
                segmentRange: (segmentIndex - countInCluster)..<segmentIndex
            ))
            // 下一个 cluster 的头表紧跟在本 cluster 的 segment 数据之后。
            headerOffset = dataOffset
            clusterIndex += 1
        }

        let originalTotal = segments.reduce(UInt64(0)) { $0 + UInt64($1.originalSize) }
        guard originalTotal == rootHeader.rawSize else {
            throw XcodeArchiveError.malformed(
                context: "AEA segment 表",
                detail: "segment 原始大小合计 \(originalTotal) 与 root header rawSize \(rootHeader.rawSize) 不符"
            )
        }
        let trailing = reader.fileSize >= headerOffset ? reader.fileSize - headerOffset : 0
        return (clusters, segments, trailing)
    }

    /// 解析 auth data binary plist，提取条目清单与证书链。
    private static func parseAuthData(
        _ authData: Data
    ) -> (entries: [AEAAuthEntry], certificates: [AEACertificateSummary]) {
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let object = try? PropertyListSerialization.propertyList(
            from: authData, options: [], format: &format
        ), let dictionary = object as? [String: Any] else {
            // 实际 AEA auth data 往往是拼接的键值条目
            // （u32 LE 总长度 + 以 NUL 结尾的键 + 值），不是 plist。
            return parseAuthDataEntries(authData)
        }
        var entries: [AEAAuthEntry] = []
        var certificates: [AEACertificateSummary] = []
        for key in dictionary.keys.sorted() {
            let value = dictionary[key]
            let byteCount: Int
            let valueKind: String
            switch value {
            case let data as Data:
                byteCount = data.count
                valueKind = "Data"
                if key == "com.apple.ias.signature.certificate-chain" {
                    certificates = splitCertificateChain(data)
                }
            case let string as String:
                byteCount = string.utf8.count
                valueKind = "String"
            case let array as [Any]:
                byteCount = array.count
                valueKind = "Array"
            default:
                byteCount = 0
                valueKind = String(describing: type(of: value as Any))
            }
            entries.append(AEAAuthEntry(key: key, byteCount: byteCount, valueKind: valueKind))
        }
        return (entries, certificates)
    }

    /// 解析 TLV 形式的 auth data：每条 u32 LE 长度（含长度字段），
    /// 接着 NUL 结尾的键，剩余字节为值。
    private static func parseAuthDataEntries(
        _ authData: Data
    ) -> (entries: [AEAAuthEntry], certificates: [AEACertificateSummary]) {
        var entries: [AEAAuthEntry] = []
        var certificates: [AEACertificateSummary] = []
        let bytes = [UInt8](authData)
        var cursor = 0
        while cursor + 4 <= bytes.count {
            let length = Int(bytes[cursor]) | (Int(bytes[cursor + 1]) << 8)
                | (Int(bytes[cursor + 2]) << 16) | (Int(bytes[cursor + 3]) << 24)
            guard length >= 4, cursor + length <= bytes.count else { break }
            let body = bytes[(cursor + 4)..<(cursor + length)]
            guard let zero = body.firstIndex(of: 0) else { break }
            let key = String(bytes: body[body.startIndex..<zero], encoding: .utf8) ?? ""
            let valueBytes = body[(zero + 1)..<body.endIndex]
            let value = Data(valueBytes)
            entries.append(AEAAuthEntry(
                key: key, byteCount: value.count, valueKind: "Data"
            ))
            if key == "com.apple.ias.signature.certificate-chain" {
                certificates = splitCertificateChain(value)
            }
            cursor += length
        }
        return (entries, certificates)
    }

    /// 把拼接的 DER 证书链切成一张张证书（SEQUENCE + 长度前缀）。
    private static func splitCertificateChain(_ data: Data) -> [AEACertificateSummary] {
        var summaries: [AEACertificateSummary] = []
        var offset = data.startIndex
        while offset < data.endIndex {
            guard data[offset] == 0x30, offset + 1 < data.endIndex else { break }
            let lengthByte = data[offset + 1]
            let headerLength: Int
            let contentLength: Int
            if lengthByte & 0x80 == 0 {
                headerLength = 2
                contentLength = Int(lengthByte)
            } else {
                let lengthByteCount = Int(lengthByte & 0x7F)
                guard lengthByteCount > 0, lengthByteCount <= 4,
                      offset + 2 + lengthByteCount <= data.endIndex else { break }
                var length = 0
                for index in 0..<lengthByteCount {
                    length = (length << 8) | Int(data[offset + 2 + index])
                }
                headerLength = 2 + lengthByteCount
                contentLength = length
            }
            let totalLength = headerLength + contentLength
            guard totalLength > 0, offset + totalLength <= data.endIndex else { break }
            let der = Data(data[offset..<(offset + totalLength)])
            summaries.append(AEACertificateSummary(
                index: summaries.count,
                derByteCount: der.count,
                sha256Hex: ArchiveSHA256.hexDigest(of: der),
                printableStrings: printableStrings(in: der)
            ))
            offset += totalLength
        }
        return summaries
    }

    /// 启发式提取 DER 里的可打印 ASCII 串（颁发者/主体名通常在其中）。
    private static func printableStrings(in data: Data, minimumLength: Int = 4) -> [String] {
        var strings: [String] = []
        var current: [UInt8] = []
        func flush() {
            if current.count >= minimumLength,
               let string = String(bytes: current, encoding: .ascii),
               string.contains(where: { $0.isLetter }) {
                strings.append(string)
            }
            current = []
        }
        for byte in data {
            if byte >= 0x20, byte <= 0x7E {
                current.append(byte)
            } else {
                flush()
            }
        }
        flush()
        return Array(strings.prefix(24))
    }
}

// MARK: - xar / pbzx 解析

extension XcodeArchive {

    private static func inspectXIP(reader: ArchiveFileReader, fileName: String) throws -> XcodeArchiveInfo {
        // xar 头（大端）：magic(4) | headerSize u16 | version u16
        //                | tocCompressed u64 | tocUncompressed u64 | checksumAlg u32
        let headerSize = try reader.readUInt16BE(offset: 4, context: "xar 头")
        let version = try reader.readUInt16BE(offset: 6, context: "xar 头")
        let tocCompressed = try reader.readUInt64BE(offset: 8, context: "xar TOC 长度")
        let tocUncompressed = try reader.readUInt64BE(offset: 16, context: "xar TOC 长度")
        let checksumRaw = try reader.readUInt32BE(offset: 24, context: "xar 校验算法")

        guard headerSize >= 28 else {
            throw XcodeArchiveError.malformed(context: "xar 头", detail: "headerSize=\(headerSize) 小于 28")
        }
        guard tocCompressed > 0, tocCompressed <= 64 * 1024 * 1024,
              tocUncompressed > 0, tocUncompressed <= 256 * 1024 * 1024 else {
            throw XcodeArchiveError.malformed(
                context: "xar TOC",
                detail: "TOC 长度不合理：压缩 \(tocCompressed)，解压 \(tocUncompressed)"
            )
        }
        let heapOffset = UInt64(headerSize) + tocCompressed
        guard heapOffset <= reader.fileSize else {
            throw XcodeArchiveError.truncated(
                context: "xar TOC", needed: heapOffset, available: reader.fileSize
            )
        }

        let tocData = try reader.read(
            offset: UInt64(headerSize), length: Int(tocCompressed), context: "xar TOC"
        )
        let tocXML = try ArchiveStreamDecoder.decodeToData(
            tocData, compression: .zlib, expectedSize: tocUncompressed, context: "xar TOC"
        )
        let parsed = try XarTOCParser.parse(xmlData: tocXML, heapOffset: heapOffset)

        var warnings: [String] = []
        var tocChecksumVerified = false
        if let style = parsed.checksumStyle,
           let checksumHeapOffset = parsed.checksumHeapOffset,
           let checksumSize = parsed.checksumSize {
            if style.lowercased() == "sha256" || checksumRaw == XarChecksumAlgorithm.sha256.rawValue {
                let stored = try reader.read(
                    offset: heapOffset + checksumHeapOffset,
                    length: Int(checksumSize),
                    context: "xar TOC checksum"
                )
                tocChecksumVerified = ArchiveSHA256.hash(tocData) == stored
                if !tocChecksumVerified {
                    warnings.append("xar TOC 的 SHA-256 校验不通过，文件可能已损坏")
                }
            } else {
                warnings.append("xar TOC checksum 为 \(style)，当前未校验（只校验 SHA-256）")
            }
        }
        if parsed.hasSignature {
        } else {
            warnings.append("xar TOC 里没有签名条目，无法确认来源")
        }

        let xar = XarInfo(
            headerSize: headerSize,
            version: version,
            tocCompressedLength: tocCompressed,
            tocUncompressedLength: tocUncompressed,
            checksumAlgorithmRaw: checksumRaw,
            heapOffset: heapOffset,
            entries: parsed.entries,
            tocChecksumStyle: parsed.checksumStyle,
            tocChecksumHeapOffset: parsed.checksumHeapOffset,
            tocChecksumSize: parsed.checksumSize,
            tocChecksumVerified: tocChecksumVerified,
            hasSignature: parsed.hasSignature,
            signatureStyle: parsed.signatureStyle,
            signatureCreationTime: parsed.signatureCreationTime
        )

        var pbzx: PBZXInfo?
        if let content = xar.contentEntry {
            if let encoding = content.encodingStyle,
               encoding != "application/octet-stream" {
                warnings.append("Content 条目 encoding 为 \(encoding)，不是预期的原始 pbzx 流")
            }
            pbzx = try scanPBZX(
                reader: reader, offset: content.absoluteOffset, length: content.storedLength
            )
            if let pbzx, !pbzx.compression.isDecodableByCompressionFramework {
                warnings.append("pbzx 压缩方式为 \(pbzx.compression.displayName)，当前无法解压")
            }
        } else {
            warnings.append("xar 目录里没有 Content 条目，不像 Xcode .xip")
        }

        return XcodeArchiveInfo(
            fileName: fileName,
            fileSize: reader.fileSize,
            format: .xip,
            aea: nil,
            xar: xar,
            pbzx: pbzx,
            innerPayloadDescription: "cpio（odc/newc，扫描条目时确认）",
            warnings: warnings
        )
    }

    /// 扫描 pbzx 分块表：pbz<algo> | blockSize u64 BE |
    /// 每块 originalSize u64 BE、compressedSize u64 BE、数据。
    /// 两大小相等表示原样存放。只读块头并跳过数据，不解压。
    private static func scanPBZX(
        reader: ArchiveFileReader, offset: UInt64, length: UInt64
    ) throws -> PBZXInfo {
        guard length >= 12 else {
            throw XcodeArchiveError.malformed(context: "pbzx", detail: "流长 \(length) 小于 12 字节头")
        }
        let magic = try reader.readASCII(offset: offset, length: 3, context: "pbzx 头")
        guard magic == "pbz" else {
            throw XcodeArchiveError.malformed(context: "pbzx", detail: "magic 为 \(magic)，预期 pbz")
        }
        let algorithmByte = try reader.readUInt8(offset: offset + 3, context: "pbzx 算法")
        let compression = ArchiveCompression(algorithmByte: algorithmByte)
        let blockSize = try reader.readUInt64BE(offset: offset + 4, context: "pbzx blockSize")
        // unpbzx 等实现读取 blockSize 但不依赖它；部分真实 pbzx 为 0，
        // 因此允许 0，只在非 0 时校验块声明，并额外用内存上限约束单块。
        guard blockSize <= 256 * 1024 * 1024 else {
            throw XcodeArchiveError.malformed(context: "pbzx", detail: "blockSize=\(blockSize) 不合理")
        }
        let maxChunkBytes = UInt64(XZStreamDecoder.maxDecodedBytes)

        var chunks: [PBZXChunk] = []
        var cursor = offset + 12
        let streamEnd = offset + length
        while cursor < streamEnd {
            if streamEnd - cursor < 16 {
                // 尾部填充允许任意长度的 0 字节；非零则是截断块头。
                let tail = try reader.read(
                    offset: cursor, length: Int(streamEnd - cursor), context: "pbzx 尾部"
                )
                guard tail.allSatisfy({ $0 == 0 }) else {
                    throw XcodeArchiveError.truncated(
                        context: "pbzx 块头", needed: 16, available: streamEnd - cursor
                    )
                }
                break
            }
            let originalSize = try reader.readUInt64BE(offset: cursor, context: "pbzx 块头")
            let compressedSize = try reader.readUInt64BE(offset: cursor + 8, context: "pbzx 块头")
            let dataOffset = cursor + 16
            guard compressedSize <= streamEnd - dataOffset else {
                throw XcodeArchiveError.truncated(
                    context: "pbzx 块 \(chunks.count) 数据",
                    needed: compressedSize,
                    available: streamEnd - dataOffset
                )
            }
            if originalSize == 0, compressedSize == 0 {
                break // 尾部填充
            }
            if blockSize > 0 {
                guard originalSize <= blockSize else {
                    throw XcodeArchiveError.malformed(
                        context: "pbzx 块 \(chunks.count)",
                        detail: "originalSize \(originalSize) 超过 blockSize \(blockSize)"
                    )
                }
            }
            guard originalSize <= maxChunkBytes, compressedSize <= maxChunkBytes else {
                throw XcodeArchiveError.malformed(
                    context: "pbzx 块 \(chunks.count)",
                    detail: "块大小 originalSize=\(originalSize) compressedSize=\(compressedSize) 超过内存上限 \(maxChunkBytes) 字节"
                )
            }
            chunks.append(PBZXChunk(
                index: chunks.count,
                fileOffset: dataOffset,
                originalSize: originalSize,
                compressedSize: compressedSize
            ))
            cursor = dataOffset + compressedSize
        }
        guard !chunks.isEmpty else {
            throw XcodeArchiveError.malformed(context: "pbzx", detail: "没有任何数据块")
        }
        return PBZXInfo(
            compression: compression,
            blockSize: blockSize,
            chunks: chunks,
            streamOffset: offset,
            streamLength: length
        )
    }
}

/// xar TOC XML 解析。TOC 结构：
/// <xar><toc>
///   <checksum style="sha1"><offset>0</offset><size>20</size></checksum>
///   <signature style="RSA"><offset>..</offset><size>..</size>...</signature>
///   <file id=".."><name>Content</name><type>file</type>
///     <data><offset>..</offset><length>..</length><size>..</size>
///       <encoding style="application/octet-stream"/>
///       <extracted-checksum style="sha1">hex</extracted-checksum>
///     </data>
///     <file>...嵌套子条目...</file>
///   </file>
/// </toc></xar>
private final class XarTOCParser: NSObject, XMLParserDelegate {
    struct Result {
        var entries: [XarEntry] = []
        var checksumStyle: String?
        var checksumHeapOffset: UInt64?
        var checksumSize: UInt64?
        var hasSignature = false
        var signatureStyle: String?
        var signatureCreationTime: String?
    }

    private final class EntryBuilder {
        var id: String?
        var name: String?
        var type: String?
        var heapOffset: UInt64 = 0
        var storedLength: UInt64 = 0
        var decodedSize: UInt64 = 0
        var encodingStyle: String?
        var extractedChecksumHex: String?
        var archivedChecksumHex: String?
    }

    private let heapOffset: UInt64
    private var result = Result()
    private var elementStack: [String] = []
    private var entryStack: [EntryBuilder] = []
    private var currentText = ""
    private var parseError: Error?

    private init(heapOffset: UInt64) {
        self.heapOffset = heapOffset
        super.init()
    }

    static func parse(xmlData: Data, heapOffset: UInt64) throws -> Result {
        let delegate = XarTOCParser(heapOffset: heapOffset)
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else {
            let detail = delegate.parseError?.localizedDescription
                ?? parser.parserError?.localizedDescription
                ?? "未知 XML 错误"
            throw XcodeArchiveError.malformed(context: "xar TOC XML", detail: detail)
        }
        return delegate.result
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        elementStack.append(elementName)
        currentText = ""
        switch elementName {
        case "file":
            let builder = EntryBuilder()
            builder.id = attributeDict["id"]
            entryStack.append(builder)
        case "checksum" where entryStack.isEmpty:
            result.checksumStyle = attributeDict["style"]
        case "signature":
            result.hasSignature = true
            result.signatureStyle = attributeDict["style"]
        case "encoding":
            entryStack.last?.encodingStyle = attributeDict["style"]
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = elementStack.count >= 2 ? elementStack[elementStack.count - 2] : nil
        currentText = ""
        elementStack.removeLast()

        switch elementName {
        case "name":
            entryStack.last?.name = text
        case "type":
            entryStack.last?.type = text
        case "offset", "length", "size":
            let value = UInt64(text) ?? 0
            if parent == "data", let builder = entryStack.last {
                switch elementName {
                case "offset": builder.heapOffset = value
                case "length": builder.storedLength = value
                default: builder.decodedSize = value
                }
            } else if parent == "checksum", entryStack.isEmpty {
                if elementName == "offset" { result.checksumHeapOffset = value }
                if elementName == "size" { result.checksumSize = value }
            }
        case "extracted-checksum":
            entryStack.last?.extractedChecksumHex = text
        case "archived-checksum":
            entryStack.last?.archivedChecksumHex = text
        case "signature-creation-time":
            result.signatureCreationTime = text
        case "file":
            guard let builder = entryStack.popLast() else { return }
            let name = builder.name ?? ""
            // 祖先目录名拼成完整路径；祖先 name 尚未解析时退化为仅本名。
            let ancestorNames = entryStack.compactMap(\.name).filter { !$0.isEmpty }
            let path = (ancestorNames + [name]).joined(separator: "/")
            result.entries.append(XarEntry(
                id: builder.id,
                path: path,
                type: builder.type ?? "file",
                heapOffset: builder.heapOffset,
                absoluteOffset: heapOffset + builder.heapOffset,
                storedLength: builder.storedLength,
                decodedSize: builder.decodedSize,
                encodingStyle: builder.encodingStyle,
                extractedChecksumHex: builder.extractedChecksumHex,
                archivedChecksumHex: builder.archivedChecksumHex
            ))
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }
}

// MARK: - 解压后 payload 的随机读

/// 解压后 payload 的随机读接口。内层解析（AA01/cpio）只依赖它，
/// 不关心外层是 AEA segment 还是 pbzx chunk。
protocol DecompressedByteSource: AnyObject {
    var size: UInt64 { get }
    func read(offset: UInt64, length: Int, context: String) throws -> Data
}

/// AEA profile 0 的解压源：按 segment 解压并缓存最近一个 segment。
/// 顺序扫描时每个 segment 只解一次；随机跳读会重复解压，调用方应顺序访问。
final class AEADecodedSource: DecompressedByteSource {
    private let reader: ArchiveFileReader
    private let segments: [AEASegment]
    private let compression: ArchiveCompression
    private let checksumModeRaw: UInt8
    private let verifyChecksums: Bool
    let size: UInt64
    private var cachedIndex: Int?
    private var cachedData: Data = Data()
    /// segment 在解压流中的起始偏移（前缀和）。
    private let segmentStreamOffsets: [UInt64]

    init(
        reader: ArchiveFileReader,
        aea: AEAInfo,
        verifyChecksums: Bool
    ) throws {
        guard let root = aea.rootHeader else {
            throw XcodeArchiveError.malformed(
                context: "AEA", detail: "没有可用的 root header/segment 表，无法读取 payload"
            )
        }
        self.reader = reader
        self.segments = aea.segments
        self.compression = root.compression
        self.checksumModeRaw = root.checksumModeRaw
        self.verifyChecksums = verifyChecksums
        self.size = root.rawSize
        var offsets: [UInt64] = []
        var running: UInt64 = 0
        for segment in aea.segments {
            offsets.append(running)
            running += UInt64(segment.originalSize)
        }
        self.segmentStreamOffsets = offsets
    }

    func read(offset: UInt64, length: Int, context: String) throws -> Data {
        guard offset <= size, UInt64(length) <= size - offset else {
            throw XcodeArchiveError.truncated(
                context: context, needed: offset &+ UInt64(length), available: size
            )
        }
        var result = Data()
        result.reserveCapacity(length)
        var remaining = length
        var cursor = offset
        while remaining > 0 {
            let segment = try segment(containing: cursor)
            let within = Int(cursor - segmentStreamOffsets[segment.index])
            let take = min(remaining, segment.data.count - within)
            result.append(segment.data[within..<(within + take)])
            cursor += UInt64(take)
            remaining -= take
        }
        return result
    }

    private func segment(containing streamOffset: UInt64) throws -> (index: Int, data: Data) {
        var index = upperBound(segmentStreamOffsets, streamOffset)
        if index >= segments.count { index = segments.count - 1 }
        if cachedIndex == index {
            return (index, cachedData)
        }
        let segment = segments[index]
        let stored = try reader.read(
            offset: segment.fileOffset,
            length: Int(segment.compressedSize),
            context: "AEA segment \(index)"
        )
        let decoded: Data
        if compression == .none
            || stored.count == Int(segment.originalSize) {
            // 原样存放的 segment：压缩后大小 == 原始大小即直通（格式约定），
            // 不靠猜压缩流 magic，避免数据碰巧以 bvx 开头时误解压。
            guard stored.count == Int(segment.originalSize) else {
                throw XcodeArchiveError.decompressionFailed(
                    context: "AEA segment \(index)：直通数据 \(stored.count) 字节与声明 \(segment.originalSize) 不符"
                )
            }
            decoded = stored
        } else {
            decoded = try ArchiveStreamDecoder.decodeToData(
                stored,
                compression: compression,
                expectedSize: UInt64(segment.originalSize),
                context: "AEA segment \(index)"
            )
        }
        if verifyChecksums, checksumModeRaw == 2 {
            guard ArchiveSHA256.hash(decoded) == segment.checksum else {
                throw XcodeArchiveError.checksumMismatch(context: "AEA segment \(index)")
            }
        }
        cachedIndex = index
        cachedData = decoded
        return (index, decoded)
    }
}

/// 在递增的偏移表里找最后一个 <= 目标值的下标（二分）。
/// chunk/segment 数量大时线性扫描每次读取都要拷一遍表，太慢。
private func upperBound(_ offsets: [UInt64], _ target: UInt64) -> Int {
    var low = 0
    var high = offsets.count - 1
    var result = 0
    while low <= high {
        let mid = (low + high) / 2
        if offsets[mid] <= target {
            result = mid
            low = mid + 1
        } else {
            high = mid - 1
        }
    }
    return result
}

/// .xip Content 的解压源：按 pbzx chunk 解压并缓存最近一个 chunk。
final class PBZXDecodedSource: DecompressedByteSource {
    private let reader: ArchiveFileReader
    private let pbzx: PBZXInfo
    let size: UInt64
    private var cachedIndex: Int?
    private var cachedData: Data = Data()
    private let chunkStreamOffsets: [UInt64]

    init(reader: ArchiveFileReader, pbzx: PBZXInfo) {
        self.reader = reader
        self.pbzx = pbzx
        self.size = pbzx.totalOriginalSize
        var offsets: [UInt64] = []
        var running: UInt64 = 0
        for chunk in pbzx.chunks {
            offsets.append(running)
            running += chunk.originalSize
        }
        self.chunkStreamOffsets = offsets
    }

    func read(offset: UInt64, length: Int, context: String) throws -> Data {
        guard offset <= size, UInt64(length) <= size - offset else {
            throw XcodeArchiveError.truncated(
                context: context, needed: offset &+ UInt64(length), available: size
            )
        }
        var result = Data()
        result.reserveCapacity(length)
        var remaining = length
        var cursor = offset
        while remaining > 0 {
            let chunk = try chunk(containing: cursor)
            let within = Int(cursor - chunkStreamOffsets[chunk.index])
            let take = min(remaining, chunk.data.count - within)
            result.append(chunk.data[within..<(within + take)])
            cursor += UInt64(take)
            remaining -= take
        }
        return result
    }

    private func chunk(containing streamOffset: UInt64) throws -> (index: Int, data: Data) {
        var index = upperBound(chunkStreamOffsets, streamOffset)
        if index >= pbzx.chunks.count { index = pbzx.chunks.count - 1 }
        if cachedIndex == index {
            return (index, cachedData)
        }
        let chunk = pbzx.chunks[index]
        let maxChunkBytes = UInt64(XZStreamDecoder.maxDecodedBytes)
        guard chunk.compressedSize <= maxChunkBytes, chunk.originalSize <= maxChunkBytes else {
            throw XcodeArchiveError.malformed(
                context: "pbzx 块 \(index)",
                detail: "块大小 originalSize=\(chunk.originalSize) compressedSize=\(chunk.compressedSize) 超过内存上限 \(maxChunkBytes) 字节"
            )
        }
        let stored = try reader.read(
            offset: chunk.fileOffset,
            length: Int(chunk.compressedSize),
            context: "pbzx 块 \(index)"
        )
        let decoded: Data
        if chunk.isStored {
            decoded = stored
        } else {
            decoded = try ArchiveStreamDecoder.decodeToData(
                stored,
                compression: pbzx.compression,
                expectedSize: chunk.originalSize,
                context: "pbzx 块 \(index)"
            )
        }
        cachedIndex = index
        cachedData = decoded
        return (index, decoded)
    }
}

// MARK: - 内层条目扫描（AA01 / cpio）

/// 扫描阶段的原始进度（fraction 是 0...1 的扫描进度，调用方决定如何映射到总进度）。
private struct ArchiveScanProgress {
    var currentPath: String
    var scannedEntryCount: Int
    var processedByteCount: UInt64
    var totalByteCount: UInt64
    var fraction: Double
}

/// 扫描结果收集器：边扫边过滤，只保存命中 SDK 过滤器的条目，
/// 不再把整套 Xcode 的全部条目留在内存里。
private struct ArchiveScanOutcome {
    var matchedEntries: [ArchiveEntry] = []
    var totalScannedCount = 0
    var matchedByteCount: UInt64 = 0
    var skippedCount = 0
    var skippedByteCount: UInt64 = 0
}

extension XcodeArchive {

    /// 逐段/逐块解压并扫描内层条目，只返回命中过滤器的条目。
    /// 扫描时逐条回调 progress（已扫描条目数、已处理字节/总字节、当前路径）；
    /// 跳过的文件数据不落盘，但定位后续条目所需的 segment/chunk 会按需解压。
    /// 调用方应在后台执行，并使用节流器刷新界面。
    public static func scanEntries(
        url: URL,
        info: XcodeArchiveInfo,
        filter: SDKPathFilter = .iPhoneOSSDK,
        verifySegmentChecksums: Bool = true,
        isCancelled: () -> Bool = { false },
        progress: (ArchiveExtractionProgress) -> Void = { _ in }
    ) throws -> ArchiveEntryScanResult {
        let source = try makeDecodedSource(
            url: url, info: info, verifySegmentChecksums: verifySegmentChecksums
        )
        return try scanEntries(
            source: source,
            filter: filter,
            isCancelled: isCancelled,
            onScanProgress: { update in
                progress(ArchiveExtractionProgress(
                    phase: .scanning,
                    currentPath: update.currentPath,
                    scannedEntryCount: update.scannedEntryCount,
                    processedByteCount: update.processedByteCount,
                    totalByteCount: update.totalByteCount,
                    fraction: update.fraction
                ))
            }
        )
    }

    private static func makeDecodedSource(
        url: URL, info: XcodeArchiveInfo, verifySegmentChecksums: Bool
    ) throws -> any DecompressedByteSource {
        let reader = try ArchiveFileReader(url: url)
        switch info.format {
        case .aea:
            guard let aea = info.aea else {
                throw XcodeArchiveError.malformed(context: "AEA", detail: "缺少 AEA 解析结果")
            }
            if let profile = aea.profile, profile.isEncrypted {
                throw XcodeArchiveError.encryptedArchiveRequiresKey(profile: profile.rawValue)
            }
            return try AEADecodedSource(
                reader: reader, aea: aea, verifyChecksums: verifySegmentChecksums
            )
        case .xip:
            guard let pbzx = info.pbzx else { throw XcodeArchiveError.missingContentEntry }
            return PBZXDecodedSource(reader: reader, pbzx: pbzx)
        case .unknown:
            throw XcodeArchiveError.unrecognizedMagic(info.fileName)
        }
    }

    private static func scanEntries(
        source: any DecompressedByteSource,
        filter: SDKPathFilter,
        isCancelled: () -> Bool,
        onScanProgress: (ArchiveScanProgress) -> Void
    ) throws -> ArchiveEntryScanResult {
        guard source.size >= 6 else {
            throw XcodeArchiveError.fileTooSmall(byteCount: source.size)
        }
        let totalBytes = source.size
        let magic = try source.read(offset: 0, length: 6, context: "内层 payload 头")
        let magicText = String(bytes: [UInt8](magic), encoding: .ascii) ?? ""

        var lastPath = ""
        let receiveEntry: (String, Int, UInt64) -> Void = { path, scannedCount, scannedBytes in
            if !path.isEmpty { lastPath = path }
            let bounded = min(scannedBytes, totalBytes)
            onScanProgress(ArchiveScanProgress(
                currentPath: path.isEmpty ? lastPath : path,
                scannedEntryCount: scannedCount,
                processedByteCount: bounded,
                totalByteCount: totalBytes,
                fraction: totalBytes > 0 ? min(1, Double(bounded) / Double(totalBytes)) : 1
            ))
        }

        let outcome: ArchiveScanOutcome
        let innerFormat: String
        if magicText.hasPrefix("AA01") || magicText.hasPrefix("YAA1") {
            outcome = try scanAppleArchiveEntries(
                source: source, filter: filter, isCancelled: isCancelled, onEntry: receiveEntry
            )
            innerFormat = "AA01"
        } else if magicText.hasPrefix("070707") {
            outcome = try scanCPIOEntries(
                source: source, variant: .odc, filter: filter,
                isCancelled: isCancelled, onEntry: receiveEntry
            )
            innerFormat = "cpio-odc"
        } else if magicText.hasPrefix("070701") || magicText.hasPrefix("070702") {
            outcome = try scanCPIOEntries(
                source: source, variant: .newc, filter: filter,
                isCancelled: isCancelled, onEntry: receiveEntry
            )
            innerFormat = "cpio-newc"
        } else {
            throw XcodeArchiveError.unrecognizedMagic(
                "内层 payload 头 \(magicText.isEmpty ? magic.archiveHexString : magicText)"
            )
        }

        // 扫描到尾部（包括尾部填充）时补一次 100% 的扫描进度。
        onScanProgress(ArchiveScanProgress(
            currentPath: lastPath,
            scannedEntryCount: outcome.totalScannedCount,
            processedByteCount: totalBytes,
            totalByteCount: totalBytes,
            fraction: 1
        ))
        return ArchiveEntryScanResult(
            matchedEntries: outcome.matchedEntries,
            totalScannedCount: outcome.totalScannedCount,
            matchedByteCount: outcome.matchedByteCount,
            skippedCount: outcome.skippedCount,
            skippedByteCount: outcome.skippedByteCount,
            innerFormat: innerFormat
        )
    }

    /// 边扫描边过滤：命中过滤器的条目才进入 matchedEntries。
    private static func recordScannedEntry(
        _ entry: ArchiveEntry,
        filter: SDKPathFilter,
        outcome: inout ArchiveScanOutcome
    ) {
        outcome.totalScannedCount += 1
        if filter.matches(entry.path) {
            outcome.matchedEntries.append(entry)
            outcome.matchedByteCount += entry.size
        } else {
            outcome.skippedCount += 1
            outcome.skippedByteCount += entry.size
        }
    }

    /// Apple Archive (AA01) 条目扫描。
    /// 每条：magic(4) | headerSize u16 LE（含 magic）| 字段序列 | blob 数据。
    /// 字段：3 字节 key + 1 字节类型。类型决定值在头中的占位：
    ///   '1'/'2'/'4'/'8' 小端整数；'P' 字符串（u16 LE 长度+字节）；
    ///   'A'/'B'/'C' blob（u16/u32/u64 大小在头中，数据在头之后按字段顺序）；
    ///   '*' 零长；'F'4 'G'20 'H'32 'I'48 'J'64 'S'8 'T'12 定长。
    /// 遇到未知类型必须停下报错，不能猜偏移继续。
    private static func scanAppleArchiveEntries(
        source: any DecompressedByteSource,
        filter: SDKPathFilter,
        isCancelled: () -> Bool,
        onEntry: (_ path: String, _ scannedCount: Int, _ scannedBytes: UInt64) -> Void
    ) throws -> ArchiveScanOutcome {
        var outcome = ArchiveScanOutcome()
        var offset: UInt64 = 0
        let fixedLengths: [UInt8: Int] = [
            UInt8(ascii: "*"): 0, UInt8(ascii: "F"): 4, UInt8(ascii: "G"): 20,
            UInt8(ascii: "H"): 32, UInt8(ascii: "I"): 48, UInt8(ascii: "J"): 64,
            UInt8(ascii: "S"): 8, UInt8(ascii: "T"): 12,
        ]

        while offset + 6 <= source.size {
            if isCancelled() { throw XcodeArchiveError.cancelled }
            let headerStart = try source.read(offset: offset, length: 6, context: "AA01 条目头")
            let magic = String(bytes: [UInt8](headerStart.prefix(4)), encoding: .ascii) ?? ""
            if magic.unicodeScalars.allSatisfy({ $0.value == 0 }) {
                break // 尾部零填充
            }
            guard magic == "AA01" || magic == "YAA1" else {
                throw XcodeArchiveError.malformed(
                    context: "AA01 条目 @\(offset)", detail: "magic 为 \(magic)"
                )
            }
            let headerSize = Int(headerStart[4]) | (Int(headerStart[5]) << 8)
            guard headerSize >= 6, offset + UInt64(headerSize) <= source.size else {
                throw XcodeArchiveError.truncated(
                    context: "AA01 条目头 @\(offset)",
                    needed: offset + UInt64(headerSize),
                    available: source.size
                )
            }
            let header = try source.read(
                offset: offset, length: headerSize, context: "AA01 条目头"
            )

            var path = ""
            var entryType: UInt8 = 0
            var mode: UInt32 = 0
            var linkTarget: String?
            var blobs: [(key: String, size: UInt64)] = []

            var cursor = 6
            while cursor + 4 <= headerSize {
                let key = String(bytes: [UInt8](header[cursor..<(cursor + 3)]), encoding: .ascii) ?? ""
                let typeByte = header[cursor + 3]
                cursor += 4
                switch typeByte {
                case UInt8(ascii: "1"), UInt8(ascii: "2"),
                     UInt8(ascii: "4"), UInt8(ascii: "8"):
                    let byteCount = Int(typeByte - UInt8(ascii: "0"))
                    guard cursor + byteCount <= headerSize else {
                        throw XcodeArchiveError.malformed(
                            context: "AA01 字段 \(key)", detail: "整数值越出条目头"
                        )
                    }
                    var value: UInt64 = 0
                    for index in 0..<byteCount {
                        value |= UInt64(header[cursor + index]) << UInt64(index * 8)
                    }
                    cursor += byteCount
                    if key == "TYP" { entryType = UInt8(truncatingIfNeeded: value) }
                    if key == "MOD" { mode = UInt32(truncatingIfNeeded: value) }
                case UInt8(ascii: "P"):
                    guard cursor + 2 <= headerSize else {
                        throw XcodeArchiveError.malformed(
                            context: "AA01 字段 \(key)", detail: "字符串长度越出条目头"
                        )
                    }
                    let length = Int(header[cursor]) | (Int(header[cursor + 1]) << 8)
                    cursor += 2
                    guard cursor + length <= headerSize else {
                        throw XcodeArchiveError.malformed(
                            context: "AA01 字段 \(key)", detail: "字符串内容越出条目头"
                        )
                    }
                    let string = String(
                        bytes: [UInt8](header[cursor..<(cursor + length)]), encoding: .utf8
                    ) ?? ""
                    cursor += length
                    if key == "PAT" { path = string }
                    if key == "LNK" { linkTarget = string }
                case UInt8(ascii: "A"), UInt8(ascii: "B"), UInt8(ascii: "C"):
                    let byteCount = typeByte == UInt8(ascii: "A") ? 2
                        : (typeByte == UInt8(ascii: "B") ? 4 : 8)
                    guard cursor + byteCount <= headerSize else {
                        throw XcodeArchiveError.malformed(
                            context: "AA01 字段 \(key)", detail: "blob 大小越出条目头"
                        )
                    }
                    var size: UInt64 = 0
                    for index in 0..<byteCount {
                        size |= UInt64(header[cursor + index]) << UInt64(index * 8)
                    }
                    cursor += byteCount
                    blobs.append((key: key, size: size))
                default:
                    guard let fixedLength = fixedLengths[typeByte] else {
                        throw XcodeArchiveError.malformed(
                            context: "AA01 字段 \(key)",
                            detail: "未知字段类型 \(String(bytes: [typeByte], encoding: .ascii) ?? "?")，停止解析以免偏移错位"
                        )
                    }
                    cursor += fixedLength
                    guard cursor <= headerSize else {
                        throw XcodeArchiveError.malformed(
                            context: "AA01 字段 \(key)", detail: "定长值越出条目头"
                        )
                    }
                }
            }

            let blobStart = offset + UInt64(headerSize)
            var blobCursor = blobStart
            var dataOffset: UInt64 = blobStart
            var dataSize: UInt64 = 0
            for blob in blobs {
                if blob.key == "DAT" {
                    dataOffset = blobCursor
                    dataSize = blob.size
                }
                let (nextCursor, overflow) = blobCursor.addingReportingOverflow(blob.size)
                guard !overflow else {
                    throw XcodeArchiveError.malformed(
                        context: "AA01 条目 \(path)", detail: "blob 大小溢出"
                    )
                }
                blobCursor = nextCursor
            }
            guard blobCursor <= source.size else {
                throw XcodeArchiveError.truncated(
                    context: "AA01 条目 \(path) 数据",
                    needed: blobCursor,
                    available: source.size
                )
            }

            let kind: ArchiveEntryKind
            switch entryType {
            case UInt8(ascii: "F"): kind = .file
            case UInt8(ascii: "D"): kind = .directory
            case UInt8(ascii: "L"): kind = .symlink
            default: kind = .other
            }
            // 空路径的目录条目是归档根标记，不计入条目。
            if !path.isEmpty {
                recordScannedEntry(
                    ArchiveEntry(
                        path: path,
                        kind: kind,
                        size: dataSize,
                        mode: mode,
                        linkTarget: linkTarget,
                        dataOffset: dataOffset,
                        innerFormat: "AA01"
                    ),
                    filter: filter,
                    outcome: &outcome
                )
            }
            onEntry(path.isEmpty ? "(根目录)" : path, outcome.totalScannedCount, blobCursor)
            offset = blobCursor
        }
        return outcome
    }

    private enum CPIOVariant {
        case odc   // 070707，八进制 ASCII 字段，Xcode .xip 用这个
        case newc  // 070701/070702，十六进制 ASCII 字段，4 字节对齐
    }

    /// cpio 条目扫描。odc 头 76 字节：
    /// magic6 dev6 ino6 mode6 uid6 gid6 nlink6 rdev6 mtime11 namesize6 filesize11，
    /// 均为八进制 ASCII；名字 namesize 字节（含结尾 NUL），随后文件数据，无对齐。
    /// newc 头 110 字节，字段为 8 位十六进制，名字与数据按 4 字节对齐。
    private static func scanCPIOEntries(
        source: any DecompressedByteSource,
        variant: CPIOVariant,
        filter: SDKPathFilter,
        isCancelled: () -> Bool,
        onEntry: (_ path: String, _ scannedCount: Int, _ scannedBytes: UInt64) -> Void
    ) throws -> ArchiveScanOutcome {
        var outcome = ArchiveScanOutcome()
        var offset: UInt64 = 0

        func parseField(_ bytes: ArraySlice<UInt8>, radix: Int) -> UInt64 {
            let text = String(bytes: [UInt8](bytes), encoding: .ascii) ?? ""
            return UInt64(text.trimmingCharacters(in: .whitespaces), radix: radix) ?? 0
        }

        while offset < source.size {
            if isCancelled() { throw XcodeArchiveError.cancelled }
            let headerSize = variant == .odc ? 76 : 110
            guard offset + UInt64(headerSize) <= source.size else { break }
            let header = [UInt8](try source.read(
                offset: offset, length: headerSize, context: "cpio 条目头"
            ))
            let magic = String(bytes: [UInt8](header.prefix(6)), encoding: .ascii) ?? ""
            if magic.unicodeScalars.allSatisfy({ $0.value == 0 }) { break }

            let mode: UInt64
            let nameSize: UInt64
            let fileSize: UInt64
            switch variant {
            case .odc:
                guard magic == "070707" else {
                    throw XcodeArchiveError.malformed(
                        context: "cpio 条目 @\(offset)", detail: "magic 为 \(magic)"
                    )
                }
                mode = parseField(header[18..<24], radix: 8)
                nameSize = parseField(header[59..<65], radix: 8)
                fileSize = parseField(header[65..<76], radix: 8)
            case .newc:
                guard magic == "070701" || magic == "070702" else {
                    throw XcodeArchiveError.malformed(
                        context: "cpio 条目 @\(offset)", detail: "magic 为 \(magic)"
                    )
                }
                mode = parseField(header[14..<22], radix: 16)
                fileSize = parseField(header[54..<62], radix: 16)
                nameSize = parseField(header[94..<102], radix: 16)
            }
            guard nameSize > 0, nameSize <= 64 * 1024 else {
                throw XcodeArchiveError.malformed(
                    context: "cpio 条目 @\(offset)", detail: "namesize=\(nameSize) 不合理"
                )
            }

            var nameOffset = offset + UInt64(headerSize)
            if variant == .newc {
                nameOffset = offset + UInt64(headerSize)
            }
            let nameData = try source.read(
                offset: nameOffset, length: Int(nameSize), context: "cpio 条目名"
            )
            let name = String(
                bytes: [UInt8](nameData.prefix(while: { $0 != 0 })), encoding: .utf8
            ) ?? ""
            if name == "TRAILER!!!" { break }

            var dataOffset = nameOffset + nameSize
            if variant == .newc {
                // 头+名字整体按 4 字节对齐。
                let headerAndName = UInt64(headerSize) + nameSize
                dataOffset = offset + ((headerAndName + 3) / 4) * 4
            }
            guard dataOffset <= source.size, fileSize <= source.size - dataOffset else {
                let needed = dataOffset.addingReportingOverflow(fileSize)
                throw XcodeArchiveError.truncated(
                    context: "cpio 条目 \(name) 数据",
                    needed: needed.overflow ? UInt64.max : needed.partialValue,
                    available: source.size
                )
            }

            let fileType = mode & 0o170000
            let kind: ArchiveEntryKind
            switch fileType {
            case 0o100000: kind = .file
            case 0o040000: kind = .directory
            case 0o120000: kind = .symlink
            default: kind = .other
            }
            var linkTarget: String?
            if kind == .symlink, fileSize > 0, fileSize <= 64 * 1024 {
                let targetData = try source.read(
                    offset: dataOffset, length: Int(fileSize), context: "cpio 符号链接目标"
                )
                linkTarget = String(bytes: [UInt8](targetData), encoding: .utf8)
            }
            if !name.isEmpty, name != "." {
                recordScannedEntry(
                    ArchiveEntry(
                        path: name,
                        kind: kind,
                        size: fileSize,
                        mode: UInt32(truncatingIfNeeded: mode),
                        linkTarget: linkTarget,
                        dataOffset: dataOffset,
                        innerFormat: variant == .odc ? "cpio-odc" : "cpio-newc"
                    ),
                    filter: filter,
                    outcome: &outcome
                )
            }

            var nextOffset = dataOffset + fileSize
            if variant == .newc {
                nextOffset = dataOffset + ((fileSize + 3) / 4) * 4
            }
            offset = nextOffset
            onEntry(name.isEmpty ? "(根目录)" : name, outcome.totalScannedCount, offset)
        }
        return outcome
    }
}

// MARK: - 提取计划与执行

extension XcodeArchive {

    /// 根据 inspect 结果生成提取计划，先给用户看清要做什么、缺什么，
    /// 再执行 extract。计划里未实现的能力（验签）会明确标注。
    public static func makeExtractionPlan(
        info: XcodeArchiveInfo,
        filter: SDKPathFilter = .iPhoneOSSDK
    ) -> ArchiveExtractionPlan {
        var steps: [ArchiveExtractionStep] = []
        var warnings = info.warnings
        var decompressedBytes: UInt64?

        switch info.format {
        case .aea:
            let certificateCount = info.aea?.certificates.count ?? 0
            steps.append(ArchiveExtractionStep(
                kind: .verifySignature,
                title: "检查安装包信息",
                detail: "已解析出 \(certificateCount) 张证书；来源可在 Xcode 中核对",
                estimatedByteCount: nil
            ))
            if let root = info.aea?.rootHeader {
                decompressedBytes = root.rawSize
                steps.append(ArchiveExtractionStep(
                    kind: .decodeSegments,
                    title: "解压 AEA segment",
                    detail: "\(info.aea?.segments.count ?? 0) 个 segment，\(root.compression.displayName)，"
                        + "校验和模式 \(root.checksumModeName)",
                    estimatedByteCount: root.rawSize
                ))
            } else {
                warnings.append("没有可用的 AEA segment 表，无法提取；请确认是官方 Xcode .aea（profile 0）")
            }
            steps.append(ArchiveExtractionStep(
                kind: .parseInnerArchive,
                title: "解析 Apple Archive (AA01) 条目",
                detail: "逐条读 PAT/TYP/DAT 字段，只登记条目位置，不整包落盘",
                estimatedByteCount: decompressedBytes
            ))
        case .xip:
            steps.append(ArchiveExtractionStep(
                kind: .verifySignature,
                title: "校验 xar 签名",
                detail: info.xar?.hasSignature == true
                    ? "安装包带签名信息；来源可在 Xcode 中核对"
                    : "安装包没有签名信息，请确认文件来自 Apple 官方下载页",
                estimatedByteCount: nil
            ))
            if let pbzx = info.pbzx {
                decompressedBytes = pbzx.totalOriginalSize
                steps.append(ArchiveExtractionStep(
                    kind: .decodeChunks,
                    title: "解压 pbzx 分块",
                    detail: "\(pbzx.chunks.count) 块（其中 \(pbzx.storedChunkCount) 块原样存放），"
                        + "\(pbzx.compression.displayName)，块大小 \(pbzx.blockSize)",
                    estimatedByteCount: pbzx.totalOriginalSize
                ))
            } else {
                warnings.append("没有 Content/pbzx，无法提取")
            }
            steps.append(ArchiveExtractionStep(
                kind: .parseInnerArchive,
                title: "解析 cpio 条目",
                detail: "逐条读 cpio 头，只登记条目位置，不整包落盘",
                estimatedByteCount: decompressedBytes
            ))
        case .unknown:
            warnings.append("未知格式，无法生成提取计划")
        }

        steps.append(ArchiveExtractionStep(
            kind: .filterPaths,
            title: "只保留 \(filter.requiredComponent)",
            detail: "路径组件精确匹配 \(filter.requiredComponent) 的条目才提取，"
                + "其余（模拟器、Mac 工具链、文档等）只计数不落盘",
            estimatedByteCount: nil
        ))
        steps.append(ArchiveExtractionStep(
            kind: .writeFiles,
            title: "写出 SDK 文件树",
            detail: "落盘到工具链目录/\(filter.requiredComponent)/...，保留符号链接与权限位",
            estimatedByteCount: nil
        ))
        steps.append(ArchiveExtractionStep(
            kind: .verifySDK,
            title: "核对 SDK 版本",
            detail: "读 iPhoneOS.sdk/SDKSettings.json 的 Version/Build 登记 SDK 版本，不从文件名猜版本",
            estimatedByteCount: nil
        ))

        return ArchiveExtractionPlan(
            format: info.format,
            filter: filter,
            steps: steps,
            warnings: warnings,
            decompressedPayloadByteCount: decompressedBytes,
            slotsToFill: [.sdk, .frameworks, .swiftStandardLibrary],
            slotsStillEmpty: [.signingTools]
        )
    }

    /// 真提取：先扫描内层条目并实时上报进度，再只把命中过滤器的文件写进
    /// destination 下的临时 staging 目录；全部成功后才整体替换正式目录。
    /// 取消或失败会删除 staging，不破坏之前已经就绪的 SDK。
    /// destination 是槽位根目录，结果为 destination/iPhoneOS.sdk/...
    /// 符号链接按原目标重建（目标可能指向 SDK 外，会在报告 warnings 中计数告知）。
    public static func extract(
        url: URL,
        info: XcodeArchiveInfo,
        to destination: URL,
        filter: SDKPathFilter = .iPhoneOSSDK,
        verifySegmentChecksums: Bool = true,
        isCancelled: () -> Bool = { false },
        progress: (ArchiveExtractionProgress) -> Void = { _ in }
    ) throws -> ArchiveExtractionReport {
        let source = try makeDecodedSource(
            url: url, info: info, verifySegmentChecksums: verifySegmentChecksums
        )
        // 扫描阶段占总进度 0.65，写出阶段占 0.35。两个阶段都能实时上报，
        // 即使第一条 SDK 文件在归档后段，进度条也不会长期停在 0%。
        let scanPhaseShare = 0.65
        let scan = try scanEntries(
            source: source,
            filter: filter,
            isCancelled: isCancelled,
            onScanProgress: { update in
                progress(ArchiveExtractionProgress(
                    phase: .scanning,
                    currentPath: update.currentPath,
                    scannedEntryCount: update.scannedEntryCount,
                    processedByteCount: update.processedByteCount,
                    totalByteCount: update.totalByteCount,
                    fraction: scanPhaseShare * update.fraction
                ))
            }
        )
        guard !scan.matchedEntries.isEmpty else {
            throw XcodeArchiveError.malformed(
                context: "提取",
                detail: "内层归档里没有命中 \(filter.requiredComponent) 的条目"
                    + "（共扫描 \(scan.totalScannedCount) 条）"
            )
        }
        if isCancelled() { throw XcodeArchiveError.cancelled }

        let fileManager = FileManager.default
        let destinationRoot = destination.standardizedFileURL
        do {
            try fileManager.createDirectory(at: destinationRoot, withIntermediateDirectories: true)
        } catch {
            throw XcodeArchiveError.ioFailure("创建工具链目录失败：\(error.localizedDescription)")
        }
        let stagingRoot = destinationRoot.appendingPathComponent(
            ".pc-extract-staging-\(UUID().uuidString)", isDirectory: true
        )
        do {
            try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        } catch {
            throw XcodeArchiveError.ioFailure("创建临时提取目录失败：\(error.localizedDescription)")
        }
        var published = false
        defer {
            if !published {
                try? fileManager.removeItem(at: stagingRoot)
            }
        }

        var fileCount = 0
        var directoryCount = 0
        var symlinkCount = 0
        var extractedBytes: UInt64 = 0
        var externalSymlinkCount = 0
        var warnings: [String] = []
        let totalMatchedFileBytes = scan.matchedEntries.reduce(UInt64(0)) { sum, entry in
            sum + (entry.kind == .file ? entry.size : 0)
        }
        let totalMatchedEntries = scan.matchedEntries.count
        var processedMatchedEntries = 0

        func extractionFraction() -> Double {
            if totalMatchedFileBytes > 0 {
                let written = min(1, Double(extractedBytes) / Double(totalMatchedFileBytes))
                return scanPhaseShare + (1 - scanPhaseShare) * written
            }
            guard totalMatchedEntries > 0 else { return scanPhaseShare }
            let processed = min(1, Double(processedMatchedEntries) / Double(totalMatchedEntries))
            return scanPhaseShare + (1 - scanPhaseShare) * processed
        }

        func report(currentPath: String, processedByteCount: UInt64, totalByteCount: UInt64) {
            progress(ArchiveExtractionProgress(
                phase: .extracting,
                currentPath: currentPath,
                scannedEntryCount: scan.totalScannedCount,
                processedByteCount: processedByteCount,
                totalByteCount: totalByteCount,
                extractedFileCount: fileCount,
                extractedByteCount: extractedBytes,
                totalMatchedByteCount: totalMatchedFileBytes,
                fraction: extractionFraction()
            ))
        }

        // 目录先建，避免文件条目排在目录条目之前时父目录不存在。
        // 其余条目保持归档原顺序：解压源只缓存最近一个 segment/chunk，
        // 按路径重排会让读取来回跳，同一段被反复解压，大包提取会极慢。
        let ordered = scan.matchedEntries.filter { $0.kind == .directory }
            + scan.matchedEntries.filter { $0.kind != .directory }

        report(
            currentPath: ordered.first?.path ?? "",
            processedByteCount: 0,
            totalByteCount: totalMatchedFileBytes
        )
        for entry in ordered {
            if isCancelled() { throw XcodeArchiveError.cancelled }
            guard let relative = filter.destinationRelativePath(for: entry.path) else {
                continue
            }
            let target = stagingRoot.appendingPathComponent(relative).standardizedFileURL
            guard target.path == stagingRoot.path
                    || target.path.hasPrefix(stagingRoot.path + "/") else {
                throw XcodeArchiveError.unsafePath(entry.path)
            }

            switch entry.kind {
            case .directory:
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                directoryCount += 1
                processedMatchedEntries += 1
                report(
                    currentPath: relative,
                    processedByteCount: extractedBytes,
                    totalByteCount: totalMatchedFileBytes
                )
            case .symlink:
                guard let linkTarget = entry.linkTarget, !linkTarget.isEmpty else {
                    warnings.append("符号链接 \(entry.path) 没有目标，已跳过")
                    processedMatchedEntries += 1
                    continue
                }
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if fileManager.fileExists(atPath: target.path)
                    || (try? fileManager.destinationOfSymbolicLink(atPath: target.path)) != nil {
                    try fileManager.removeItem(at: target)
                }
                try fileManager.createSymbolicLink(
                    atPath: target.path, withDestinationPath: linkTarget
                )
                symlinkCount += 1
                processedMatchedEntries += 1
                if linkTarget.hasPrefix("/") || linkTarget.contains("../") {
                    externalSymlinkCount += 1
                }
                report(
                    currentPath: relative,
                    processedByteCount: extractedBytes,
                    totalByteCount: totalMatchedFileBytes
                )
            case .file:
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if (try? fileManager.destinationOfSymbolicLink(atPath: target.path)) != nil {
                    try fileManager.removeItem(at: target)
                }
                _ = fileManager.createFile(atPath: target.path, contents: nil)
                let handle: FileHandle
                do {
                    handle = try FileHandle(forWritingTo: target)
                } catch {
                    throw XcodeArchiveError.ioFailure(
                        "创建 \(relative) 失败：\(error.localizedDescription)"
                    )
                }
                var remaining = entry.size
                var cursor = entry.dataOffset
                do {
                    while remaining > 0 {
                        if isCancelled() {
                            try? handle.close()
                            throw XcodeArchiveError.cancelled
                        }
                        let blockSize = Int(min(UInt64(1024 * 1024), remaining))
                        let block = try source.read(
                            offset: cursor, length: blockSize, context: "提取 \(entry.path)"
                        )
                        try handle.write(contentsOf: block)
                        cursor += UInt64(blockSize)
                        remaining -= UInt64(blockSize)
                        extractedBytes += UInt64(blockSize)
                        // 大文件也按块上报进度，不让进度条停在一个文件上。
                        report(
                            currentPath: relative,
                            processedByteCount: extractedBytes,
                            totalByteCount: totalMatchedFileBytes
                        )
                    }
                    try handle.close()
                } catch {
                    try? handle.close()
                    throw error
                }
                if entry.mode != 0 {
                    try? fileManager.setAttributes(
                        [.posixPermissions: NSNumber(value: entry.mode & 0o777)],
                        ofItemAtPath: target.path
                    )
                }
                fileCount += 1
                processedMatchedEntries += 1
                report(
                    currentPath: relative,
                    processedByteCount: extractedBytes,
                    totalByteCount: totalMatchedFileBytes
                )
            case .other:
                warnings.append("跳过非常规条目 \(entry.path)")
                processedMatchedEntries += 1
            }
        }

        if isCancelled() { throw XcodeArchiveError.cancelled }

        // 全部写完并通过取消检查后才发布：先把旧的同名项移到备份目录，
        // 再把 staging 里的新项移入；中途失败或取消会回滚旧项。
        let stagedItems: [URL]
        do {
            stagedItems = try fileManager.contentsOfDirectory(
                at: stagingRoot, includingPropertiesForKeys: nil
            )
        } catch {
            throw XcodeArchiveError.ioFailure("读取临时提取目录失败：\(error.localizedDescription)")
        }
        guard !stagedItems.isEmpty else {
            throw XcodeArchiveError.malformed(context: "提取", detail: "没有写出任何文件")
        }
        let backupRoot = destinationRoot.appendingPathComponent(
            ".pc-extract-backup-\(UUID().uuidString)", isDirectory: true
        )
        var backupCreated = false
        var backedUp: [(original: URL, backup: URL)] = []
        var installed: [URL] = []
        do {
            for item in stagedItems {
                if isCancelled() { throw XcodeArchiveError.cancelled }
                let name = item.lastPathComponent
                let target = destinationRoot.appendingPathComponent(name)
                let hasExisting = fileManager.fileExists(atPath: target.path)
                    || (try? fileManager.destinationOfSymbolicLink(atPath: target.path)) != nil
                if hasExisting {
                    if !backupCreated {
                        try fileManager.createDirectory(at: backupRoot, withIntermediateDirectories: true)
                        backupCreated = true
                    }
                    let backupItem = backupRoot.appendingPathComponent(name)
                    try fileManager.moveItem(at: target, to: backupItem)
                    backedUp.append((original: target, backup: backupItem))
                }
                try fileManager.moveItem(at: item, to: target)
                installed.append(target)
            }
        } catch {
            for item in installed.reversed() {
                try? fileManager.removeItem(at: item)
            }
            for pair in backedUp.reversed() {
                try? fileManager.moveItem(at: pair.backup, to: pair.original)
            }
            if backupCreated { try? fileManager.removeItem(at: backupRoot) }
            if let archiveError = error as? XcodeArchiveError { throw archiveError }
            throw XcodeArchiveError.ioFailure("写入工具链目录失败：\(error.localizedDescription)")
        }
        if backupCreated { try? fileManager.removeItem(at: backupRoot) }
        try? fileManager.removeItem(at: stagingRoot)
        published = true

        progress(ArchiveExtractionProgress(
            phase: .verifying,
            currentPath: "核对提取结果…",
            scannedEntryCount: scan.totalScannedCount,
            processedByteCount: totalMatchedFileBytes,
            totalByteCount: totalMatchedFileBytes,
            extractedFileCount: fileCount,
            extractedByteCount: extractedBytes,
            totalMatchedByteCount: totalMatchedFileBytes,
            fraction: 1
        ))

        if externalSymlinkCount > 0 {
            warnings.append(
                "有 \(externalSymlinkCount) 个符号链接指向 SDK 外部或绝对路径，"
                    + "已按原样重建；使用时注意它们可能指向不存在的 Mac 路径"
            )
        }
        warnings.append("本次只提取 iPhoneOS.sdk（头文件、.tbd 与 SDK 元数据），不包含编译器、链接器与签名材料")

        return ArchiveExtractionReport(
            destinationPath: destinationRoot.path,
            extractedFileCount: fileCount,
            extractedDirectoryCount: directoryCount,
            extractedSymlinkCount: symlinkCount,
            extractedByteCount: extractedBytes,
            skippedCount: scan.skippedCount,
            skippedByteCount: scan.skippedByteCount,
            warnings: warnings,
            slotsFilled: [.sdk, .frameworks, .swiftStandardLibrary],
            slotsStillEmpty: [.signingTools]
        )
    }

    /// 读提取出的 SDKSettings.json，拿 SDK 版本与 build。
    /// 字段名兼容新旧：Version / CanonicalName / Build / ProductBuildVersion。
    public static func readSDKVersion(
        sdkURL: URL
    ) -> (version: String?, build: String?, canonicalName: String?) {
        let settingsURL = sdkURL.appendingPathComponent("SDKSettings.json")
        guard let data = try? Data(contentsOf: settingsURL),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            return (nil, nil, nil)
        }
        func stringValue(_ keys: [String]) -> String? {
            for key in keys {
                if let value = dictionary[key] as? String, !value.isEmpty {
                    return value
                }
            }
            return nil
        }
        // 新版 SDKSettings.json 可能把信息嵌在 DefaultProperties 里。
        var version = stringValue(["Version", "SDKVersion", "ProductVersion"])
        var build = stringValue(["Build", "ProductBuildVersion", "SDKBuild"])
        if version == nil || build == nil,
           let defaults = dictionary["DefaultProperties"] as? [String: Any] {
            if version == nil { version = defaults["SDK_VERSION"] as? String }
            if build == nil { build = defaults["SDK_BUILD"] as? String }
        }
        return (version, build, stringValue(["CanonicalName"]))
    }
}
