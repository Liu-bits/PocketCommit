import XCTest
import Foundation
@testable import PocketCommit

/// 内嵌 XZ 夹具由 Python lzma / xz CLI 预生成（2026-12）：
/// - small：1520 字节文本，分别覆盖 none / CRC32 / CRC64 / SHA-256 Check
/// - multiBlock：5000 字节图案，xz --block-size=4096 生成 2 个 Block
/// - lcg：400 字节高熵数据，触发 LZMA2 未压缩块
/// - cpioXZ：与 XcodeArchiveExtractionTests 的合成 XIP 相同 7 条 odc cpio
///   （big.bin 8000 字节），用于 pbzx 'x' 真实 XZ 解码路径
/// - aeaXZ：与 makeSyntheticAAPayload(bigFileSize: 8000) 相同的 10743 字节
///   AA01 载荷，用于 AEA 'x' segment 的 XZ 解码路径
enum XZTestFixtures {
    static let aeaPayloadLength = 10_743
    static let cpioLength = 10_555

    static let smallNoneBase64 =
        "/Td6WFoAAAD/EtlBAgAhAQgAAADYDyMT4AXvADZdACaaScawCx0xvq5qlMI9GCzG2PugzvsVKJtQXmGzkmWQA3jaanMMiUttkia4FLxYgakUJoXmAAAAAAABSvALAAAAiyqj8qgACvwCAAAAAABZWg=="
    static let smallCRC32Base64 =
        "/Td6WFoAAAFpIt42AgAhAQgAAADYDyMT4AXvADZdACaaScawCx0xvq5qlMI9GCzG2PugzvsVKJtQXmGzkmWQA3jaanMMiUttkia4FLxYgakUJoXmAAAAADx4E8AAAU7wCwAAAJ1oMmk+MA2LAgAAAAABWVo="
    static let smallCRC64Base64 =
        "/Td6WFoAAATm1rRGAgAhAQgAAADYDyMT4AXvADZdACaaScawCx0xvq5qlMI9GCzG2PugzvsVKJtQXmGzkmWQA3jaanMMiUttkia4FLxYgakUJoXmAAAAAFbgQIlhCQd2AAFS8AsAAAB9qiYdscRn+wIAAAAABFla"
    static let smallSHA256Base64 =
        "/Td6WFoAAArh+wyhAgAhAQgAAADYDyMT4AXvADZdACaaScawCx0xvq5qlMI9GCzG2PugzvsVKJtQXmGzkmWQA3jaanMMiUttkia4FLxYgakUJoXmAAAAAM5RpzitzRZThCzFbugQFy5Je000D7B5NvIjbzoS/ZwzAAFq8AsAAAC9Lw/1tunfHAIAAAAAClla"

    static let multiBlockBase64 =
        "/Td6WFoAAAFpIt42AgAhARYAAAB0L+Wj4A//AQldAAWM7AHjJaU6DS/tF4KdAHhKknpocMKOGRK9ESvwJywPNb5EFwaJ8tppKjWR9jZutNwrzeKWKC8zu31JPpGtA9UhLRAZJmPu88meOB1NhuTqkAjzYM6f9bccvUj3ZvB/3EjjlP1gCYxYSA3xK6pNuJb00knDhIfGhf8hRrT1Pt4mRjvlzDDvmu9NOP1IIk22rzVTOwt9kWXnu3OrA/COgd9HQ5xgHCGUUGeG24jIJVEnU6MFqIfNqEXv//wsxn93o3JsK45z9hOythW5S9EQak1RojRBECFIovm5xGBRQSzPkDPWCKvlLvkJN98jnEQ/g7Wi6USlEKHWdS3LEU47lblx+/VRrB8L9TQAAAAABLJ7/QIAIQEWAAAAdC/lo+ADhwD5XQAFjOwB4yWlOg0v7ReCnQB4SpJ6aHDCjhkSvREr8CcsDzW+RBcGifLaaSo1kfY2brTcK83iligvM7t9ST6RrQPVIS0QGSZj7vPJnjgdTYbk6pAI82DOn/W3HL1I92bwf9xI45T9YAmMWEgN8SuqTbiW9NJJw4SHxoX/IUa09T7eJkY75cww75rvTTj9SCJNtq81UzsLfZFl57tzqwPwjoHfR0OcYBwhlFBnhtuIyCVRJ1OjBaiHzahF7//8LMZ/d6NybCuOc/YTsrYVuUvREGpNUaI0QRAhSKL5ucRgUUEsz5Az1gir5S75CTffI5xEP4O1oulEhaL8wAAAAAAAB/jZKwACoQKAIJECiAcAAFaUC1ab41FAAwAAAAABWVo="

