import Foundation
import Compression
import Security

/// Xcode 归档导入的解析逻辑：.aea 为主线（Xcode 27.3 之后只有它），
/// .xip 兼容（27.3 是最后一版 .xip）。
///
/// 能真做的：读文件头、AEA profile/auth data/证书链主体、xip 的 xar TOC
/// 目录与 pbzx 分块表扫描（只 seek 读头，不把几 GB 文件载入内存）。
/// 做不到/未实测的：AEA 真提取（iOS 上没有 archiveutil，profile 0 的
/// 分段 HMAC/签名校验与 Apple Archive 解包还没接通）、xip 的 LZMA+cpio
/// 真解包。界面必须把这条说清楚，不许拿假进度冒充提取。
enum XcodeArchiveLogic {

    enum Format: String, Equatable, Sendable {
        case aea = "AEA（Apple Encrypted Archive）"
        case xip = "XIP（xar 容器，兼容）"
        case unknown = "无法识别"
    }

    /// 按文件头魔数判格式，不看扩展名（改名/下错文件时如实报错）。
    static func detectFormat(header: Data) -> Format {
        let b = [UInt8](header.prefix(4))
        if b == [0x41, 0x45, 0x41, 0x31] { return .aea }        // "AEA1"
        if b == [0x78, 0x61, 0x72, 0x21] { return .xip }        // "xar!"
        return .unknown
    }

    /// 从文件名猜 Xcode 版本：Xcode_27.3.aea / Xcode-27.3_beta_2.xip /
    /// Xcode27.3.xip 都认。猜不到返回 nil，界面显示「未知」，不编。
    static func version(fromFilename name: String) -> String? {
        let pattern = #"(?i)xcode[ _\-]?(\d+\.\d+(?:\.\d+)?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: name, range: NSRange(name.startIndex..., in: name)),
              let range = Range(match.range(at: 1), in: name) else { return nil }
        return String(name[range])
    }

    // MARK: - AEA

    struct AEAHeader: Equatable, Sendable {
        let profile: Int
        let scryptStrength: Int
        let authDataLength: Int

        var profileName: String {
            switch profile {
            case 0: return "hkdf_sha256_hmac__none__ecdsa_p256"
            case 1: return "hkdf_sha256_aesctr_hmac__symmetric__none"
            case 2: return "hkdf_sha256_aesctr_hmac__symmetric__ecdsa_p256"
            case 3: return "hkdf_sha256_aesctr_hmac__ecdhe_p256__none"
            case 4: return "hkdf_sha256_aesctr_hmac__ecdhe_p256__ecdsa_p256"
            case 5: return "hkdf_sha256_aesctr_hmac__scrypt__none"
            default: return "未知 profile"
            }
        }
        /// profile 0 是签名不加密（Xcode 官方 .aea 就是它）；1–5 带 AES-CTR 加密。
        var isEncrypted: Bool { profile >= 1 && profile <= 5 }
        var isSigned: Bool { [0, 2, 4].contains(profile) }
    }

    /// AEA 头 12 字节：魔数 AEA1 + profile（低 24 位小端）+ scrypt 强度
    /// 1 字节 + auth data 长度（小端 u32）。其后紧跟 auth data（明文）。
    static func parseAEAHeader(_ data: Data) -> AEAHeader? {
        let b = [UInt8](data.prefix(12))
        guard b.count == 12, detectFormat(header: data) == .aea else { return nil }
        let word = UInt32(b[4]) | UInt32(b[5]) << 8
            | UInt32(b[6]) << 16 | UInt32(b[7]) << 24
        let authLen = UInt32(b[8]) | UInt32(b[9]) << 8
            | UInt32(b[10]) << 16 | UInt32(b[11]) << 24
        return AEAHeader(profile: Int(word & 0xFF_FFFF),
                         scryptStrength: Int(word >> 24),
                         authDataLength: Int(authLen))
    }

    /// auth data 里能读出的键名（如 com.apple.ias.signature.certificate-chain）。
    /// auth data 内部编码没有公开规范，这里只扫可打印的点分键名，
    /// 扫不到就返回空，不猜结构。
    static func authDataKeys(_ authData: Data) -> [String] {
        var keys: [String] = []
        var run: [UInt8] = []
        func flush() {
            if run.count >= 10, let s = String(bytes: run, encoding: .ascii),
               s.contains("."), s.contains("apple") || s.hasPrefix("com.") {
                if !keys.contains(s) { keys.append(s) }
            }
            run = []
        }
        for byte in authData {
            if (0x61...0x7A).contains(byte) || (0x41...0x5A).contains(byte)
                || (0x30...0x39).contains(byte)
                || byte == 0x2E || byte == 0x2D || byte == 0x5F {
                run.append(byte)
            } else { flush() }
        }
        flush()
        return keys
    }

