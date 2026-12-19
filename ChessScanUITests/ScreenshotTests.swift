import XCTest

/// Walks through the main screens and attaches a screenshot of each (CI uploads them so the layout can be checked without a phone).
final class ScreenshotTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }

    private func tapButton(_ label: String, timeout: TimeInterval = 5) {
        let b = app.buttons[label].firstMatch
        if b.waitForExistence(timeout: timeout) { b.tap() } else { XCTFail("no button \(label)"); shot("missing-\(label)") }
    }

    private func tapRow(_ title: String) {
        let b = app.buttons.containing(.staticText, identifier: title).firstMatch
        if b.waitForExistence(timeout: 5) { b.tap() } else { XCTFail("no row \(title)"); shot("missing-\(title)") }
    }

    func testTour() {
        sleep(2)
        shot("00-whats-new")
        let gotIt = app.buttons["Got it"].firstMatch
        if gotIt.waitForExistence(timeout: 5) { gotIt.tap() }
        sleep(4)
        shot("01-main")

        tapButton("Train"); sleep(1); shot("02-train-menu")
        tapRow("Mixed puzzles"); sleep(2); shot("03-puzzle")
        tapButton("Hint"); sleep(1); shot("04-puzzle-hint")
        tapButton("Show solution"); sleep(1); shot("05-puzzle-solution")

        tapButton("Other training"); sleep(1)
        tapRow("Rook ending: Lucena position"); sleep(2); shot("06-drill")
        tapButton("Other training"); sleep(1)
        tapRow("Find the best move"); sleep(5); shot("07-quiz")
        tapButton("Other training"); sleep(1)
        tapRow("Name the opening"); sleep(2); shot("08-cards")
        tapButton("Back to my board"); sleep(1)

        tapButton("Learn"); sleep(1); shot("09-learn-menu")
        tapButton("Close"); sleep(1)

        tapButton("Online"); sleep(1); shot("10-online-menu")
        tapButton("Close"); sleep(1)

        tapButton("New game"); sleep(1); shot("11-new-game")
        tapButton("Close"); sleep(1)

        tapButton("Settings"); sleep(1); shot("12-settings")
        tapButton("Done"); sleep(1)

        tapButton("Edit board"); sleep(1); shot("13-editor")
        tapButton("Cancel"); sleep(1)

        tapButton("Scan photo"); sleep(1); shot("14-scan")
        tapButton("Cancel"); sleep(1)
        shot("15-main-again")
    }
}
