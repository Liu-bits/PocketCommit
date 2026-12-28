import XCTest
@testable import PocketCommit

/// Xcode 归档（.aea 主线 / .xip 兼容）解析与 Swift 基础检查的纯逻辑测试。
final class XcodeArchiveTests: XCTestCase {

    func testDetectFormatByMagic() {
        XCTAssertEqual(XcodeArchiveLogic.detectFormat(
            header: Data("AEA1".utf8)), .aea)
        XCTAssertEqual(XcodeArchiveLogic.detectFormat(
            header: Data("xar!".utf8)), .xip)
        XCTAssertEqual(XcodeArchiveLogic.detectFormat(
            header: Data("<htm".utf8)), .unknown)
    }

    func testVersionFromFilename() {
        XCTAssertEqual(XcodeArchiveLogic.version(
            fromFilename: "Xcode_27.3.aea"), "27.3")
        XCTAssertEqual(XcodeArchiveLogic.version(
            fromFilename: "Xcode-27.3_beta_2.xip"), "27.3")
        XCTAssertEqual(XcodeArchiveLogic.version(
            fromFilename: "Xcode_26.1.1.xip"), "26.1.1")
        XCTAssertNil(XcodeArchiveLogic.version(fromFilename: "archive.aea"))
    }

    func testParseAEAProfile0Header() {
        // AEA1 + profile 0（小端低 24 位）+ scrypt 0 + auth 长度 3802（小端）
        var bytes: [UInt8] = [0x41, 0x45, 0x41, 0x31, 0, 0, 0, 0]
        let authLen: UInt32 = 3802
        bytes += [UInt8(authLen & 0xFF), UInt8(authLen >> 8 & 0xFF), 0, 0]
        let header = XcodeArchiveLogic.parseAEAHeader(Data(bytes))
        XCTAssertEqual(header?.profile, 0)
        XCTAssertEqual(header?.authDataLength, 3802)
        XCTAssertEqual(header?.isEncrypted, false)
        XCTAssertEqual(header?.isSigned, true)
    }

    func testParseAEAProfile5IsEncrypted() {
        let bytes: [UInt8] = [0x41, 0x45, 0x41, 0x31, 5, 0, 0, 20, 0, 0, 0, 0]
        let header = XcodeArchiveLogic.parseAEAHeader(Data(bytes))
        XCTAssertEqual(header?.profile, 5)
        XCTAssertEqual(header?.scryptStrength, 20)
        XCTAssertEqual(header?.isEncrypted, true)
        XCTAssertEqual(header?.isSigned, false)
    }

    func testAuthDataKeysScan() {
        let auth = Data([0x01, 0x02])
            + Data("com.apple.ias.signature.certificate-chain".utf8)
            + Data([0x00, 0xFF])
        XCTAssertEqual(XcodeArchiveLogic.authDataKeys(auth),
                       ["com.apple.ias.signature.certificate-chain"])
    }

    func testParseXarHeaderBigEndian() {
        var b: [UInt8] = [0x78, 0x61, 0x72, 0x21]      // xar!
        b += [0, 28, 0, 1]                              // 头长 28，版本 1
        b += [0, 0, 0, 0, 0, 1, 0, 0]                   // TOC 压缩长 65536
        b += [0, 0, 0, 0, 0, 4, 0, 0]                   // TOC 解压长 262144
        b += [0, 0, 0, 2]                               // 校验算法 2
        let header = XcodeArchiveLogic.parseXarHeader(Data(b))
        XCTAssertEqual(header?.headerSize, 28)
        XCTAssertEqual(header?.tocCompressedLength, 65536)
        XCTAssertEqual(header?.tocUncompressedLength, 262144)
    }

    func testParseXarEntries() {
        let xml = """
        <xar><toc>
        <file id="1"><name>Content</name><data><offset>0</offset>\
        <length>1000</length><size>1000</size>\
        <encoding style="application/octet-stream"/></data></file>
        <file id="2"><name>Metadata</name><data><offset>1000</offset>\
        <length>50</length><size>200</size>\
        <encoding style="application/x-gzip"/></data></file>
        </toc></xar>
        """
        let entries = XcodeArchiveLogic.parseXarEntries(tocXML: xml)
        XCTAssertEqual(entries.map(\.name), ["Content", "Metadata"])
        XCTAssertEqual(entries.first?.length, 1000)
        XCTAssertEqual(entries.last?.encoding, "application/x-gzip")
    }

    func testSwiftBasicCheckClean() {
        let source = """
        import SwiftUI
        struct A { let s = "} not a brace" // }
            /* { block } */ func f() { print(s) } }
        """
        XCTAssertTrue(SwiftBasicCheck.check(source).isEmpty)
    }

    func testSwiftBasicCheckFindsUnclosed() {
        let issues = SwiftBasicCheck.check("func f() {\n    if true {\n")
        XCTAssertEqual(issues.count, 2)
        XCTAssertTrue(issues.allSatisfy { $0.message.contains("没有闭合") })
    }

    func testSwiftBasicCheckFindsExtraClose() {
        let issues = SwiftBasicCheck.check("let a = [1, 2]]")
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.line, 1)
    }
}
