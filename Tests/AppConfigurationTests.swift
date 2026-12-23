import XCTest
@testable import ErrandPulse

final class AppConfigurationTests: XCTestCase {
    func testPlaceholderBundleIdentifiersMatchProjectSettings() {
        XCTAssertEqual(AppConfiguration.appBundleIdentifier, "com.example.errandpulse")
        XCTAssertEqual(AppConfiguration.widgetBundleIdentifier, "com.example.errandpulse.widget")
    }

    func testCloudKitAndAppGroupUsePlaceholderIdentifiers() {
        XCTAssertEqual(AppConfiguration.cloudKitContainerIdentifier, "iCloud.com.example.errandpulse")
        XCTAssertEqual(AppConfiguration.appGroupIdentifier, "group.com.example.errandpulse")
    }

    func testWidgetBundleIdentifierIsScopedToTheApp() {
        XCTAssertTrue(
            AppConfiguration.widgetBundleIdentifier.hasPrefix("\(AppConfiguration.appBundleIdentifier).")
        )
    }

    func testHostAppUsesConfiguredBundleIdentifier() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, AppConfiguration.appBundleIdentifier)
    }
}
