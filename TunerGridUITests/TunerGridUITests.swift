import XCTest

final class TunerGridUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testOnboardingAppearsWhenUnauthenticated() {
        let serverField = app.textFields["serverURLField"]
        XCTAssertTrue(serverField.waitForExistence(timeout: 5))
    }

    func testConnectButtonExistsOnOnboarding() {
        let button = app.buttons["connectButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
    }

    func testOnboardingFieldsExist() {
        XCTAssertTrue(app.textFields["serverURLField"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["usernameField"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["passwordField"].waitForExistence(timeout: 5))
    }
}
