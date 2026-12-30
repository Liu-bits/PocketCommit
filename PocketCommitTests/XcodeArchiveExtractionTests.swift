import XCTest
import CryptoKit
import Compression
import Foundation
@testable import PocketCommit

/// 提取核心回归测试（从 MiniXcode main 95b1ad6 搬入并适配 PocketCommit）：用构造的 .aea/.xip 样本覆盖
/// - 大 segment / 多 segment 的 SHA-256 校验和耗时（旧 O(n²) 退化根因）
/// - 条目在归档后段（前面有大量非 SDK 数据）
/// - 扫描阶段与写出阶段都上报真实进度（阶段、条目数、字节、路径、百分比）
/// - 取消提取会停止、清理临时文件并保留原有工具链
/// - 损坏/截断归档给出真实错误且不留半成品
final class XcodeArchiveExtractionTests: XCTestCase {

    private let sdkPath =
        "Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
    private let sdkSettingsJSON =
        "{\"Version\":\"99.0\",\"Build\":\"99A000\",\"CanonicalName\":\"iphoneos99.0\"}"
    private let stdioHeader = "#include <stdio.h>\n// synthetic iphoneos sdk header\n"
    private let swiftTBD = "targets: [arm64-apple-ios]\n"
    private let lateHeader = "// late sdk entry after large non-sdk data\n"

    // MARK: - 测试夹具

    private final class TestFlag {
        var value = false
    }

