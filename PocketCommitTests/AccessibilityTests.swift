import XCTest
import SwiftUI
@testable import PocketCommit

final class AccessibilityTests: XCTestCase {

    // MARK: 动态字体缩放

    func testScaleMonotonicAcrossSizes() {
        let sizes: [DynamicTypeSize] = [
            .xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
            .accessibility1, .accessibility2, .accessibility3,
            .accessibility4, .accessibility5,
        ]
        let scales = sizes.map { DynamicTypeScaling.scale(for: $0) }
        XCTAssertEqual(scales, scales.sorted(), "档位越大缩放系数必须越大")
        XCTAssertEqual(DynamicTypeScaling.scale(for: .large), 1.0, accuracy: 0.001)
    }

    func testScaledClampsToMaxAndFloor() {
        // 大字号封顶，避免图标撑爆工具栏
        XCTAssertEqual(DynamicTypeScaling.scaled(base: 40, for: .accessibility5,
                                                 maxValue: 64),
                       64, accuracy: 0.001)
        // 小字号不低于基准的 80%
        XCTAssertEqual(DynamicTypeScaling.scaled(base: 40, for: .xSmall),
                       40 * 0.82, accuracy: 0.001)
        // 默认档原样
        XCTAssertEqual(DynamicTypeScaling.scaled(base: 32, for: .large),
                       32, accuracy: 0.001)
        // 无上限时按系数放大
        XCTAssertEqual(DynamicTypeScaling.scaled(base: 10, for: .accessibility5),
                       21.6, accuracy: 0.001)
    }

    func testIsAccessibilitySize() {
        XCTAssertFalse(DynamicTypeScaling.isAccessibilitySize(.large))
        XCTAssertFalse(DynamicTypeScaling.isAccessibilitySize(.xxxLarge))
        XCTAssertTrue(DynamicTypeScaling.isAccessibilitySize(.accessibility1))
        XCTAssertTrue(DynamicTypeScaling.isAccessibilitySize(.accessibility5))
    }

    // MARK: VoiceOver 文案拼装

    func testJoinedDropsEmptyAndDuplicates() {
        XCTAssertEqual(
            AccessibilityText.joined(["未读", "修复登录", nil, "", "  ", "修复登录"]),
            "未读，修复登录")
        XCTAssertEqual(AccessibilityText.joined([nil, ""]), "")
        XCTAssertEqual(AccessibilityText.joined(["  标题  "]), "标题")
    }

    func testPercentClampsAndHandlesNonFinite() {
        XCTAssertEqual(AccessibilityText.percent(0), "0%")
        XCTAssertEqual(AccessibilityText.percent(0.456), "46%")
        XCTAssertEqual(AccessibilityText.percent(1), "100%")
        XCTAssertEqual(AccessibilityText.percent(1.7), "100%")
        XCTAssertEqual(AccessibilityText.percent(-0.2), "0%")
        XCTAssertEqual(AccessibilityText.percent(.nan), "0%")
        XCTAssertEqual(AccessibilityText.percent(.infinity), "0%")
    }

    func testToggleValue() {
        XCTAssertEqual(AccessibilityText.toggleValue(isOn: true, on: "已收藏", off: "未收藏"),
                       "已收藏")
        XCTAssertEqual(AccessibilityText.toggleValue(isOn: false, on: "已收藏", off: "未收藏"),
                       "未收藏")
    }

    // MARK: 减弱动态效果

    func testMotionRespectsReduceMotion() {
        XCTAssertNil(ThemeMotion.animation(reduceMotion: true))
        XCTAssertNil(ThemeMotion.fade(reduceMotion: true))
        XCTAssertNotNil(ThemeMotion.animation(reduceMotion: false))
        XCTAssertNotNil(ThemeMotion.fade(reduceMotion: false))
    }
}
