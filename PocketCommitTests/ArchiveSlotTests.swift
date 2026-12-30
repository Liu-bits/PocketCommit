import XCTest
@testable import PocketCommit

/// 从 MiniXcode main（95b1ad6）ArchiveTests 搬入的槽位/清单测试，
/// 并补 SDKPathFilter 的「只提取 iPhoneOS.sdk」与路径穿越拒绝用例。
final class ArchiveSlotTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testArchiveSlotsDefaultEmptyAndNotReady() {
        let slots = ArchiveSlotCatalog.defaultSlots()
        XCTAssertEqual(slots.count, ArchiveSlotKind.allCases.count)
        XCTAssertTrue(slots.allSatisfy { $0.state == .empty && !$0.isReady })
        let readiness = ArchiveSlotCatalog.readiness(of: slots)
        XCTAssertFalse(readiness.canCompile)
        XCTAssertFalse(readiness.canSign)
        XCTAssertEqual(
            Set(readiness.missingForCompile),
            Set(ArchiveSlotKind.allCases.filter(\.isRequiredForCompile))
        )
    }

    func testArchiveSlotsAllReadyCanCompileAndSign() {
        var slots = ArchiveSlotCatalog.defaultSlots()
        for kind in ArchiveSlotKind.allCases {
            slots = ArchiveSlotCatalog.applying(
                ArchiveSlot(kind: kind, state: .ready, version: "27.3"),
                to: slots
            )
        }
        let readiness = ArchiveSlotCatalog.readiness(of: slots)
        XCTAssertTrue(readiness.canCompile)
        XCTAssertTrue(readiness.canSign)
        XCTAssertEqual(
            ArchiveSlotCatalog.slot(.sdk, in: slots)?.versionDisplayText,
            "27.3"
        )
    }

    func testArchiveSlotPathSafetyAndFormatDetection() {
        XCTAssertTrue(ArchiveSlot.isSafeRelativePath("iPhoneOS.sdk"))
        XCTAssertTrue(ArchiveSlot.isSafeRelativePath("SDKs/iPhoneOS.sdk"))
        XCTAssertFalse(ArchiveSlot.isSafeRelativePath("../escape"))
        XCTAssertFalse(ArchiveSlot.isSafeRelativePath("/absolute"))
        XCTAssertFalse(ArchiveSlot.isSafeRelativePath(""))
        XCTAssertEqual(ArchiveSourceFormat.fromFileExtension("AEA"), .aea)
        XCTAssertEqual(ArchiveSourceFormat.fromFileExtension("xip"), .xip)
        XCTAssertEqual(ArchiveSourceFormat.fromFileExtension("zip"), .unknown)
    }

    func testArchiveSlotManifestRoundTrip() throws {
        let manifest = ArchiveSlotManifest(
            xcodeVersion: "27.3",
            slots: ArchiveSlotCatalog.applying(
                ArchiveSlot(
                    kind: .sdk,
                    state: .ready,
                    version: "27.3",
                    installedRelativePath: "iPhoneOS.sdk",
                    installedAt: now
                ),
                to: ArchiveSlotCatalog.defaultSlots()
            ),
            updatedAt: now
        )
        let decoded = try ArchiveSlotManifest.decodedJSON(from: manifest.encodedJSON())
        XCTAssertEqual(decoded, manifest)
        XCTAssertFalse(decoded.readiness.canCompile)
    }

    func testArchiveVersionCompareAndValidity() {
        XCTAssertEqual(ArchiveVersion.compare("27.3", "27.2.1"), 1)
        XCTAssertEqual(ArchiveVersion.compare("16", "16.0"), 0)
        XCTAssertEqual(ArchiveVersion.compare("1.2", "1.10"), -1)
        XCTAssertTrue(ArchiveVersion.isValid("27.3"))
        XCTAssertFalse(ArchiveVersion.isValid(""))
        XCTAssertFalse(ArchiveVersion.isValid(".27"))
        XCTAssertFalse(ArchiveVersion.isValid("27."))
        XCTAssertFalse(ArchiveVersion.isValid("abc"))
    }

    // MARK: - 只提取 iPhoneOS.sdk

    func testSDKPathFilterOnlyMatchesIPhoneOSSDK() {
        let filter = SDKPathFilter.iPhoneOSSDK
        XCTAssertTrue(filter.matches(
            "Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/usr/include/stdio.h"
        ))
        XCTAssertTrue(filter.matches(
            "Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk/usr/include/stdio.h"
        ) == false)
        XCTAssertFalse(filter.matches(
            "Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/usr/include/stdio.h"
        ))
        XCTAssertFalse(filter.matches("Xcode.app/Contents/MacOS/Xcode"))
        XCTAssertFalse(filter.matches("iPhoneOS.sdk-not-really/foo.h"))
    }

    func testSDKPathFilterStripsPrefixAndRejectsTraversal() {
        let filter = SDKPathFilter.iPhoneOSSDK
        XCTAssertEqual(
            filter.destinationRelativePath(
                for: "Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/SDKSettings.json"
            ),
            "iPhoneOS.sdk/SDKSettings.json"
        )
        XCTAssertEqual(
            filter.destinationRelativePath(
                for: "./Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/usr/include/stdio.h"
            ),
            "iPhoneOS.sdk/usr/include/stdio.h"
        )
        XCTAssertNil(filter.destinationRelativePath(
            for: "Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/../../../../etc/passwd"
        ))
        XCTAssertNil(filter.destinationRelativePath(
            for: "Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk/System/../../../escape"
        ))
        let noStrip = SDKPathFilter(requiredComponent: "iPhoneOS.sdk", stripThroughComponent: false)
        XCTAssertEqual(
            noStrip.destinationRelativePath(for: "a/iPhoneOS.sdk/b"),
            "a/iPhoneOS.sdk/b"
        )
    }
}