    /// 扫 auth data 里的 DER 证书（SEQUENCE 0x30 0x82 长度…），
    /// 用 Security 框架验证能解析才收，返回主体摘要（如 Apple 签发者）。
    /// 只证明「文件里带着这张证书」，不等于已验证它链回 Apple 根证书。
    static func certificateSubjects(in authData: Data) -> [String] {
        let b = [UInt8](authData)
        var subjects: [String] = []
        var i = 0
        while i + 4 < b.count {
            if b[i] == 0x30, b[i + 1] == 0x82 {
                let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
                let total = len + 4
                if len > 100, i + total <= b.count,
                   let cert = SecCertificateCreateWithData(
                       nil, Data(b[i..<(i + total)]) as CFData),
                   let summary = SecCertificateCopySubjectSummary(cert) as String? {
                    if !subjects.contains(summary) { subjects.append(summary) }
                    i += total
                    continue
                }
            }
            i += 1
        }
        return subjects
    }

    /// auth data 之后一段窗口里找载荷标记：LZFSE（bvx2）/ Apple Archive
    /// （AA01）。找到只说明压缩载荷大概从哪开始，不代表能解。
    static func payloadMarker(in window: Data) -> (name: String, offset: Int)? {
        let markers: [(String, [UInt8])] = [
            ("LZFSE 压缩流（bvx2）", [0x62, 0x76, 0x78, 0x32]),
            ("Apple Archive（AA01）", [0x41, 0x41, 0x30, 0x31]),
        ]
        let b = [UInt8](window)
        var best: (String, Int)?
        for (name, magic) in markers where b.count >= magic.count {
            for i in 0...(b.count - magic.count)
            where Array(b[i..<(i + magic.count)]) == magic {
                if best == nil || i < best!.1 { best = (name, i) }
                break
            }
        }
        return best
    }

    // MARK: - XIP / xar

    struct XarHeader: Equatable, Sendable {
        let headerSize: Int
        let version: Int
        let tocCompressedLength: Int
        let tocUncompressedLength: Int
        let checksumAlgorithm: Int
    }

    /// xar 头大端：魔数 xar! + 头长 u16 + 版本 u16 + TOC 压缩/解压长 u64×2
    /// + 校验算法 u32，共 28 字节。
    static func parseXarHeader(_ data: Data) -> XarHeader? {
        let b = [UInt8](data.prefix(28))
        guard b.count == 28, detectFormat(header: data) == .xip else { return nil }
        func u16(_ o: Int) -> Int { Int(b[o]) << 8 | Int(b[o + 1]) }
        func u32(_ o: Int) -> Int {
            Int(b[o]) << 24 | Int(b[o + 1]) << 16 | Int(b[o + 2]) << 8 | Int(b[o + 3])
        }
        func u64(_ o: Int) -> Int {
            (0..<8).reduce(0) { ($0 << 8) | Int(b[o + $1]) }
        }
        return XarHeader(headerSize: u16(4), version: u16(6),
                         tocCompressedLength: u64(8),
                         tocUncompressedLength: u64(16),
                         checksumAlgorithm: u32(24))
    }

    struct XarEntry: Equatable, Identifiable, Sendable {
        let name: String
        let offset: Int      // 相对 heap 起点（TOC 之后）
        let length: Int      // heap 里存的字节数
        let size: Int        // 解开后大小
        let encoding: String
        var id: String { name }
    }

    /// TOC 是 zlib 压缩的 XML。剥掉 2 字节 zlib 头后 raw DEFLATE 解压
    /// （Compression 框架的 COMPRESSION_ZLIB 是 raw deflate）。
    static func inflateTOC(_ compressed: Data, expectedSize: Int) -> Data? {
        guard compressed.count > 6, expectedSize > 0,
              expectedSize < 256 * 1024 * 1024 else { return nil }
        let raw = compressed.dropFirst(2).dropLast(4)  // 去 zlib 头与 Adler-32
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { dst in
            raw.withUnsafeBytes { src in
                guard let d = dst.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let s = src.baseAddress?.assumingMemoryBound(to: UInt8.self)
                else { return 0 }
                return compression_decode_buffer(d, expectedSize, s, raw.count,
                                                 nil, COMPRESSION_ZLIB)
            }
        }
        return written == expectedSize ? output : nil
    }

