import XCTest
@testable import MunasibSuiteUI

final class ReleaseTests: XCTestCase {
    func testStableUpdate() throws {
        let release = SuiteRelease(tag_name: "v2.10", draft: false, prerelease: false, assets: [.init(name: "StillFrame-2.10.dmg")])
        XCTAssertEqual(try release.available(for: "StillFrame", current: "2.9.1"), "2.10")
        XCTAssertNil(try release.available(for: "StillFrame", current: "2.10.0"))
        XCTAssertNil(try release.available(for: "StillFrame", current: "3.0"))
        XCTAssertThrowsError(try release.available(for: "Desktudio", current: "2.1"))
    }
    func testRejectsPreviewAndInvalidVersions() {
        for tag in ["1", "2.3.0.1", "3.0-beta", "2..3", "2.-1", "02.1", "3.0/other"] {
            XCTAssertNil(SuiteRelease.version(tag))
        }
        for flags in [(true, false), (false, true)] {
            let preview = SuiteRelease(tag_name: "v2.3", draft: flags.0, prerelease: flags.1, assets: [.init(name:"Desktudio-2.3.dmg")])
            XCTAssertThrowsError(try preview.available(for: "Desktudio", current:"2.2"))
        }
    }
    func testOnlyDistributionIDs() {
        XCTAssertNil(SuiteRelease.repository(nil))
        XCTAssertNil(SuiteRelease.repository("local.desktudio"))
        XCTAssertEqual(SuiteRelease.repository("io.github.munasibapurbo.stillframe"), "StillFrame")
    }
}