    static let lcgBase64 =
        "/Td6WFoAAAD/EtlBAgAhAQgAAADYDyMTAQGPNuCGV4tfSYhlIG1IVEqxRfr3ituMiXGds2Rm80kAPVaVdn/0DekCt8RpgfEDP8lDs8ZXZ5klcP2Xow2JW2wwODrpdh4sIvMCEKyz7sMyeRKik3y6ghdSU0lRQtCWl6TxOy8bIWqbvQbho4Dxagd+x4X34REUtJJNTAf7rlxocOh+AQ6tX+s1AyRH2JVkJkya709iDi9V3j13oaLuo0cgpsDe6NS2rGXcGtgdVLF5BuhGuc+1yFcZGfVBEz3zIvTckgcyDit+iRpY2CaP5XGIMsMb7XDnGVp7RkygLmxr4FtXg2o1lAIS58gPQIsnAWAcdhx0DKoB66A9ag83vhiLG0gcA4vV4KQUp4gqcDKgz3BAKBC7QHdNawCKmLMvoVM2cF9ksOrBGhWGkhdKWErLGddvYxLv6DJgDNvq35kERuqwn+au4VV/AkrArgp6fv4qxeUBCg/DgKou0yXfacMonL3y2O/dTRWVLOkLgxFBxtdqQ3EADX5TF4sr4Lei43LSHTF+QhVhUS+6J71tKBk1eAAAAaADkAMAAB7g7yKoAAr8AgAAAAAAWVo="

    static let cpioXZBase64 =
        "/Td6WFoAAAFpIt42AgAhAQgAAADYDyMT4Ck6AspdABgN3wegMcgDNW+FvOIg9kqsvyx8YnqlqdkDtGp5ZOmd0fzrlOmLQ3h4DDTekKKbzR4CP/2brOlYwltT19Jx3TCjmB10IswMZZtUZ4A1QG6Fb/2vjLrDKMJvjGikVsIi3bw/TBNy3Sp2D+TpZrgfcbdom5eYNhEP3keIQWELXFeJsqlMmrqZu9xIrjLQxf+dHQLzFFmbd+RQurUUdIzLqZIoUXcD2JmYbeU0FEYiCzSGsCP/cJUHpVtvX02QvXYtNJe8hksD2iiTCOR4GlsDA7Dj4/fH6/wEVOvtUCV92Hps4Oie+0TitHWXoMmcFB6PtKnD3bVQ1EP5OUCluB5z6zw4pJP4R5Ibs9Rr1GT29vMu8bIzZewsCm7U1utouuaGAsOfAy5MsHvJKRkGG7njeVvJv6R0K0IG0Z1HgfEVUuG1y+sQB8JKFdCdmJMfn4rfN0PnMnRB49sbs3tWBMpt8nNAn1rXO1a65SUKriCaSwOUlHvUxlLqPHdzIoDjbziIooIR7Sj/rAeOBBXYIKQmv2pTDQcjASZnAeptRXs7CIuLTnA8U0HTIIdpShChvbW5HijnrjYs9P5A6hr17/Ya3Q8dmX/uckFQK4SSCbj1kN/LMRss2x3DMcBUpRriNuWF6a7FQ1wa4vxBBkCNIrssQOY1kvTEjN7MpPuIBy2b8/m4BsHGZ1by0mNEQ2on0/qhE0mFub7WHGsFzXJAEPzsr5yyRMPN1GRDo++vTj1sg5MlaZxjiMLsFuj9/ErNFI1KB3Hpef2/Fy8K5G1gau+JsuE1zOzfFv5byBJdMC6x2mep2nuU3X61VM7kyDt8NR7l5xGb6TJ/mvaEEBDIm4EHHfXOj/HwiRl7QB+asV2U82psDAo2qA7Q0nctIjZdpJG/oEZE+vnT8l6vfbEFqR0ApS8m8zQPsMGkxkOY6wBoF9obm2huwPGvD7SDAAAAAGrDY9IAAeIFu1IAAGHScvU+MA2LAgAAAAABWVo="

