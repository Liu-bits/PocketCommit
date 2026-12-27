import XCTest
@testable import PocketCommit

final class SymbolOutlineTests: XCTestCase {

    func testSwiftSymbols() {
        let source = """
        import SwiftUI

        // class FakeCommentedOut {}
        struct ContentView: View {
            var body: some View { Text("hi") }
        }

        protocol Drawable {
            func draw()
        }

        enum Mode {
            case preview, code
        }

        final class Store {
            func load() {}
            class func shared() {}
        }

        extension Store {
            func save() {}
        }
        """
        let symbols = SymbolOutline.parse(source: source, language: "swift")
        XCTAssertEqual(symbols.map(\.name),
                       ["ContentView", "Drawable", "draw", "Mode", "Store",
                        "load", "shared", "Store", "save"])
        XCTAssertEqual(symbols.map(\.kind),
                       [.struct, .protocol, .function, .enum, .class,
                        .function, .function, .extension, .function])
        XCTAssertEqual(symbols.first?.line, 4)
        XCTAssertFalse(symbols.contains { $0.name == "FakeCommentedOut" })
    }

    func testPythonSymbols() {
        let source = """
        # class CommentedOut:
        import os

        class Greeter:
            def greet(self, name):
                return f"hi {name}"

            async def fetch(self):
                pass

        def main():
            pass
        """
        let symbols = SymbolOutline.parse(source: source, language: "python")
        XCTAssertEqual(symbols.map(\.name), ["Greeter", "greet", "fetch", "main"])
        XCTAssertEqual(symbols.map(\.kind), [.class, .function, .function, .function])
        XCTAssertEqual(symbols.first?.line, 4)
    }

    func testJavaScriptAndTypeScriptSymbols() {
        let source = """
        // function commentedOut() {}
        export class Counter {
          increment() {
            this.count += 1;
          }
        }

        function reset() {}

        const double = (x) => x * 2;
        """
        let symbols = SymbolOutline.parse(source: source, language: "javascript")
        XCTAssertEqual(symbols.map(\.name), ["Counter", "increment", "reset", "double"])
        XCTAssertEqual(symbols.first?.kind, .class)

        let ts = """
        interface Shape {
          area(): number;
        }
        type ID = string;
        enum Color { Red, Green }
        """
        let tsSymbols = SymbolOutline.parse(source: ts, language: "typescript")
        XCTAssertEqual(tsSymbols.map(\.name), ["Shape", "ID", "Color"])
        XCTAssertEqual(tsSymbols.map(\.kind), [.interface, .type, .enum])
    }

    func testGoAndRustSymbols() {
        let go = """
        package main

        type Server struct {
        }

        func (s *Server) Start() {}

        func main() {}
        """
        let goSymbols = SymbolOutline.parse(source: go, language: "go")
        XCTAssertEqual(goSymbols.map(\.name), ["Server", "Start", "main"])
        XCTAssertEqual(goSymbols.first?.kind, .struct)

        let rust = """
        pub struct Point {
            x: f64,
        }

        impl Point {
            pub fn new() -> Self { todo!() }
        }

        trait Drawable {
            fn draw(&self);
        }
        """
        let rustSymbols = SymbolOutline.parse(source: rust, language: "rust")
        XCTAssertEqual(rustSymbols.map(\.name), ["Point", "Point", "new", "Drawable", "draw"])
        XCTAssertEqual(rustSymbols.map(\.kind),
                       [.struct, .extension, .function, .trait, .function])
    }

    func testEmptyAndUnknownLanguage() {
        XCTAssertTrue(SymbolOutline.parse(source: "", language: "swift").isEmpty)
        XCTAssertTrue(SymbolOutline.parse(source: "class Foo {}", language: "text").isEmpty)
        XCTAssertTrue(SymbolOutline.parse(source: "class Foo {}", language: "brainfuck").isEmpty)
        XCTAssertTrue(SymbolOutline.parse(source: "\n\n  \n", language: "python").isEmpty)
    }
}

final class AppSettingsTests: XCTestCase {

    /// 独立 suite，避免污染宿主 App 的真实设置
    private func makeSuite() throws -> (UserDefaults, String) {
        let name = "pocketcommit.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    func testDefaults() throws {
        let (defaults, name) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = AppSettings(defaults: defaults, appliesLanguage: false)
        XCTAssertEqual(settings.editorFontSize, 13)
        XCTAssertEqual(settings.themeMode, .system)
        XCTAssertEqual(settings.languageMode, .system)
    }

    func testPersistenceRoundTrip() throws {
        let (defaults, name) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = AppSettings(defaults: defaults, appliesLanguage: false)
        settings.editorFontSize = 18
        settings.themeMode = .dark
        settings.languageMode = .english

        XCTAssertEqual(defaults.double(forKey: AppSettings.editorFontSizeKey), 18)
        XCTAssertEqual(defaults.string(forKey: AppSettings.themeModeKey), "dark")
        XCTAssertEqual(defaults.string(forKey: AppSettings.languageModeKey), "en")

        let reloaded = AppSettings(defaults: defaults, appliesLanguage: false)
        XCTAssertEqual(reloaded.editorFontSize, 18)
        XCTAssertEqual(reloaded.themeMode, .dark)
        XCTAssertEqual(reloaded.languageMode, .english)
    }

    func testFontSizeClamping() throws {
        let (defaults, name) = try makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = AppSettings(defaults: defaults, appliesLanguage: false)
        settings.editorFontSize = 99
        XCTAssertEqual(settings.editorFontSize, 20)
        XCTAssertEqual(defaults.double(forKey: AppSettings.editorFontSizeKey), 20)

        settings.editorFontSize = 1
        XCTAssertEqual(settings.editorFontSize, 11)
        XCTAssertEqual(defaults.double(forKey: AppSettings.editorFontSizeKey), 11)
    }

    func testRawValuesAndKeysAreStable() {
        // rawValue / 持久化键是已发布格式，改了会丢老用户设置
        XCTAssertEqual(ThemeMode.system.rawValue, "system")
        XCTAssertEqual(ThemeMode.light.rawValue, "light")
        XCTAssertEqual(ThemeMode.dark.rawValue, "dark")
        XCTAssertEqual(LanguageMode.system.rawValue, "system")
        XCTAssertEqual(LanguageMode.zhHans.rawValue, "zh-Hans")
        XCTAssertEqual(LanguageMode.english.rawValue, "en")

        for mode in ThemeMode.allCases {
            XCTAssertEqual(ThemeMode(rawValue: mode.rawValue), mode)
        }
        for mode in LanguageMode.allCases {
            XCTAssertEqual(LanguageMode(rawValue: mode.rawValue), mode)
        }

        XCTAssertEqual(AppSettings.editorFontSizeKey, "settings.editorFontSize")
        XCTAssertEqual(AppSettings.themeModeKey, "settings.themeMode")
        XCTAssertEqual(AppSettings.languageModeKey, "settings.languageMode")
        XCTAssertEqual(AppSettings.defaultEditorFontSize, 13)
        XCTAssertEqual(AppSettings.editorFontSizeRange, 11...20)
    }
}
