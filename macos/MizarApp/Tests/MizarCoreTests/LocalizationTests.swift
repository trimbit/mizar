import Foundation
import XCTest
@testable import MizarCore

final class LocalizationTests: XCTestCase {
    func testEnglishAndSimplifiedChineseResources() throws {
        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources")
        func table(_ language: String, _ name: String) throws -> [String: String] {
            let data = try Data(contentsOf: resources.appendingPathComponent("\(language).lproj/\(name).strings"))
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        }

        for name in ["Localizable", "InfoPlist"] {
            let en = try table("en", name)
            let zh = try table("zh-Hans", name)
            XCTAssertEqual(Set(en.keys), Set(zh.keys))
            for (key, value) in en {
                let translation = try XCTUnwrap(zh[key])
                XCTAssertFalse(translation.isEmpty)
                XCTAssertEqual(value.components(separatedBy: "%@").count,
                               translation.components(separatedBy: "%@").count, key)
            }
        }

        for (language, title, count) in [("en", "Running", "Streaming (3)"), ("zh-Hans", "运行中", "串流中 (3)")] {
            let bundle = try XCTUnwrap(Bundle(url: resources.appendingPathComponent("\(language).lproj")))
            XCTAssertEqual(MizarStrings.localized("Running", arguments: [], in: bundle), title)
            XCTAssertEqual(MizarStrings.localized("Streaming (%@)", arguments: ["3"], in: bundle), count)
        }
        XCTAssertEqual(NetworkEndpointKind.lan.key, "lan")
    }
}