    static let aeaXZBase64 =
        "/Td6WFoAAATm1rRGAgAhAQgAAADYDyMT4Cn2AwldACDgvGJ3A1PhS8CMH2WSFnAxRA4Dw7uG9K6Xyzfl04VGGIQi9AfA9rndxlm00D/Bmort/u3tUuuuznVLG5Lne5wAFzA/2K81HKqPN8p/hWYFLsRmXdCIipZUCwPAQLMyPRNr+Xkhh5ng+8Pk7deCQBp49ScHDoZTgoEiapkBbFadzOlMU4HLcVUIlPd6ct6QJP88mH4pA5vaXPJ9FqjMe/xc3z5l2tbGFEp3FYNzXv5BUVbEzF2Gd2wX2cTsGHNVJnpzz0CxstNT0FZ9i3vbsoc8VnwX1IiyXyyLjIJ/wd4jm9gVtDklpFEYFpcnrT6iWTz3ScH6n1U77zscH7l2qpuNhskComYUXkk3bfn2Xonk4FEaMJV/8c3VFaIWbB/nFNE6pE+yZAujSSGWGTQHMIE16RFjqt8pD1BFYstX/gckbF0ML93wblhkLNEvcn2mmx1s9VjKhbX6LTip3S01skDLg1CreXqIBKWjNJqNyeTRjnKBTBY97I0DwV6sMFa14BakaVjiZLKrfYX/S198oJPxsfV8ZURGoN9x43gIdXrmXP+1TtAQw1KZTCp3O0/HogFqGaqzQw0uARwlT3NtLw2fiQVgzXTLzBAbs4aid9AhBi0/oVhGZZ1hselBJBnfLcsltv+nEOaJD82vfp0K2iRjXjft1PiCRnCf4zHCmC5ns9FyH7XlkPcxbmS+p7TUNipi4BFdTywk3JF80zquKlDzGffdY3YVSFcSaXXCRr5F1bEmi2P491vJbTQeiCqe0ybb2m2FD534HHozpOSm71J5dn6GsTMna74qtyGB7b1Ds1qlAUBpFcRCU+bDOcOAvnqX6TcMalx4N7EaTcbEzWLkTMifHk4aWjlEI72ADCinFojZUapCV4f2jgP5ccqftdeydb+I1dU/NnHqqfpWKmjzrInH0b0dJWGvydShursEZYmFuwr+ooAzcqS5ipBW0PVBw3gPN03QirN0Ll4CUGU7rnNAmwIysPIEuCVPG4GBdHEShBgEJ+2CGpGFbHHOXYT0k4NBa4iLcAAAAAD8qMFZAOgqkwABpQb3UwAA1x+PcLHEZ/sCAAAAAARZWg=="
}

final class XZStreamDecoderTests: XCTestCase {

    private let smallExpectedText =
        String(repeating: "MiniXcode XZ check fixture 0123456789\n", count: 40)

    private func assertDecodeFails(
        _ data: Data,
        expectedSize: UInt64? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(
            try XZStreamDecoder.decode(data, expectedSize: expectedSize, context: "fixture"),
            file: file, line: line
        ) { error in
            guard case XcodeArchiveError.decompressionFailed = error else {
                XCTFail("expected decompressionFailed, got \(error)", file: file, line: line)
                return
            }
        }
    }

