import AppKit
import SwiftUI
import XCTest
@testable import MunasibSuiteUI

final class MunasibSuiteUITests: XCTestCase {
    func testLayoutTokens() {
        XCTAssertEqual(Corner.panel, 22)
        XCTAssertEqual(Corner.control, 14)
        XCTAssertEqual(Corner.inner, 10)
        XCTAssertEqual(Hit.compact, 28)
        XCTAssertEqual(Hit.small, 30)
        XCTAssertEqual(Hit.regular, 34)
        XCTAssertEqual(Hit.bar, 34)
        XCTAssertEqual(Hit.row, 40)
        XCTAssertEqual(Space.panel, 14)
        XCTAssertEqual(Space.edge, 20)
    }

    func testBrandSolidRGBPalette() throws {
        func rgb(_ color: Color) throws -> (Int, Int, Int) {
            let srgb = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
            return (
                Int((srgb.redComponent * 255).rounded()),
                Int((srgb.greenComponent * 255).rounded()),
                Int((srgb.blueComponent * 255).rounded())
            )
        }

        XCTAssertEqual(try rgb(BrandSolid.olive).0, 39)
        XCTAssertEqual(try rgb(BrandSolid.olive).1, 60)
        XCTAssertEqual(try rgb(BrandSolid.olive).2, 35)
        XCTAssertEqual(try rgb(BrandSolid.citron).0, 239)
        XCTAssertEqual(try rgb(BrandSolid.citron).1, 242)
        XCTAssertEqual(try rgb(BrandSolid.citron).2, 139)
        XCTAssertEqual(try rgb(BrandSolid.lightSurface).0, 242)
        XCTAssertEqual(try rgb(BrandSolid.lightSurface).1, 244)
        XCTAssertEqual(try rgb(BrandSolid.lightSurface).2, 234)
        XCTAssertEqual(try rgb(BrandSolid.darkSurface).0, 32)
        XCTAssertEqual(try rgb(BrandSolid.darkSurface).1, 39)
        XCTAssertEqual(try rgb(BrandSolid.darkSurface).2, 30)
    }

    func testGlassPreferenceAndResolver() {
        XCTAssertEqual(GlassPreference.resolve("solid"), .solid)
        XCTAssertEqual(GlassPreference.resolve("glass"), .glass)
        XCTAssertEqual(GlassPreference.resolve(nil), .glass)
        XCTAssertEqual(GlassPreference.resolve("legacy"), .glass)

        let glass = GlassResolver(preference: .glass, scheme: .light, reduceTransparency: false, highContrast: false)
        XCTAssertFalse(glass.isSolid)
        XCTAssertFalse(glass.isDark)

        let solidViaPref = GlassResolver(preference: .solid, scheme: .dark, reduceTransparency: false, highContrast: true)
        XCTAssertTrue(solidViaPref.isSolid)
        XCTAssertTrue(solidViaPref.isDark)
        XCTAssertEqual(solidViaPref.rimWidth, 1.25)

        let solidViaA11y = GlassResolver(preference: .glass, scheme: .light, reduceTransparency: true, highContrast: false)
        XCTAssertTrue(solidViaA11y.isSolid)
    }

    func testSymbolMotionClassification() {
        XCTAssertEqual(SymbolMotion.classify("hand.raised"), .shutterPulse)
        XCTAssertEqual(SymbolMotion.classify("speaker.slash"), .rippleWave)
        XCTAssertEqual(SymbolMotion.classify("stop.fill"), .shutterPulse)
        XCTAssertEqual(SymbolMotion.classify("play"), .shutterPulse)
        XCTAssertEqual(SymbolMotion.classify("pause"), .shutterPulse)
        XCTAssertEqual(SymbolMotion.classify("gearshape"), .turnClockwise)
        XCTAssertEqual(SymbolMotion.classify("dice"), .turnClockwise)
        XCTAssertEqual(SymbolMotion.classify("arrow.counterclockwise"), .turnCounterClockwise)
        XCTAssertEqual(SymbolMotion.classify("heart.fill"), .confirmPop)
    }

    func testSuiteIconMetrics() {
        XCTAssertEqual(SuiteIcon.settingsSymbol, "gearshape")
        XCTAssertEqual(SuiteIcon.toolbar, 14)
        XCTAssertEqual(SuiteIcon.toolbarFrame, 30)
        XCTAssertEqual(SuiteIcon.sidebar, 13.5)
        XCTAssertEqual(SuiteIcon.control, 13)
        XCTAssertEqual(SuiteIcon.row, 13.5)
        XCTAssertEqual(SuiteIcon.rowFrame, 18)
        XCTAssertEqual(SuiteIcon.menu, 13)
        XCTAssertEqual(SuiteIcon.hud, 14)
        XCTAssertEqual(SuiteIcon.checkmark, 12)
        XCTAssertEqual(SuiteIcon.chevron, 9.5)
        XCTAssertEqual(SuiteIcon.emptyState, 28)
    }
}

extension MunasibSuiteUITests {
    func testSupportSummaryIsAllowlisted() {
        let info = ["CFBundleShortVersionString":"2.1", "CFBundleVersion":"211", "path":"/private/example"]
        let summary = SuiteDiagnostics.summary(app: "Example", info: info,
            os: OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 0))
        XCTAssertEqual(summary, "Example 2.1 (build 211)\nmacOS 26.1.0")
    }

    func testSupportLink() {
        XCTAssertNotNil(SuiteDiagnostics.releasePage("https://example.org/downloads"))
        for invalid in ["http://example.org", "file:///tmp", "https://user@example.org", ""] {
            XCTAssertNil(SuiteDiagnostics.releasePage(invalid))
        }
    }
}

extension MunasibSuiteUITests {
    func testPreferencesImportIsSelectiveAndRunsOnce() {
        let source = UUID().uuidString, destination = UUID().uuidString
        let defaults = UserDefaults(suiteName: destination)!
        defer {
            defaults.removePersistentDomain(forName: source)
            defaults.removePersistentDomain(forName: destination)
        }
        defaults.setPersistentDomain(["appearance":"dark","glassStyle":"solid","hardware":true,"pet":"dog"], forName: source)
        defaults.setPersistentDomain(["appearance":"light"], forName: destination)
        func migrate() {
            SuitePreferenceImport.migrate(from: source, keys: ["pet"], destination: destination, defaults: defaults)
        }
        migrate()
        XCTAssertEqual(defaults.string(forKey: "appearance"), "light")
        XCTAssertEqual(defaults.string(forKey: "glassStyle"), "solid")
        XCTAssertNil(defaults.object(forKey: "hardware"))
        XCTAssertEqual(defaults.string(forKey: "pet"), "dog")
        defaults.removeObject(forKey: "pet")
        migrate()
        XCTAssertNil(defaults.object(forKey: "pet"))
        XCTAssertEqual(defaults.persistentDomain(forName: source)?["pet"] as? String, "dog")
    }
}
