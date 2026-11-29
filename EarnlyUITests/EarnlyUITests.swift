import XCTest

final class EarnlyUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ fixture: String? = nil, skipOnboarding: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        var args = ["-earnly-no-latency", "-earnly-fresh-defaults"]
        if skipOnboarding { args.append("-earnly-skip-onboarding") }
        if let fixture { args += ["-earnly-fixture", fixture] }
        app.launchArguments = args
        app.launch()
        return app
    }

    func testOnboardingReachesToday() {
        let app = launch(skipOnboarding: false)
        app.buttons["Get started"].tap()
        app.buttons["Continue"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "SAT")).firstMatch.tap()
        app.buttons["Continue"].tap()
        app.buttons["Continue"].tap()
        app.buttons["Allow Screen Time access"].tap()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 3))
        app.buttons["Continue"].tap()
        app.buttons["Choose apps"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Start using Earnly"].waitForExistence(timeout: 3))
        app.buttons["Start using Earnly"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.bank"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.status"].label.contains("Unlocked"))
    }

    func testResetLocalDataRequiresConfirmationAndReturnsToOnboarding() {
        let app = launch("allowanceActiveWithHistory")
        app.tabBars.buttons["Settings"].tap()
        let tools = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Development tools")).firstMatch
        if !tools.isHittable { app.swipeUp() }
        XCTAssertTrue(tools.isHittable)
        tools.tap()

        let reset = app.buttons["Reset local data"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        reset.tap()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(reset.exists)
        reset.tap()
        app.buttons["Erase Earnly data"].tap()

        XCTAssertTrue(app.buttons["Get started"].waitForExistence(timeout: 3))
    }

    func testRestrictedStateOffersPractice() {
        let app = launch("thresholdReached")
        XCTAssertTrue(app.buttons["dashboard.practice"].waitForExistence(timeout: 3))
    }

    func testPracticeAnswerFlow() {
        let app = launch("thresholdReached")
        app.buttons["dashboard.practice"].tap()
        XCTAssertTrue(app.staticTexts["Question 1 of 10"].waitForExistence(timeout: 3))
        app.buttons["Choice C: 7"].tap()
        app.buttons["Check answer"].tap()
        XCTAssertTrue(app.staticTexts["Correct"].waitForExistence(timeout: 2))
    }

    func testInterruptedPracticeResumes() {
        let app = launch("interruptedPractice")
        XCTAssertTrue(app.staticTexts["Question 5 of 10"].waitForExistence(timeout: 3))
    }

    func testBundledPassageAndChartRenderOffline() {
        let app = launch("practiceExhibit")
        XCTAssertTrue(app.staticTexts["practice.passage"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Water temperature after 15 minutes"].exists)
        let answer = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Foam")).firstMatch
        if !answer.isHittable { app.swipeUp() }
        XCTAssertTrue(answer.exists)
    }

    func testApplicationLaunchPerformance() {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments = ["-earnly-demo", "-earnly-fresh-defaults"]
            app.launch()
        }
    }

    func testReleaseFailureOffersRetryWithoutRepeatingQuestions() {
        let app = launch("releaseFailure")
        XCTAssertTrue(app.staticTexts["Time earned. Access wasn't restored."].waitForExistence(timeout: 3))
        app.buttons["Try again"].tap()
        XCTAssertTrue(app.staticTexts["10 minutes earned"].waitForExistence(timeout: 3))
    }
}