    /// 从 TOC XML 里抽顶层 file 条目（.xip 里主要是 Content / Metadata）。
    static func parseXarEntries(tocXML: String) -> [XarEntry] {
        var entries: [XarEntry] = []
        let blocks = tocXML.components(separatedBy: "<file")
        for block in blocks.dropFirst() {
            func tag(_ name: String) -> String? {
                guard let start = block.range(of: "<\(name)>"),
                      let end = block.range(of: "</\(name)>",
                                            range: start.upperBound..<block.endIndex)
                else { return nil }
                return String(block[start.upperBound..<end.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let name = tag("name"), !name.isEmpty else { continue }
            let encoding: String = {
                if let r = block.range(of: "encoding style=\""),
                   let end = block.range(of: "\"", range: r.upperBound..<block.endIndex) {
                    return String(block[r.upperBound..<end.lowerBound])
                }
                return ""
            }()
            entries.append(XarEntry(
                name: name,
                offset: Int(tag("offset") ?? "") ?? 0,
                length: Int(tag("length") ?? "") ?? 0,
                size: Int(tag("size") ?? "") ?? 0,
                encoding: encoding))
        }
        return entries
    }

    /// 提取后 SDK 在 Xcode.app 里的相对路径（规划展示用；
    /// 真文件里有没有，要等真解包后核对，不能当已确认）。
    static let expectedSDKPaths = [
        "Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk",
        "Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk",
        "Contents/Developer/Platforms/WatchOS.platform/Developer/SDKs/WatchOS.sdk",
        "Contents/Developer/Platforms/AppleTVOS.platform/Developer/SDKs/AppleTVOS.sdk",
        "Contents/Developer/Platforms/XROS.platform/Developer/SDKs/XROS.sdk",
    ]
}

// MARK: - 扫描（只读头与目录，带真实进度）

struct XcodeArchiveReport: Sendable {
    var fileName: String
    var fileSize: Int64
    var format: XcodeArchiveLogic.Format
    var version: String?
    // AEA
    var aeaHeader: XcodeArchiveLogic.AEAHeader?
    var authKeys: [String] = []
    var certificateSubjects: [String] = []
    var payloadMarker: String?
    // XIP
    var xarHeader: XcodeArchiveLogic.XarHeader?
    var xarEntries: [XcodeArchiveLogic.XarEntry] = []
    var pbzxChunkCount: Int?
    var pbzxDecompressedTotal: Int64?
    var notes: [String] = []
}

enum XcodeArchiveScanner {
    /// progress: (0...1, 阶段文案)。全程 seek 读小块，几 GB 文件也不整读。
    static func scan(url: URL,
                     progress: @escaping @Sendable (Double, String) -> Void)
        async throws -> XcodeArchiveReport {
        try await Task.detached(priority: .userInitiated) {
            try scanSync(url: url, progress: progress)
        }.value
    }

    private static func scanSync(url: URL,
                                 progress: (Double, String) -> Void)
        throws -> XcodeArchiveReport {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = (try? FileManager.default.attributesOfItem(
            atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        var report = XcodeArchiveReport(
            fileName: url.lastPathComponent, fileSize: size,
            format: .unknown,
            version: XcodeArchiveLogic.version(fromFilename: url.lastPathComponent))

        progress(0.05, "读取文件头…")
        let head = try read(handle, at: 0, count: 28)
        report.format = XcodeArchiveLogic.detectFormat(header: head)
        switch report.format {
        case .aea: try scanAEA(handle, size: size, report: &report, progress: progress)
        case .xip: try scanXIP(handle, size: size, report: &report, progress: progress)
        case .unknown:
            report.notes.append("文件头既不是 AEA1 也不是 xar!，可能下错了文件（比如下到了网页），或文件已损坏。")
        }
        progress(1, "扫描完成")
        return report
    }

    private static func read(_ handle: FileHandle, at offset: UInt64,
                             count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: count) ?? Data()
    }

    private static func scanAEA(_ handle: FileHandle, size: Int64,
                                report: inout XcodeArchiveReport,
                                progress: (Double, String) -> Void) throws {
        progress(0.2, "解析 AEA 文件头…")
        let head = try read(handle, at: 0, count: 12)
        guard let header = XcodeArchiveLogic.parseAEAHeader(head) else {
            report.notes.append("AEA 文件头解析失败，文件可能不完整。")
            return
        }
        report.aeaHeader = header
        if header.isEncrypted {
            report.notes.append("这个 .aea 是加密 profile（\(header.profile)），不是 Xcode 官方那种签名不加密的 profile 0，需要密钥/密码才能读。")
        }
        // auth data 明文存放在头后，封顶读 1 MB 防损坏文件声明天文数字
        progress(0.45, "读取签名信息（auth data）…")
        let authLen = min(header.authDataLength, 1_048_576)
        if authLen > 0, 12 + authLen <= size {
            let auth = try read(handle, at: 12, count: authLen)
            report.authKeys = XcodeArchiveLogic.authDataKeys(auth)
            report.certificateSubjects =
                XcodeArchiveLogic.certificateSubjects(in: auth)
            if report.certificateSubjects.isEmpty {
                report.notes.append("auth data 里没扫到可解析的证书，签名主体未知（未实测真 Xcode .aea 时以真文件为准）。")
            }
        } else if header.authDataLength > 0 {
            report.notes.append("auth data 声明长度 \(header.authDataLength) 超出文件大小，文件可能不完整。")
        }
        progress(0.75, "定位压缩载荷…")
        let windowStart = UInt64(12 + header.authDataLength)
        if windowStart < UInt64(max(size, 0)) {
            let window = try read(handle, at: windowStart, count: 262_144)
            if let marker = XcodeArchiveLogic.payloadMarker(in: window) {
                report.payloadMarker =
                    "\(marker.name)，约在文件偏移 \(windowStart + UInt64(marker.offset)) 处"
            } else {
                report.notes.append("auth data 后 256 KB 内没找到 LZFSE/Apple Archive 标记（分段头与签名区在前面属正常，未实测真文件）。")
            }
        }
    }

    private static func scanXIP(_ handle: FileHandle, size: Int64,
                                report: inout XcodeArchiveReport,
                                progress: (Double, String) -> Void) throws {
        progress(0.2, "解析 xar 文件头…")
        let head = try read(handle, at: 0, count: 28)
        guard let header = XcodeArchiveLogic.parseXarHeader(head) else {
            report.notes.append("xar 文件头解析失败，文件可能不完整。")
            return
        }
        report.xarHeader = header
        let tocStart = UInt64(max(header.headerSize, 28))
        guard header.tocCompressedLength > 0,
              header.tocCompressedLength < 64 * 1024 * 1024,
              tocStart + UInt64(header.tocCompressedLength) <= UInt64(max(size, 0))
        else {
            report.notes.append("TOC 长度声明异常（\(header.tocCompressedLength)），停止解析。")
            return
        }
        progress(0.45, "解压目录（TOC）…")
        let tocData = try read(handle, at: tocStart,
                               count: header.tocCompressedLength)
        guard let xmlData = XcodeArchiveLogic.inflateTOC(
                tocData, expectedSize: header.tocUncompressedLength),
              let xml = String(data: xmlData, encoding: .utf8) else {
            report.notes.append("TOC 解压失败，文件可能损坏或格式与预期不同。")
            return
        }
        report.xarEntries = XcodeArchiveLogic.parseXarEntries(tocXML: xml)
        let heapStart = tocStart + UInt64(header.tocCompressedLength)

        // Content 是 pbzx 流：魔数 + 分块大小，其后每块
        // [解压大小 u64 大端][压缩大小 u64 大端][数据]。只跳读分块表，
        // 不解压，进度按已扫字节/文件大小算，是真进度。
        guard let content = report.xarEntries.first(where: { $0.name == "Content" })
        else {
            report.notes.append("TOC 里没有 Content 条目，不像 Xcode .xip。")
            return
        }
        progress(0.6, "扫描 pbzx 分块表…")
        var offset = heapStart + UInt64(content.offset)
        let contentEnd = offset + UInt64(content.length)
        let pbzxHead = try read(handle, at: offset, count: 12)
        guard pbzxHead.count == 12,
              [UInt8](pbzxHead.prefix(4)) == [0x70, 0x62, 0x7A, 0x78] else {
            report.notes.append("Content 不是 pbzx 流，无法继续列分块。")
            return
        }
        offset += 12
        var chunks = 0
        var decompressedTotal: Int64 = 0
        while offset + 16 <= contentEnd, chunks < 100_000 {
            let chunkHead = try read(handle, at: offset, count: 16)
            guard chunkHead.count == 16 else { break }
            let b = [UInt8](chunkHead)
            func u64(_ o: Int) -> UInt64 {
                (0..<8).reduce(UInt64(0)) { ($0 << 8) | UInt64(b[o + $1]) }
            }
            let decompressed = u64(0)
            let compressed = u64(8)
            // 合理性护栏：分块大小离谱就停，如实说明而不是读飞
            guard decompressed <= 1 << 30, compressed <= 1 << 30,
                  offset + 16 + compressed <= contentEnd else {
                report.notes.append("第 \(chunks + 1) 个 pbzx 分块大小异常，停止扫描（已扫 \(chunks) 块）。")
                break
            }
            chunks += 1
            decompressedTotal += Int64(decompressed)
            offset += 16 + compressed
            if chunks % 16 == 0, size > 0 {
                progress(0.6 + 0.35 * Double(offset) / Double(size),
                         "扫描 pbzx 分块表…已扫 \(chunks) 块")
            }
        }
        report.pbzxChunkCount = chunks
        report.pbzxDecompressedTotal = decompressedTotal
    }
}

// MARK: - Swift 本地基础检查（不是编译，只查括号/字符串闭合）

enum SwiftBasicCheck {
    struct Issue: Equatable, Identifiable {
        let line: Int
        let message: String
        var id: String { "\(line)-\(message)" }
    }

    /// 跳过 // 与 /* */ 注释、单行/多行字符串后查 () {} [] 配平。
    /// 查不出类型错误、未定义符号等真编译问题，界面必须标明。
    static func check(_ source: String) -> [Issue] {
        var issues: [Issue] = []
        var stack: [(Character, Int)] = []
        let chars = Array(source)
        var i = 0
        var line = 1
        let pairs: [Character: Character] = [")": "(", "}": "{", "]": "["]
        while i < chars.count {
            let c = chars[i]
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            if c == "\n" { line += 1; i += 1; continue }
            if c == "/", next == "/" {
                while i < chars.count, chars[i] != "\n" { i += 1 }
                continue
            }
            if c == "/", next == "*" {
                var depth = 1
                i += 2
                while i < chars.count, depth > 0 {
                    if chars[i] == "\n" { line += 1 }
                    if chars[i] == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                        depth += 1; i += 2
                    } else if chars[i] == "*", i + 1 < chars.count, chars[i + 1] == "/" {
                        depth -= 1; i += 2
                    } else { i += 1 }
                }
                if depth > 0 {
                    issues.append(Issue(line: line, message: "块注释 /* 没有闭合"))
                }
                continue
            }
            if c == "\"" {
                // 多行字符串 """…"""
                if next == "\"", i + 2 < chars.count, chars[i + 2] == "\"" {
                    let startLine = line
                    i += 3
                    var closed = false
                    while i < chars.count {
                        if chars[i] == "\n" { line += 1 }
                        if chars[i] == "\"", i + 2 < chars.count,
                           chars[i + 1] == "\"", chars[i + 2] == "\"" {
                            closed = true; i += 3; break
                        }
                        i += 1
                    }
                    if !closed {
                        issues.append(Issue(line: startLine,
                                            message: "多行字符串没有闭合"))
                    }
                    continue
                }
                let startLine = line
                i += 1
                var closed = false
                while i < chars.count {
                    if chars[i] == "\\" { i += 2; continue }
                    if chars[i] == "\"" { closed = true; i += 1; break }
                    if chars[i] == "\n" { break }
                    i += 1
                }
                if !closed {
                    issues.append(Issue(line: startLine,
                                        message: "字符串没有闭合"))
                }
                continue
            }
            if "({[".contains(c) {
                stack.append((c, line))
            } else if let open = pairs[c] {
                if let top = stack.last, top.0 == open {
                    stack.removeLast()
                } else {
                    issues.append(Issue(line: line,
                                        message: "多余的 \(c)，没有对应的 \(open)"))
                }
            }
            i += 1
        }
        for (c, openLine) in stack {
            issues.append(Issue(line: openLine, message: "\(c) 没有闭合"))
        }
        return issues.sorted { $0.line < $1.line }
    }
}
