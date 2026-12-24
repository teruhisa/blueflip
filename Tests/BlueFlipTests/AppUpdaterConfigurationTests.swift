import CryptoKit
import Foundation
import XCTest
@testable import BlueFlip

final class AppUpdaterConfigurationTests: XCTestCase {
    private var sampleValidPublicKey: String {
        Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
    }

    func testValidConfigurationIsRecognized() {
        let config = AppUpdaterConfiguration(
            bundleIdentifier: "io.github.teruhisa.blueflip",
            infoDictionary: [
                "SUFeedURL": "https://github.com/teruhisa/blueflip/releases/latest/download/appcast.xml",
                "SUPublicEDKey": sampleValidPublicKey,
                "CFBundleShortVersionString": "1.2.3",
                "CFBundleVersion": "42",
            ]
        )

        XCTAssertTrue(config.isConfigured)
        XCTAssertEqual(config.displayVersion, "v1.2.3 (42)")
        XCTAssertEqual(
            config.feedURL?.absoluteString,
            "https://github.com/teruhisa/blueflip/releases/latest/download/appcast.xml"
        )
    }

    func testRejectsMissingOrInvalidSigningKey() {
        let baseInfo: [String: Any] = [
            "SUFeedURL": "https://github.com/teruhisa/blueflip/releases/latest/download/appcast.xml",
        ]

        XCTAssertFalse(AppUpdaterConfiguration(bundleIdentifier: "io.github.teruhisa.blueflip", infoDictionary: baseInfo).isConfigured)

        var emptyKey = baseInfo
        emptyKey["SUPublicEDKey"] = "   "
        XCTAssertFalse(AppUpdaterConfiguration(bundleIdentifier: "io.github.teruhisa.blueflip", infoDictionary: emptyKey).isConfigured)

        var badBase64 = baseInfo
        badBase64["SUPublicEDKey"] = "not!valid!base64"
        XCTAssertFalse(AppUpdaterConfiguration(bundleIdentifier: "io.github.teruhisa.blueflip", infoDictionary: badBase64).isConfigured)

        var wrongLength = baseInfo
        wrongLength["SUPublicEDKey"] = Data(repeating: 0xAB, count: 16).base64EncodedString()
        XCTAssertFalse(AppUpdaterConfiguration(bundleIdentifier: "io.github.teruhisa.blueflip", infoDictionary: wrongLength).isConfigured)
    }

    func testRejectsNonHTTPSFeedAndMissingBundleIdentifier() {
        let key = sampleValidPublicKey

        let httpFeed = AppUpdaterConfiguration(
            bundleIdentifier: "io.github.teruhisa.blueflip",
            infoDictionary: [
                "SUFeedURL": "http://github.com/teruhisa/blueflip/releases/latest/download/appcast.xml",
                "SUPublicEDKey": key,
            ]
        )
        XCTAssertFalse(httpFeed.isConfigured)

        let nilBundleId = AppUpdaterConfiguration(
            bundleIdentifier: nil,
            infoDictionary: [
                "SUFeedURL": "https://github.com/teruhisa/blueflip/releases/latest/download/appcast.xml",
                "SUPublicEDKey": key,
            ]
        )
        XCTAssertFalse(nilBundleId.isConfigured)
    }

    func testRepositoryInfoPlistIsValidForSparkle() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // BlueFlipTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        let plistURL = repoRoot.appendingPathComponent("Resources/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )

        let bundleId = try XCTUnwrap(plist["CFBundleIdentifier"] as? String)
        let config = AppUpdaterConfiguration(bundleIdentifier: bundleId, infoDictionary: plist)
        XCTAssertTrue(config.isConfigured, "Resources/Info.plist should have a valid HTTPS SUFeedURL and 32-byte SUPublicEDKey")
    }
}