    private func makePatternData(count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for index in 0..<count {
                base[index] = UInt8((index &* 31 &+ 7) & 0xFF)
            }
        }
        return data
    }

    private func le16(_ value: UInt16) -> Data {
        Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)])
    }

    private func le32(_ value: UInt32) -> Data {
        Data([
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF),
        ])
    }

    private func le64(_ value: UInt64) -> Data {
        var data = Data()
        for shift in stride(from: 0, through: 56, by: 8) {
            data.append(UInt8((value >> UInt64(shift)) & 0xFF))
        }
        return data
    }

    private func be16(_ value: UInt16) -> Data {
        Data([UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }

    private func be32(_ value: UInt32) -> Data {
        Data([
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ])
    }

    private func be64(_ value: UInt64) -> Data {
        var data = Data()
        for shift in stride(from: 56, through: 0, by: -8) {
            data.append(UInt8((value >> UInt64(shift)) & 0xFF))
        }
        return data
    }

    private func writeLE32(_ value: UInt32, at offset: Int, in data: inout Data) {
        data.replaceSubrange(offset..<(offset + 4), with: le32(value))
    }

    private func writeLE64(_ value: UInt64, at offset: Int, in data: inout Data) {
        data.replaceSubrange(offset..<(offset + 8), with: le64(value))
    }

    private func sha256Data(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PocketCommitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func assertNoTemporaryExtractionDirectories(
        in root: URL,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        XCTAssertFalse(
            names.contains { $0.hasPrefix(".pc-extract-staging-") },
            "提取结束后不应残留 staging 目录", file: file, line: line
        )
        XCTAssertFalse(
            names.contains { $0.hasPrefix(".pc-extract-backup-") },
            "提取结束后不应残留 backup 目录", file: file, line: line
        )
    }

    // MARK: - AA01 / AEA 构造

    private func makeAAEntry(
        path: String,
        type: Character,
        mode: UInt32 = 0o644,
        data: Data = Data(),
        linkTarget: String? = nil
    ) -> Data {
        var fields = Data()
        func appendField(_ key: String, _ typeChar: Character, _ payload: [UInt8]) {
            fields.append(contentsOf: Array(key.utf8))
            let scalar = typeChar.unicodeScalars.first?.value ?? 0
            fields.append(UInt8(scalar & 0xFF))
            fields.append(contentsOf: payload)
        }

        let pathBytes = Array(path.utf8)
        appendField(
            "PAT", "P",
            [UInt8(pathBytes.count & 0xFF), UInt8((pathBytes.count >> 8) & 0xFF)] + pathBytes
        )
        let typeScalar = type.unicodeScalars.first?.value ?? 0
        appendField("TYP", "1", [UInt8(typeScalar & 0xFF)])
        appendField("MOD", "4", [
            UInt8(mode & 0xFF),
            UInt8((mode >> 8) & 0xFF),
            UInt8((mode >> 16) & 0xFF),
            UInt8((mode >> 24) & 0xFF),
        ])
        if let linkTarget {
            let targetBytes = Array(linkTarget.utf8)
            appendField(
                "LNK", "P",
                [UInt8(targetBytes.count & 0xFF), UInt8((targetBytes.count >> 8) & 0xFF)] + targetBytes
            )
        }
        if type == "F" {
            let size = UInt32(data.count)
            appendField("DAT", "B", [
                UInt8(size & 0xFF),
                UInt8((size >> 8) & 0xFF),
                UInt8((size >> 16) & 0xFF),
                UInt8((size >> 24) & 0xFF),
            ])
        }
        let headerSize = UInt16(6 + fields.count)
        var out = Data("AA01".utf8)
        out.append(le16(headerSize))
        out.append(fields)
        out.append(data)
        return out
    }

    /// 默认 3.5 MB 非 SDK 文件在前，SDK 文件分布在中间和最后（归档后段）。
    /// bigFileSize 可缩小以配合内嵌 XZ 夹具测试。
    private func makeSyntheticAAPayload(bigFileSize: Int = 3_500_000) -> Data {
        var payload = Data()
        payload.append(makeAAEntry(
            path: "Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/Resources/big.bin",
            type: "F",
            data: makePatternData(count: bigFileSize)
        ))
        payload.append(makeAAEntry(
            path: "Xcode.app/Contents/Developer/Applications/Xcode.app/Contents/Info.plist",
            type: "F",
            data: Data("not an sdk entry".utf8)
        ))
        payload.append(makeAAEntry(path: sdkPath, type: "D", mode: 0o755))
        payload.append(makeAAEntry(
            path: sdkPath + "/SDKSettings.json",
            type: "F",
            data: Data(sdkSettingsJSON.utf8)
        ))
        payload.append(makeAAEntry(path: sdkPath + "/usr/include", type: "D", mode: 0o755))
        payload.append(makeAAEntry(
            path: sdkPath + "/usr/include/stdio.h",
            type: "F",
            data: Data(stdioHeader.utf8)
        ))
        payload.append(makeAAEntry(
            path: sdkPath + "/System/Library/Frameworks",
            type: "D",
            mode: 0o755
        ))
        payload.append(makeAAEntry(
            path: sdkPath + "/System/Library/Frameworks/UIKit.framework",
            type: "D",
            mode: 0o755
        ))
        payload.append(makeAAEntry(path: sdkPath + "/usr/lib/swift", type: "D", mode: 0o755))
        payload.append(makeAAEntry(
            path: sdkPath + "/usr/lib/swift/libswiftCore.tbd",
            type: "F",
            data: Data(swiftTBD.utf8)
        ))
        payload.append(makeAAEntry(
            path: "Xcode.app/Contents/SharedFrameworks/DTDeviceKit.framework/DTDeviceKit",
            type: "F",
            data: Data(repeating: 0x11, count: 1024)
        ))
        payload.append(makeAAEntry(
            path: sdkPath + "/usr/include/late.h",
            type: "F",
            data: Data(lateHeader.utf8)
        ))
        return payload
    }

    private func makeAEAContainer(
        innerPayload: Data,
        segmentSize: UInt32 = 1_048_576,
        checksumMode: UInt8 = 2,
        corruptPayloadByte: Bool = false,
        compression: Character = "-",
        transform: ((Data) -> Data)? = nil
    ) -> Data {
        var segments: [Data] = []
        let strideSize = Int(segmentSize)
        var cursor = 0
        while cursor < innerPayload.count {
            let end = min(cursor + strideSize, innerPayload.count)
            segments.append(Data(innerPayload[cursor..<end]))
            cursor = end
        }
        let storedSegments: [Data] = segments.enumerated().map { index, original in
            var stored = transform?(original) ?? original
            if corruptPayloadByte, index == segments.count - 1, !stored.isEmpty {
                let last = stored.count - 1
                stored[last] = stored[last] ^ 0xFF
            }
            return stored
        }
        let totalStored = storedSegments.reduce(0) { $0 + $1.count }
        let checksumLength = checksumMode == 2 ? 32 : (checksumMode == 1 ? 8 : 0)
        let entrySize = 8 + checksumLength
        let perCluster = max(4, segments.count)
        // 绝对偏移：12 字节固定头 + authDataSize(0) + 0xE0 = 0xEC。
        let rootOffset = 0xEC
        let clusterHeaderOffset = 0x13C
        let payloadOffset = clusterHeaderOffset + perCluster * entrySize + 32 + perCluster * 32
        var file = Data(count: payloadOffset)
        file.replaceSubrange(0..<4, with: Data("AEA1".utf8))
        writeLE64(UInt64(innerPayload.count), at: rootOffset, in: &file)
        writeLE64(UInt64(payloadOffset + totalStored), at: rootOffset + 8, in: &file)
        writeLE32(segmentSize, at: rootOffset + 16, in: &file)
        writeLE32(UInt32(perCluster), at: rootOffset + 20, in: &file)
        file[rootOffset + 24] = UInt8(truncatingIfNeeded: compression.unicodeScalars.first?.value ?? 0)
        file[rootOffset + 25] = checksumMode

        for (index, originalSegment) in segments.enumerated() {
            let stored = storedSegments[index]
            let entryOffset = clusterHeaderOffset + index * entrySize
            writeLE32(UInt32(originalSegment.count), at: entryOffset, in: &file)
            writeLE32(UInt32(stored.count), at: entryOffset + 4, in: &file)
            if checksumLength > 0 {
                let checksum = sha256Data(originalSegment)
                file.replaceSubrange(
                    (entryOffset + 8)..<(entryOffset + 8 + checksumLength),
                    with: Data(checksum.prefix(checksumLength))
                )
            }
            file.append(stored)
        }
        return file
    }

    /// 测试用 Compression 编码（LZFSE/zlib）；压不动时返回原始字节，
    /// 由 AEA 格式约定原样存放，保证夹具始终合法。
    private func compressedForTest(_ data: Data, algorithm: compression_algorithm) -> Data {
        let capacity = data.count * 2 + 65_536
        let destination = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { destination.deallocate() }
        let scratchSize = compression_encode_scratch_buffer_size(algorithm)
        let scratch = UnsafeMutableRawPointer.allocate(byteCount: max(scratchSize, 1), alignment: 1)
        defer { scratch.deallocate() }
        let written = data.withUnsafeBytes { raw -> Int in
            guard let source = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(
                destination, capacity, source, data.count, scratch, algorithm
            )
        }
        XCTAssertGreaterThan(written, 0, "Compression 编码失败")
        guard written > 0, written < data.count else { return data }
        return Data(bytes: UnsafeRawPointer(destination), count: written)
    }

    /// AEA 'z' segment 为 zlib 流（2 字节头 + raw deflate + Adler-32）；
    /// Compression 的 COMPRESSION_ZLIB 只输出 raw deflate，这里补 zlib 外壳。
    private func zlibWrappedForTest(_ data: Data) -> Data {
        let raw = compressedForTest(data, algorithm: COMPRESSION_ZLIB)
        guard raw.count < data.count else { return data }
        var s1: UInt32 = 1
        var s2: UInt32 = 0
        for byte in data {
            s1 = (s1 + UInt32(byte)) % 65_521
            s2 = (s2 + s1) % 65_521
        }
        var wrapped = Data([0x78, 0x9C])
        wrapped.append(raw)
        wrapped.append(be32((s2 << 16) | s1))
        return wrapped.count < data.count ? wrapped : data
    }

    // MARK: - CPIO / pbzx / xar 构造

    private struct CPIOEntrySpec {
        var path: String
        var mode: UInt32
        var data: Data
    }

    private func octal(_ value: UInt64, width: Int) -> String {
        let text = String(value, radix: 8)
        let padding = max(0, width - text.count)
        return String(repeating: "0", count: padding) + text
    }

    private func makeCPIOEntry(name: String, mode: UInt32, data: Data) -> Data {
        let nameBytes = Array(name.utf8) + [0]
        var out = Data()
        out.append(Data("070707".utf8))
        out.append(Data(octal(0, width: 6).utf8))                      // dev
        out.append(Data(octal(1, width: 6).utf8))                      // ino
        out.append(Data(octal(UInt64(mode), width: 6).utf8))           // mode
        out.append(Data(octal(0, width: 6).utf8))                      // uid
        out.append(Data(octal(0, width: 6).utf8))                      // gid
        out.append(Data(octal(1, width: 6).utf8))                      // nlink
        out.append(Data(octal(0, width: 6).utf8))                      // rdev
        out.append(Data(octal(0, width: 11).utf8))                     // mtime
        out.append(Data(octal(UInt64(nameBytes.count), width: 6).utf8)) // namesize
        out.append(Data(octal(UInt64(data.count), width: 11).utf8))    // filesize
        out.append(contentsOf: nameBytes)
        out.append(data)
        return out
    }

    private func makeCPIOArchive(entries: [CPIOEntrySpec]) -> Data {
        var out = Data()
        for entry in entries {
            out.append(makeCPIOEntry(name: entry.path, mode: entry.mode, data: entry.data))
        }
        out.append(makeCPIOEntry(name: "TRAILER!!!", mode: 0, data: Data()))
        return out
    }

    private let xipContentLength = 400_000
    /// 对固定 400000 字节 Content 的 xar TOC XML 做 zlib 压缩（含 0x78 头）。
    private let xipTOCCompressedBase64 = "eNo9jjEOwjAMRXdOEWUvLhIDg+sOSJwADhClbomUJlVjoZbT04SCF/9nfckP22X06sVzcjE0+nSsteJgY+fC0OjH/VZddEsHXMxMKNES9s6zct3W1YTBjEzXGISDIBRCWSem3EIoETsjhjD2fWKhGmFP6DkM8qRznQdhR0zuzf9jAfwZqSSr50abafLOGtmcIVphqZLMbEYNhPB9B9lgW8UZsv4H0ZlO1A=="
    private let xipTOCUncompressedLength = 235

    private func makeXIPContainer(cpio: Data) -> Data {
        let chunkSize = 32_768
        var pbzxStream = Data("pbzx".utf8)
        pbzxStream.append(be64(UInt64(chunkSize)))
        var offset = 0
        while offset < cpio.count {
            let end = min(offset + chunkSize, cpio.count)
            let chunk = Data(cpio[offset..<end])
            pbzxStream.append(be64(UInt64(chunk.count)))
            pbzxStream.append(be64(UInt64(chunk.count)))
            pbzxStream.append(chunk)
            offset = end
        }
        precondition(pbzxStream.count <= xipContentLength, "test pbzx payload too large")
        pbzxStream.append(Data(count: xipContentLength - pbzxStream.count))

        let tocCompressed = Data(base64Encoded: xipTOCCompressedBase64)!
        var file = Data()
        file.append(Data("xar!".utf8))
        file.append(be16(28))
        file.append(be16(1))
        file.append(be64(UInt64(tocCompressed.count)))
        file.append(be64(UInt64(xipTOCUncompressedLength)))
        file.append(be32(0))
        file.append(tocCompressed)
        file.append(pbzxStream)
        return file
    }

    private func makeSyntheticXIP() -> (data: Data, cpioPayloadLength: UInt64) {
        let entries: [CPIOEntrySpec] = [
            CPIOEntrySpec(
                path: "Xcode.app/Contents/Developer/Applications/Simulator.app/big.bin",
                mode: 0o100644,
                data: makePatternData(count: 200_000)
            ),
            CPIOEntrySpec(
                path: sdkPath + "/SDKSettings.json",
                mode: 0o100644,
                data: Data(sdkSettingsJSON.utf8)
            ),
            CPIOEntrySpec(
                path: sdkPath + "/usr/include/stdio.h",
                mode: 0o100644,
                data: Data(stdioHeader.utf8)
            ),
            CPIOEntrySpec(
                path: sdkPath + "/usr/lib/swift/libswiftCore.tbd",
                mode: 0o100644,
                data: Data(swiftTBD.utf8)
            ),
            CPIOEntrySpec(
                path: sdkPath + "/System/Library/Frameworks/UIKit.framework/Info.plist",
                mode: 0o100644,
                data: Data("synthetic framework plist".utf8)
            ),
            CPIOEntrySpec(
                path: "Xcode.app/Contents/SharedFrameworks/DTDeviceKit.framework/DTDeviceKit",
                mode: 0o100644,
                data: Data(repeating: 0x22, count: 1024)
            ),
            CPIOEntrySpec(
                path: sdkPath + "/usr/include/late.h",
                mode: 0o100644,
                data: Data(lateHeader.utf8)
            ),
        ]
        let cpio = makeCPIOArchive(entries: entries)
        return (makeXIPContainer(cpio: cpio), UInt64(cpio.count))
    }

    private func makeXIPContainerXZ(
        cpioLength: Int,
        xzData: Data,
        blockSize: UInt64 = 1_048_576
    ) -> Data {
        var pbzxStream = Data("pbzx".utf8)
        pbzxStream.append(be64(blockSize))
        pbzxStream.append(be64(UInt64(cpioLength)))
        pbzxStream.append(be64(UInt64(xzData.count)))
        pbzxStream.append(xzData)
        precondition(pbzxStream.count <= xipContentLength, "test pbzx xz payload too large")
        pbzxStream.append(Data(count: xipContentLength - pbzxStream.count))

        let tocCompressed = Data(base64Encoded: xipTOCCompressedBase64)!
        var file = Data()
        file.append(Data("xar!".utf8))
        file.append(be16(28))
        file.append(be16(1))
        file.append(be64(UInt64(tocCompressed.count)))
        file.append(be64(UInt64(xipTOCUncompressedLength)))
        file.append(be32(0))
        file.append(tocCompressed)
        file.append(pbzxStream)
        return file
    }

    private func assertMonotonic(
        _ progresses: [ArchiveExtractionProgress],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for (previous, next) in zip(progresses, progresses.dropFirst()) {
            XCTAssertGreaterThanOrEqual(
                next.fraction, previous.fraction - 1e-12,
                "进度不应回退：\(previous.phase) \(previous.fraction) -> \(next.phase) \(next.fraction)",
                file: file, line: line
            )
        }
    }

    // MARK: - SHA-256

    func testArchiveSHA256MatchesCryptoKitAndLargeSegmentIsFast() {
        XCTAssertEqual(
            ArchiveSHA256.hexDigest(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            ArchiveSHA256.hexDigest(of: Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        var streamed = ArchiveSHA256()
        streamed.update(Data("a".utf8))
        streamed.update(Data("bc".utf8))
        XCTAssertEqual(
            streamed.finalize().map { String(format: "%02x", $0) }.joined(),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        let chunkedInput = makePatternData(count: 200_003)
        var chunked = ArchiveSHA256()
        var offset = 0
        while offset < chunkedInput.count {
            let end = min(offset + 4096, chunkedInput.count)
            chunked.update(Data(chunkedInput[offset..<end]))
            offset = end
        }
        XCTAssertEqual(
            chunked.finalize().map { String(format: "%02x", $0) }.joined(),
            sha256Hex(chunkedInput)
        )

        // Xcode .aea 默认 segment 是 1 MiB；放大到 8 MiB 暴露旧实现的 O(n²) 退化。
        let large = makePatternData(count: 8 * 1024 * 1024)
        let expected = sha256Hex(large)
        let started = Date()
        let actual = ArchiveSHA256.hexDigest(of: large)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(actual, expected)
        XCTAssertLessThan(
            elapsed, 30.0,
            "8 MiB segment 的 SHA-256 应为线性时间；旧实现逐块 removeFirst 会搬移数百 GB 内存"
        )
    }

    // MARK: - AEA 提取

    func testExtractAEAReportsScanProgressAndExtractsLateSDKEntries() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let payload = makeSyntheticAAPayload()
        let container = makeAEAContainer(innerPayload: payload, segmentSize: 1_048_576)
        let archiveURL = directory.appendingPathComponent("Xcode.aea")
        try container.write(to: archiveURL)

        let info = try XcodeArchive.inspect(url: archiveURL)
        XCTAssertEqual(info.format, .aea)
        XCTAssertEqual(info.aea?.segments.count, 4)
        XCTAssertEqual(info.aea?.rootHeader?.rawSize, UInt64(payload.count))

        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)
        // 预置旧 SDK，验证成功后整体替换并清掉旧文件。
        let oldSDK = destination.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
        try FileManager.default.createDirectory(at: oldSDK, withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: oldSDK.appendingPathComponent("stale.txt"))

        var progresses: [ArchiveExtractionProgress] = []
        let report = try XcodeArchive.extract(
            url: archiveURL,
            info: info,
            to: destination,
            progress: { progresses.append($0) }
        )

        let expectedSDKBytes = UInt64(
            sdkSettingsJSON.utf8.count + stdioHeader.utf8.count
                + swiftTBD.utf8.count + lateHeader.utf8.count
        )
        XCTAssertEqual(report.extractedFileCount, 4)
        XCTAssertEqual(report.extractedDirectoryCount, 5)
        XCTAssertEqual(report.extractedSymlinkCount, 0)
        XCTAssertEqual(report.extractedByteCount, expectedSDKBytes)
        XCTAssertEqual(report.skippedCount, 3)

        let sdkRoot = destination.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldSDK.appendingPathComponent("stale.txt").path))
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("SDKSettings.json")),
            Data(sdkSettingsJSON.utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/stdio.h")),
            Data(stdioHeader.utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/late.h")),
            Data(lateHeader.utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/lib/swift/libswiftCore.tbd")),
            Data(swiftTBD.utf8)
        )
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: sdkRoot.appendingPathComponent("System/Library/Frameworks/UIKit.framework").path,
            isDirectory: &isDirectory
        ))
        XCTAssertTrue(isDirectory.boolValue)
        // 非 SDK 的大文件不落盘。
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("Xcode.app").path))
        XCTAssertNil(try? Data(contentsOf: destination.appendingPathComponent("big.bin")))
        assertNoTemporaryExtractionDirectories(in: destination)

        let sdkVersion = XcodeArchive.readSDKVersion(sdkURL: sdkRoot)
        XCTAssertEqual(sdkVersion.version, "99.0")
        XCTAssertEqual(sdkVersion.build, "99A000")

        let scanning = progresses.filter { $0.phase == .scanning }
        let extracting = progresses.filter { $0.phase == .extracting }
        XCTAssertGreaterThanOrEqual(scanning.count, 2)
        XCTAssertTrue(scanning.allSatisfy {
            $0.totalByteCount == UInt64(payload.count) && $0.processedByteCount <= $0.totalByteCount
        })
        XCTAssertTrue(scanning.contains {
            $0.fraction > 0 && $0.fraction < 0.65
                && $0.scannedEntryCount > 0 && !$0.currentPath.isEmpty
        })
        XCTAssertEqual(scanning.last?.scannedEntryCount, 12)
        XCTAssertEqual(scanning.last?.fraction ?? 0, 0.65, accuracy: 0.0001)

        XCTAssertFalse(extracting.isEmpty)
        XCTAssertTrue(extracting.allSatisfy {
            $0.totalByteCount == expectedSDKBytes && $0.processedByteCount <= $0.totalByteCount
        })
        XCTAssertTrue(extracting.contains { $0.processedByteCount > 0 })
        XCTAssertTrue(extracting.contains { $0.currentPath.hasSuffix("late.h") })
        XCTAssertEqual(extracting.last?.fraction ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(progresses.last?.phase, .verifying)
        XCTAssertEqual(progresses.last?.fraction ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertTrue(progresses.last?.currentPath.isEmpty == false)
        assertMonotonic(progresses)
    }

    func testExtractAEAWithSingleLargeSegmentReportsProgressAndExtracts() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let payload = makeSyntheticAAPayload()
        // 8 MiB segment：整包只有 1 个约 3.5 MB 的大 segment。
        let container = makeAEAContainer(innerPayload: payload, segmentSize: 8_388_608)
        let archiveURL = directory.appendingPathComponent("BigSegment.aea")
        try container.write(to: archiveURL)

        let info = try XcodeArchive.inspect(url: archiveURL)
        XCTAssertEqual(info.aea?.segments.count, 1)
        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)
        var progresses: [ArchiveExtractionProgress] = []
        let report = try XcodeArchive.extract(
            url: archiveURL,
            info: info,
            to: destination,
            progress: { progresses.append($0) }
        )
        XCTAssertEqual(report.extractedFileCount, 4)
        let sdkRoot = destination.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/late.h")),
            Data(lateHeader.utf8)
        )
        let scanning = progresses.filter { $0.phase == .scanning }
        XCTAssertFalse(scanning.isEmpty)
        XCTAssertTrue(scanning.contains { $0.fraction > 0 && $0.fraction < 0.65 })
        XCTAssertEqual(progresses.last?.phase, .verifying)
        XCTAssertEqual(progresses.last?.fraction ?? 0, 1.0, accuracy: 0.0001)
        assertMonotonic(progresses)
        assertNoTemporaryExtractionDirectories(in: destination)
    }

    func testExtractAEACancelDuringWriteStopsCleansStagingAndKeepsOldSDK() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let container = makeAEAContainer(innerPayload: makeSyntheticAAPayload())
        let archiveURL = directory.appendingPathComponent("Xcode.aea")
        try container.write(to: archiveURL)
        let info = try XcodeArchive.inspect(url: archiveURL)

        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)
        let oldSDK = destination.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
        try FileManager.default.createDirectory(at: oldSDK, withIntermediateDirectories: true)
        let oldMarker = oldSDK.appendingPathComponent("old-marker.txt")
        try Data("old".utf8).write(to: oldMarker)

        let flag = TestFlag()
        do {
            _ = try XcodeArchive.extract(
                url: archiveURL,
                info: info,
                to: destination,
                isCancelled: { flag.value },
                progress: { progress in
                    // 第一次真正写出文件字节后点取消，验证写到一半也能停下。
                    if progress.phase == .extracting, progress.processedByteCount > 0 {
                        flag.value = true
                    }
                }
            )
            XCTFail("取消后不应成功返回")
        } catch let error as XcodeArchiveError {
            XCTAssertEqual(error, .cancelled)
            XCTAssertEqual(error.localizedDescription, "已取消")
        } catch {
            XCTFail("unexpected error \(error)")
        }

        XCTAssertEqual(try Data(contentsOf: oldMarker), Data("old".utf8))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: oldSDK.appendingPathComponent("SDKSettings.json").path)
        )
        assertNoTemporaryExtractionDirectories(in: destination)
    }

    func testExtractAEACancelDuringScanStopsWithoutCreatingOutput() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let container = makeAEAContainer(innerPayload: makeSyntheticAAPayload())
        let archiveURL = directory.appendingPathComponent("Xcode.aea")
        try container.write(to: archiveURL)
        let info = try XcodeArchive.inspect(url: archiveURL)

        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)
        let flag = TestFlag()
        var sawScanProgress = false
        do {
            _ = try XcodeArchive.extract(
                url: archiveURL,
                info: info,
                to: destination,
                isCancelled: { flag.value },
                progress: { progress in
                    if progress.phase == .scanning, progress.scannedEntryCount >= 1 {
                        sawScanProgress = true
                        flag.value = true
                    }
                }
            )
            XCTFail("扫描阶段取消后不应成功返回")
        } catch let error as XcodeArchiveError {
            XCTAssertEqual(error, .cancelled)
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertTrue(sawScanProgress)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testExtractCorruptAEAChecksumFailsWithRealReasonAndNoPartialOutput() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let container = makeAEAContainer(
            innerPayload: makeSyntheticAAPayload(),
            corruptPayloadByte: true
        )
        let archiveURL = directory.appendingPathComponent("Corrupt.aea")
        try container.write(to: archiveURL)
        let info = try XcodeArchive.inspect(url: archiveURL)
        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)

        do {
            _ = try XcodeArchive.extract(url: archiveURL, info: info, to: destination)
            XCTFail("损坏的 AEA 不应提取成功")
        } catch let error as XcodeArchiveError {
            if case .checksumMismatch = error {
                XCTAssertTrue(error.localizedDescription.contains("校验和"))
            } else {
                XCTFail("expected checksumMismatch, got \(error)")
            }
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: destination.appendingPathComponent("iPhoneOS.sdk").path)
        )
        assertNoTemporaryExtractionDirectories(in: destination)
    }

    func testExtractTruncatedAEAReportsRealReasonAndNoPartialOutput() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let container = makeAEAContainer(innerPayload: makeSyntheticAAPayload())
        let truncatedURL = directory.appendingPathComponent("Truncated.aea")
        try Data(container.prefix(128)).write(to: truncatedURL)
        let info = try XcodeArchive.inspect(url: truncatedURL)
        XCTAssertNil(info.aea?.rootHeader)
        XCTAssertFalse(info.warnings.isEmpty)
        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)

        do {
            _ = try XcodeArchive.extract(url: truncatedURL, info: info, to: destination)
            XCTFail("截断的 AEA 不应提取成功")
        } catch let error as XcodeArchiveError {
            XCTAssertFalse(error.localizedDescription.isEmpty)
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: destination.appendingPathComponent("iPhoneOS.sdk").path)
        )
        assertNoTemporaryExtractionDirectories(in: destination)
    }

    // MARK: - XIP 提取

    func testExtractXIPReportsScanProgressAndExtractsLateSDKEntries() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let sample = makeSyntheticXIP()
        let archiveURL = directory.appendingPathComponent("Xcode.xip")
        try sample.data.write(to: archiveURL)
        let info = try XcodeArchive.inspect(url: archiveURL)
        XCTAssertEqual(info.format, .xip)
        XCTAssertNotNil(info.pbzx)

        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)
        var progresses: [ArchiveExtractionProgress] = []
        let report = try XcodeArchive.extract(
            url: archiveURL,
            info: info,
            to: destination,
            progress: { progresses.append($0) }
        )

        let expectedSDKBytes = UInt64(
            sdkSettingsJSON.utf8.count + stdioHeader.utf8.count
                + swiftTBD.utf8.count + "synthetic framework plist".utf8.count
                + lateHeader.utf8.count
        )
        XCTAssertEqual(report.extractedFileCount, 5)
        XCTAssertEqual(report.extractedByteCount, expectedSDKBytes)
        XCTAssertEqual(report.skippedCount, 2)

        let sdkRoot = destination.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("SDKSettings.json")),
            Data(sdkSettingsJSON.utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/late.h")),
            Data(lateHeader.utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/lib/swift/libswiftCore.tbd")),
            Data(swiftTBD.utf8)
        )
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: sdkRoot.appendingPathComponent("System/Library/Frameworks/UIKit.framework/Info.plist").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("Xcode.app").path))
        assertNoTemporaryExtractionDirectories(in: destination)

        let scanning = progresses.filter { $0.phase == .scanning }
        let extracting = progresses.filter { $0.phase == .extracting }
        XCTAssertGreaterThanOrEqual(scanning.count, 2)
        XCTAssertTrue(scanning.allSatisfy {
            $0.totalByteCount == sample.cpioPayloadLength && $0.processedByteCount <= $0.totalByteCount
        })
        XCTAssertTrue(scanning.contains {
            $0.fraction > 0 && $0.fraction < 0.65
                && $0.scannedEntryCount > 0 && !$0.currentPath.isEmpty
        })
        XCTAssertEqual(scanning.last?.scannedEntryCount, 7)
        XCTAssertEqual(scanning.last?.fraction ?? 0, 0.65, accuracy: 0.0001)
        XCTAssertFalse(extracting.isEmpty)
        XCTAssertTrue(extracting.allSatisfy {
            $0.totalByteCount == expectedSDKBytes && $0.processedByteCount <= $0.totalByteCount
        })
        XCTAssertTrue(extracting.contains { $0.currentPath.hasSuffix("late.h") })
        XCTAssertEqual(progresses.last?.phase, .verifying)
        XCTAssertEqual(progresses.last?.fraction ?? 0, 1.0, accuracy: 0.0001)
        assertMonotonic(progresses)
    }

    func testExtractXIPWithXZCompressedPBZXChunkReportsProgressAndExtracts() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let xzData = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.cpioXZBase64))
        // blockSize=0：unpbzx 读取但忽略该字段，真实包里可能为 0；
        // 同时验证 scanPBZX 在无 blockSize 时仍用内存上限约束单块。
        let sample = makeXIPContainerXZ(
            cpioLength: XZTestFixtures.cpioLength, xzData: xzData, blockSize: 0
        )
        let archiveURL = directory.appendingPathComponent("XZ.xip")
        try sample.write(to: archiveURL)

        let info = try XcodeArchive.inspect(url: archiveURL)
        XCTAssertEqual(info.format, .xip)
        XCTAssertEqual(info.pbzx?.compression, .lzma)
        XCTAssertEqual(info.pbzx?.chunks.count, 1)
        XCTAssertFalse(info.pbzx?.chunks.first?.isStored ?? true)
        XCTAssertEqual(
            info.pbzx?.chunks.first?.originalSize ?? 0,
            UInt64(XZTestFixtures.cpioLength)
        )

        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)
        var progresses: [ArchiveExtractionProgress] = []
        let report = try XcodeArchive.extract(
            url: archiveURL,
            info: info,
            to: destination,
            progress: { progresses.append($0) }
        )

        let expectedSDKBytes = UInt64(
            sdkSettingsJSON.utf8.count + stdioHeader.utf8.count
                + swiftTBD.utf8.count + "synthetic framework plist".utf8.count
                + lateHeader.utf8.count
        )
        XCTAssertEqual(report.extractedFileCount, 5)
        XCTAssertEqual(report.extractedByteCount, expectedSDKBytes)
        XCTAssertEqual(report.skippedCount, 2)

        let sdkRoot = destination.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("SDKSettings.json")),
            Data(sdkSettingsJSON.utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/stdio.h")),
            Data(stdioHeader.utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/late.h")),
            Data(lateHeader.utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/lib/swift/libswiftCore.tbd")),
            Data(swiftTBD.utf8)
        )
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: sdkRoot.appendingPathComponent("System/Library/Frameworks/UIKit.framework/Info.plist").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("Xcode.app").path))
        assertNoTemporaryExtractionDirectories(in: destination)

        let scanning = progresses.filter { $0.phase == .scanning }
        let extracting = progresses.filter { $0.phase == .extracting }
        XCTAssertGreaterThanOrEqual(scanning.count, 2)
        XCTAssertTrue(scanning.allSatisfy {
            $0.totalByteCount == UInt64(XZTestFixtures.cpioLength)
                && $0.processedByteCount <= $0.totalByteCount
        })
        XCTAssertTrue(scanning.contains {
            $0.fraction > 0 && $0.fraction < 0.65
                && $0.scannedEntryCount > 0 && !$0.currentPath.isEmpty
        })
        XCTAssertEqual(scanning.last?.scannedEntryCount, 7)
        XCTAssertEqual(scanning.last?.fraction ?? 0, 0.65, accuracy: 0.0001)
        XCTAssertFalse(extracting.isEmpty)
        XCTAssertTrue(extracting.allSatisfy {
            $0.totalByteCount == expectedSDKBytes && $0.processedByteCount <= $0.totalByteCount
        })
        XCTAssertTrue(extracting.contains { $0.currentPath.hasSuffix("late.h") })
        XCTAssertEqual(progresses.last?.phase, .verifying)
        XCTAssertEqual(progresses.last?.fraction ?? 0, 1.0, accuracy: 0.0001)
        assertMonotonic(progresses)
    }

    func testExtractAEACompressedLZFSEAndZlibSegmentsVerifiesChecksums() throws {
        let lzfseTransform: (Data) -> Data = {
            self.compressedForTest($0, algorithm: COMPRESSION_LZFSE)
        }
        let zlibTransform: (Data) -> Data = {
            self.zlibWrappedForTest($0)
        }
        let cases: [(String, Character, (Data) -> Data)] = [
            ("lzfse", "e", lzfseTransform),
            ("zlib", "z", zlibTransform),
        ]
        for (name, compressionChar, transform) in cases {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }

            let payload = makeSyntheticAAPayload(bigFileSize: 200_000)
            let container = makeAEAContainer(
                innerPayload: payload,
                segmentSize: 8_192,
                compression: compressionChar,
                transform: transform
            )
            let archiveURL = directory.appendingPathComponent("Compressed-\(name).aea")
            try container.write(to: archiveURL)

            let info = try XcodeArchive.inspect(url: archiveURL)
            XCTAssertEqual(info.format, .aea, name)
            let aea = try XCTUnwrap(info.aea)
            let expectedCompression: ArchiveCompression = compressionChar == "e" ? .lzfse : .zlib
            XCTAssertEqual(aea.rootHeader?.compression ?? .unknown, expectedCompression, name)
            XCTAssertEqual(aea.segments.count, 25, name)
            XCTAssertTrue(
                aea.segments.contains { $0.compressedSize < $0.originalSize },
                "\(name) 夹具应有至少一个真正压缩的 segment"
            )

            let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)
            var progresses: [ArchiveExtractionProgress] = []
            let report = try XcodeArchive.extract(
                url: archiveURL,
                info: info,
                to: destination,
                progress: { progresses.append($0) }
            )
            XCTAssertEqual(report.extractedFileCount, 4, name)
            XCTAssertEqual(report.extractedDirectoryCount, 5, name)
            XCTAssertEqual(report.skippedCount, 3, name)
            let sdkRoot = destination.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
            XCTAssertEqual(
                try Data(contentsOf: sdkRoot.appendingPathComponent("SDKSettings.json")),
                Data(sdkSettingsJSON.utf8), name
            )
            XCTAssertEqual(
                try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/stdio.h")),
                Data(stdioHeader.utf8), name
            )
            XCTAssertEqual(
                try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/late.h")),
                Data(lateHeader.utf8), name
            )
            XCTAssertEqual(
                try Data(contentsOf: sdkRoot.appendingPathComponent("usr/lib/swift/libswiftCore.tbd")),
                Data(swiftTBD.utf8), name
            )
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("Xcode.app").path))
            assertNoTemporaryExtractionDirectories(in: destination)

            let scanning = progresses.filter { $0.phase == .scanning }
            XCTAssertEqual(scanning.last?.scannedEntryCount, 12, name)
            XCTAssertEqual(scanning.last?.fraction ?? 0, 0.65, accuracy: 0.0001, name)
            XCTAssertEqual(progresses.last?.phase, .verifying, name)
            XCTAssertEqual(progresses.last?.fraction ?? 0, 1.0, accuracy: 0.0001, name)
            assertMonotonic(progresses)
        }
    }

    func testExtractAEACompressedXZSegmentDecodesWithXZDecoder() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let payload = makeSyntheticAAPayload(bigFileSize: 8_000)
        XCTAssertEqual(payload.count, XZTestFixtures.aeaPayloadLength)
        let xzData = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.aeaXZBase64))
        let direct = try XZStreamDecoder.decode(
            xzData, expectedSize: UInt64(payload.count), context: "AEA XZ 夹具"
        )
        XCTAssertEqual(direct, payload)

        let container = makeAEAContainer(
            innerPayload: payload,
            segmentSize: 1_048_576,
            compression: "x",
            transform: { _ in xzData }
        )
        let archiveURL = directory.appendingPathComponent("Compressed-XZ.aea")
        try container.write(to: archiveURL)

        let info = try XcodeArchive.inspect(url: archiveURL)
        XCTAssertEqual(info.format, .aea)
        let aea = try XCTUnwrap(info.aea)
        XCTAssertEqual(aea.rootHeader?.compression, .lzma)
        XCTAssertEqual(aea.segments.count, 1)
        XCTAssertEqual(aea.segments.first?.compressedSize ?? 0, UInt32(xzData.count))
        XCTAssertEqual(aea.segments.first?.originalSize ?? 0, UInt32(payload.count))

        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)
        var progresses: [ArchiveExtractionProgress] = []
        let report = try XcodeArchive.extract(
            url: archiveURL,
            info: info,
            to: destination,
            progress: { progresses.append($0) }
        )
        XCTAssertEqual(report.extractedFileCount, 4)
        XCTAssertEqual(report.extractedDirectoryCount, 5)
        XCTAssertEqual(report.skippedCount, 3)
        let sdkRoot = destination.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("SDKSettings.json")),
            Data(sdkSettingsJSON.utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/late.h")),
            Data(lateHeader.utf8)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("Xcode.app").path))
        assertNoTemporaryExtractionDirectories(in: destination)

        let scanning = progresses.filter { $0.phase == .scanning }
        XCTAssertEqual(scanning.last?.scannedEntryCount, 12)
        XCTAssertEqual(scanning.last?.fraction ?? 0, 0.65, accuracy: 0.0001)
        XCTAssertEqual(progresses.last?.phase, .verifying)
        XCTAssertEqual(progresses.last?.fraction ?? 0, 1.0, accuracy: 0.0001)
        assertMonotonic(progresses)
    }

    func testExtractCorruptXIPCPIOFailsWithRealReasonAndNoPartialOutput() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let bigName = "Xcode.app/non-sdk/big.bin"
        let firstEntry = makeCPIOEntry(
            name: bigName, mode: 0o100644, data: Data(repeating: 0x41, count: 1024)
        )
        let secondEntry = makeCPIOEntry(
            name: sdkPath + "/SDKSettings.json", mode: 0o100644, data: Data("{}".utf8)
        )
        var cpio = firstEntry
        cpio.append(secondEntry)
        cpio.append(makeCPIOEntry(name: "TRAILER!!!", mode: 0, data: Data()))
        var bytes = [UInt8](cpio)
        let secondHeaderOffset = 76 + bigName.utf8.count + 1 + 1024
        XCTAssertEqual(Array(bytes[secondHeaderOffset..<(secondHeaderOffset + 6)]), Array("070707".utf8))
        bytes[secondHeaderOffset + 5] = UInt8(ascii: "8")
        let corruptCPIO = Data(bytes)
        let xip = makeXIPContainer(cpio: corruptCPIO)

        let archiveURL = directory.appendingPathComponent("Corrupt.xip")
        try xip.write(to: archiveURL)
        let info = try XcodeArchive.inspect(url: archiveURL)
        XCTAssertEqual(info.format, .xip)
        let destination = directory.appendingPathComponent("Toolchain", isDirectory: true)

        do {
            _ = try XcodeArchive.extract(url: archiveURL, info: info, to: destination)
            XCTFail("损坏的 cpio 不应提取成功")
        } catch let error as XcodeArchiveError {
            if case .malformed = error {
                XCTAssertFalse(error.localizedDescription.isEmpty)
            } else {
                XCTFail("expected malformed, got \(error)")
            }
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: destination.appendingPathComponent("iPhoneOS.sdk").path)
        )
        assertNoTemporaryExtractionDirectories(in: destination)
    }

    // MARK: - 节流与工作区打通

    func testExtractionProgressReporterThrottlesAndReportsPhaseChanges() {
        let reporter = ExtractionProgressReporter()
        let scanFirst = ArchiveExtractionProgress(
            phase: .scanning,
            currentPath: "a",
            scannedEntryCount: 1,
            processedByteCount: 10,
            totalByteCount: 100,
            fraction: 0.1
        )
        XCTAssertTrue(reporter.shouldReport(scanFirst))
        XCTAssertFalse(reporter.shouldReport(scanFirst))

        let scanTinyStep = ArchiveExtractionProgress(
            phase: .scanning,
            currentPath: "b",
            scannedEntryCount: 2,
            processedByteCount: 11,
            totalByteCount: 100,
            fraction: 0.101
        )
        XCTAssertFalse(reporter.shouldReport(scanTinyStep))

        let scanBigStep = ArchiveExtractionProgress(
            phase: .scanning,
            currentPath: "c",
            scannedEntryCount: 3,
            processedByteCount: 60,
            totalByteCount: 100,
            fraction: 0.6
        )
        XCTAssertTrue(reporter.shouldReport(scanBigStep))

        let extractingFirst = ArchiveExtractionProgress(
            phase: .extracting,
            currentPath: "sdk",
            scannedEntryCount: 10,
            processedByteCount: 0,
            totalByteCount: 100,
            fraction: 0.65
        )
        XCTAssertTrue(reporter.shouldReport(extractingFirst))

        let verifying = ArchiveExtractionProgress(
            phase: .verifying,
            currentPath: "核对提取结果…",
            scannedEntryCount: 10,
            processedByteCount: 100,
            totalByteCount: 100,
            fraction: 1
        )
        XCTAssertTrue(reporter.shouldReport(verifying))
    }

    // MARK: - 本地CI 打通（PocketCommit 适配）

    @MainActor
    private func waitUntilLocalCIIdle(_ store: LocalCIStore) async throws {
        var attempts = 0
        while store.archiveState.isBusy && attempts < 400 {
            try await Task.sleep(nanoseconds: 50_000_000)
            attempts += 1
        }
        XCTAssertFalse(store.archiveState.isBusy, "本地CI 不应停在忙碌状态")
    }

    @MainActor
    func testLocalCIImportSyntheticAEAExtractsSDKAndToolchainReady() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let container = makeAEAContainer(innerPayload: makeSyntheticAAPayload(bigFileSize: 8_000))
        let archiveURL = directory.appendingPathComponent("Xcode.aea")
        try container.write(to: archiveURL)

        let toolchainRoot = directory.appendingPathComponent("Toolchain", isDirectory: true)
        let store = LocalCIStore(toolchainRoot: toolchainRoot)
        XCTAssertFalse(store.toolchainReady)
        XCTAssertTrue(store.runs.isEmpty)

        store.importArchive(url: archiveURL, repoFullName: "Liu-bits/PocketCommit", branch: "dev")
        try await waitUntilLocalCIIdle(store)

        var failedMessage: String?
        if case .failed(let message) = store.archiveState { failedMessage = message }
        XCTAssertNil(failedMessage, "提取失败：\(failedMessage ?? "")")
        XCTAssertTrue(store.toolchainReady)
        XCTAssertEqual(store.archiveState, .inspected)

        let sdkSlot = ArchiveSlotCatalog.slot(.sdk, in: store.archiveSlots)
        XCTAssertEqual(sdkSlot?.state, .ready)
        XCTAssertEqual(sdkSlot?.version, "99.0")
        XCTAssertEqual(sdkSlot?.build, "99A000")
        XCTAssertEqual(sdkSlot?.fileCount, 4)
        XCTAssertEqual(
            ArchiveSlotCatalog.slot(.frameworks, in: store.archiveSlots)?.state, .ready
        )
        XCTAssertEqual(
            ArchiveSlotCatalog.slot(.swiftStandardLibrary, in: store.archiveSlots)?.state, .ready
        )
        XCTAssertEqual(store.runs.count, 1)
        let run = try XCTUnwrap(store.runs.first)
        XCTAssertEqual(run.status, .success)
        XCTAssertEqual(run.repoFullName, "Liu-bits/PocketCommit")
        XCTAssertEqual(run.branch, "dev")
        XCTAssertEqual(run.sourceFormat, .aea)
        XCTAssertTrue(run.steps.allSatisfy { $0.status == .success })
        XCTAssertFalse(run.logs.isEmpty)
        XCTAssertEqual(run.artifacts.count, 1)
        XCTAssertEqual(run.artifacts.first?.name, "iPhoneOS.sdk")
        XCTAssertEqual(run.artifacts.first?.version, "99.0")
        XCTAssertEqual(run.artifacts.first?.fileCount, 4)
        XCTAssertEqual(store.activeRun, nil)

        let sdkRoot = toolchainRoot.appendingPathComponent("iPhoneOS.sdk", isDirectory: true)
        XCTAssertEqual(
            try Data(contentsOf: sdkRoot.appendingPathComponent("usr/include/late.h")),
            Data(lateHeader.utf8)
        )
        assertNoTemporaryExtractionDirectories(in: toolchainRoot)

        // 新实例从同一目录恢复槽位与运行记录，不重新提取也显示就绪。
        let reloaded = LocalCIStore(toolchainRoot: toolchainRoot)
        XCTAssertTrue(reloaded.toolchainReady)
        XCTAssertEqual(reloaded.sdkSlot?.version, "99.0")
        XCTAssertEqual(reloaded.runs.count, 1)
        XCTAssertEqual(reloaded.runs.first?.id, run.id)
        XCTAssertEqual(reloaded.runs.first?.status, .success)
    }

    @MainActor
    func testLocalCIRejectsUnsupportedExtensionWithoutCreatingRun() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let zipURL = directory.appendingPathComponent("Source.zip")
        try Data("zip".utf8).write(to: zipURL)

        let store = LocalCIStore(toolchainRoot: directory.appendingPathComponent("Toolchain"))
        store.importArchive(url: zipURL)

        XCTAssertTrue(store.runs.isEmpty)
        XCTAssertNotNil(store.lastError)
        XCTAssertEqual(store.archiveState, .idle)
        XCTAssertFalse(store.toolchainReady)
    }

    @MainActor
    func testLocalCIBogusArchiveFailsRunWithoutMarkingReady() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bogusURL = directory.appendingPathComponent("Bogus.aea")
        try Data("not an xcode archive".utf8).write(to: bogusURL)

        let store = LocalCIStore(toolchainRoot: directory.appendingPathComponent("Toolchain"))
        store.importArchive(url: bogusURL)
        try await waitUntilLocalCIIdle(store)

        XCTAssertFalse(store.toolchainReady)
        XCTAssertEqual(store.runs.count, 1)
        XCTAssertEqual(store.runs.first?.status, .failure)
        XCTAssertEqual(store.runs.first?.steps.first?.status, .failure)
        XCTAssertNotNil(store.runs.first?.errorMessage)
        if case .failed = store.archiveState {} else {
            XCTFail("解析失败后状态应为 failed，实际 \(store.archiveState)")
        }
    }

    @MainActor
    func testLocalCIFailedExtractionKeepsPreviousToolchainReady() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let toolchainRoot = directory.appendingPathComponent("Toolchain", isDirectory: true)

        let goodURL = directory.appendingPathComponent("Good.aea")
        try makeAEAContainer(innerPayload: makeSyntheticAAPayload(bigFileSize: 8_000))
            .write(to: goodURL)
        let store = LocalCIStore(toolchainRoot: toolchainRoot)
        store.importArchive(url: goodURL)
        try await waitUntilLocalCIIdle(store)
        XCTAssertTrue(store.toolchainReady)
        let marker = toolchainRoot.appendingPathComponent("iPhoneOS.sdk/usr/include/late.h")
        let oldData = try Data(contentsOf: marker)

        // 新包在扫描阶段校验和不匹配：提取失败，旧工具链与槽位保持不变。
        let badURL = directory.appendingPathComponent("Bad.aea")
        try makeAEAContainer(
            innerPayload: makeSyntheticAAPayload(bigFileSize: 8_000),
            corruptPayloadByte: true
        ).write(to: badURL)
        store.importArchive(url: badURL)
        try await waitUntilLocalCIIdle(store)

        XCTAssertTrue(store.toolchainReady)
        XCTAssertEqual(try Data(contentsOf: marker), oldData)
        XCTAssertEqual(
            ArchiveSlotCatalog.slot(.sdk, in: store.archiveSlots)?.state, .ready
        )
        XCTAssertEqual(store.runs.count, 2)
        XCTAssertEqual(store.runs.first?.status, .failure)
        XCTAssertEqual(store.runs.last?.status, .success)
        if case .failed = store.archiveState {} else {
            XCTFail("新包提取失败后状态应为 failed，实际 \(store.archiveState)")
        }
        assertNoTemporaryExtractionDirectories(in: toolchainRoot)
    }

    @MainActor
    func testLocalCIClearToolchainRemovesSDKAndKeepsRunHistory() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let toolchainRoot = directory.appendingPathComponent("Toolchain", isDirectory: true)
        let archiveURL = directory.appendingPathComponent("Xcode.aea")
        try makeAEAContainer(innerPayload: makeSyntheticAAPayload(bigFileSize: 8_000))
            .write(to: archiveURL)

        let store = LocalCIStore(toolchainRoot: toolchainRoot)
        store.importArchive(url: archiveURL)
        try await waitUntilLocalCIIdle(store)
        XCTAssertTrue(store.toolchainReady)
        XCTAssertTrue(store.hasToolchainRecords)

        store.clearToolchain()
        XCTAssertFalse(store.toolchainReady)
        XCTAssertFalse(store.hasToolchainRecords)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: toolchainRoot.appendingPathComponent("iPhoneOS.sdk").path
            )
        )
        XCTAssertEqual(
            ArchiveSlotCatalog.slot(.sdk, in: store.archiveSlots)?.state, .empty
        )
        XCTAssertEqual(store.runs.count, 1)
        XCTAssertFalse(store.runs[0].artifacts.isEmpty)

        store.clearRuns()
        XCTAssertTrue(store.runs.isEmpty)
    }

    @MainActor
    func testLocalCIInterruptedRunIsNormalizedOnLaunch() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let toolchainRoot = directory.appendingPathComponent("Toolchain", isDirectory: true)
        try FileManager.default.createDirectory(at: toolchainRoot, withIntermediateDirectories: true)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var run = LocalCIRun(
            status: .running,
            repoFullName: "Liu-bits/PocketCommit",
            branch: "dev",
            archiveName: "Xcode.aea",
            sourceFormat: .aea,
            createdAt: now,
            updatedAt: now,
            steps: LocalCILogic.makeSteps()
        )
        if let index = run.steps.firstIndex(where: { $0.kind == .inspect }) {
            run.steps[index].status = .running
            run.steps[index].startedAt = now
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode([run]).write(
            to: toolchainRoot.appendingPathComponent("local-ci-runs.json")
        )

        let store = LocalCIStore(toolchainRoot: toolchainRoot)
        XCTAssertEqual(store.runs.count, 1)
        XCTAssertEqual(store.runs.first?.status, .failure)
        XCTAssertEqual(
            store.runs.first?.steps.first(where: { $0.kind == .inspect })?.status, .cancelled
        )
        XCTAssertEqual(
            store.runs.first?.steps.first(where: { $0.kind == .scan })?.status, .skipped
        )
        XCTAssertNotNil(store.runs.first?.errorMessage)
        XCTAssertFalse(store.toolchainReady)
    }
}