    func testDecodesAllXZCheckTypes() throws {
        let expected = Data(smallExpectedText.utf8)
        let fixtures: [(String, String)] = [
            ("none", XZTestFixtures.smallNoneBase64),
            ("crc32", XZTestFixtures.smallCRC32Base64),
            ("crc64", XZTestFixtures.smallCRC64Base64),
            ("sha256", XZTestFixtures.smallSHA256Base64),
        ]
        for (name, base64) in fixtures {
            let data = try XCTUnwrap(Data(base64Encoded: base64), "fixture \(name)")
            let decoded = try XZStreamDecoder.decode(
                data, expectedSize: UInt64(expected.count), context: "\(name) check fixture"
            )
            XCTAssertEqual(decoded, expected, name)
        }
    }

    func testDecodesMultiBlockAndConcatenatedStreams() throws {
        var expected = Data(count: 5000)
        expected.withUnsafeMutableBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for index in 0..<5000 {
                base[index] = UInt8(truncatingIfNeeded: index &* 37 &+ 11)
            }
        }
        let multi = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.multiBlockBase64))
        let decodedMulti = try XZStreamDecoder.decode(
            multi, expectedSize: 5000, context: "multi-block fixture"
        )
        XCTAssertEqual(decodedMulti, expected)

        // 两个独立 XZ 流拼接（CRC32 + CRC64），解码结果应顺序拼接。
        let first = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.smallCRC32Base64))
        let second = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.smallCRC64Base64))
        var concatenated = first
        concatenated.append(second)
        let small = Data(smallExpectedText.utf8)
        let decodedConcat = try XZStreamDecoder.decode(
            concatenated, expectedSize: UInt64(small.count * 2), context: "concatenated fixture"
        )
        XCTAssertEqual(decodedConcat, small + small)
    }

    func testDecodesLZMA2UncompressedChunks() throws {
        var state: UInt32 = 123_456_789
        var expected = Data()
        for _ in 0..<400 {
            state = state &* 1_664_525 &+ 1_013_904_223
            expected.append(UInt8((state >> 24) & 0xFF))
        }
        let data = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.lcgBase64))
        let decoded = try XZStreamDecoder.decode(
            data, expectedSize: UInt64(expected.count), context: "LCG uncompressed chunk fixture"
        )
        XCTAssertEqual(decoded, expected)
    }

    func testRejectsCorruptTruncatedAndOversizeStreams() throws {
        let valid = try XCTUnwrap(Data(base64Encoded: XZTestFixtures.smallCRC64Base64))
        XCTAssertTrue(XZStreamDecoder.hasXZMagic(valid))
        XCTAssertFalse(XZStreamDecoder.hasXZMagic(Data("not xz".utf8)))

        var corruptFooter = valid
        corruptFooter[corruptFooter.count - 1] = corruptFooter[corruptFooter.count - 1] ^ 0xFF
        assertDecodeFails(corruptFooter, expectedSize: UInt64(smallExpectedText.utf8.count))

        var corruptPayload = valid
        let payloadIndex = valid.count / 2
        corruptPayload[payloadIndex] = corruptPayload[payloadIndex] ^ 0x5A
        assertDecodeFails(corruptPayload, expectedSize: UInt64(smallExpectedText.utf8.count))

        let truncated = Data(valid.prefix(valid.count - 5))
        assertDecodeFails(truncated, expectedSize: UInt64(smallExpectedText.utf8.count))

        assertDecodeFails(Data("not xz".utf8))

        XCTAssertThrowsError(
            try XZStreamDecoder.decode(
                valid,
                expectedSize: UInt64(XZStreamDecoder.maxDecodedBytes) + 1,
                context: "oversize"
            )
        ) { error in
            guard case XcodeArchiveError.decompressionFailed = error else {
                XCTFail("expected decompressionFailed, got \(error)")
                return
            }
        }
    }
}
