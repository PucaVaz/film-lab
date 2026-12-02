import VelariumCore
import XCTest

/// End-to-end walk through the iPhone app. Launched with `-uitest`, the app fills Volumen with a generated
/// RGB image (first) and an 8-bit gray image (second), and skips the camera.
@MainActor
final class VelariumUITests: XCTestCase {
    private static let timeout: TimeInterval = 15
    private static let colourShotIndex = 0
    private static let grayShotIndex = 1
    private static let sliderPosition: CGFloat = 0.7
    private static let resultCaptionPrefix = "Resultado ·"
    private static let emptyPanelValue = "vazio"
    private static let menuScrollAttempts = 4

    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
    }

    // MARK: Tests

    func testCameraScreenFilmChoice() {
        let filmName = app.buttons["film-name"]
        XCTAssertTrue(filmName.waitForExistence(timeout: Self.timeout))
        XCTAssertEqual(filmName.label, FilmStock.default.name.uppercased())
        screenshot("01 câmera")

        app.buttons["film-grid-button"].tap()
        let otherStock = FilmStock.grid.first { $0 != FilmStock.default }!
        let gridCell = app.buttons["grid-\(otherStock.id)"]
        XCTAssertTrue(gridCell.waitForExistence(timeout: Self.timeout))
        screenshot("02 grade de filmes")
        gridCell.tap()
        XCTAssertEqual(filmName.label, otherStock.name.uppercased())
        screenshot("03 filme escolhido na grade")

        app.otherElements["viewfinder"].swipeLeft()
        let next = FilmStock.all[(FilmStock.all.firstIndex(of: otherStock)! + 1) % FilmStock.all.count]
        XCTAssertTrue(waitForLabel(filmName, equals: next.name.uppercased()))
        screenshot("04 filme trocado com swipe")

        app.buttons["shutter"].tap()
        XCTAssertTrue(filmName.exists, "o obturador sem câmera não pode derrubar o app")
    }

    func testOfficinaFilmTab() {
        openShot(Self.colourShotIndex)
        screenshot("05 officina filme")

        let otherStock = FilmStock.all.first { $0 != FilmStock.none }!
        let stockButton = app.buttons["stock-\(otherStock.id)"]
        XCTAssertTrue(stockButton.waitForExistence(timeout: Self.timeout))
        stockButton.tap()
        let exposure = app.sliders["film-slider-Exposição"]
        XCTAssertTrue(exposure.waitForExistence(timeout: Self.timeout))
        exposure.adjust(toNormalizedSliderPosition: Self.sliderPosition)
        screenshot("06 officina filme \(otherStock.name) com exposição alterada")
    }

    func testEveryOperationOnColourImage() {
        openShot(Self.colourShotIndex)
        openToolsTab()
        for (index, operation) in Operations.all.enumerated() {
            select(operation)
            moveFirstControl(of: operation)
            assertResultAppears(for: operation)
            if operation.showsHistograms {
                XCTAssertTrue(app.descendants(matching: .any)["histogram-original"].waitForExistence(timeout: Self.timeout))
                XCTAssertTrue(app.descendants(matching: .any)["histogram-result"].waitForExistence(timeout: Self.timeout))
            }
            // Splits show all three channels; the Laplacian shows its scaled Laplacian next to the result.
            let extraCount = ["rgb": 3, "hsv": 3, "laplacian": 1][operation.id] ?? 0
            for i in 0..<extraCount {
                XCTAssertTrue(app.descendants(matching: .any)["extra-\(i)-image"].waitForExistence(timeout: Self.timeout),
                              "\(operation.name) devia mostrar a imagem extra \(i)")
            }
            screenshot(String(format: "1%02d cor %@", index, operation.name))
        }
    }

    func testColourOnlyOperationsOnGrayImage() {
        openShot(Self.grayShotIndex)
        openToolsTab()
        for operation in Operations.all where !operation.worksOnGray {
            select(operation)
            let message = app.staticTexts["needs-colour"]
            XCTAssertTrue(message.waitForExistence(timeout: Self.timeout), "\(operation.name) devia pedir imagem colorida")
            XCTAssertTrue(message.label.contains("precisa de uma imagem colorida"))
            XCTAssertEqual(app.descendants(matching: .any)["result-image"].value as? String, Self.emptyPanelValue)
            for parameter in operation.parameters {
                XCTAssertFalse(app.descendants(matching: .any)["param-\(parameter.id)"].exists,
                               "\(operation.name) não devia mostrar controles numa imagem cinza")
            }
            screenshot("2 cinza \(operation.name)")
        }
        let grayOperation = Operations.all.first { $0.worksOnGray }!
        select(grayOperation)
        assertResultAppears(for: grayOperation)
        screenshot("2 cinza \(grayOperation.name)")
    }

    // MARK: Navigation

    private func openShot(_ index: Int) {
        let volumen = app.buttons["volumen-button"]
        XCTAssertTrue(volumen.waitForExistence(timeout: Self.timeout))
        volumen.tap()
        let thumbnails = app.buttons.matching(identifier: "shot-thumbnail")
        XCTAssertTrue(thumbnails.element(boundBy: index).waitForExistence(timeout: Self.timeout))
        screenshot("volumen")
        thumbnails.element(boundBy: index).tap()
        XCTAssertTrue(app.descendants(matching: .any)["officina-tab"].waitForExistence(timeout: Self.timeout))
    }

    private func openToolsTab() {
        let tabs = app.descendants(matching: .any)["officina-tab"]
        tabs.buttons["Ferramentas"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["op-picker"].waitForExistence(timeout: Self.timeout))
    }

    private func select(_ operation: any ImageOperation) {
        let label = !operation.worksOnGray ? "\(operation.name) (só colorida)"
            : !operation.worksOnColour ? "\(operation.name) (só cinza)" : operation.name
        app.buttons["op-picker"].tap()
        let item = revealMenuItem(label)
        XCTAssertTrue(item.exists, "item \(label) não está no menu")
        item.tap()
        XCTAssertTrue(waitForLabel(app.buttons["op-picker"], contains: operation.name))
    }

    /// The menu opens scrolled to the current op and only loads the rows on screen, so items far
    /// above or below have to be scrolled into view first.
    private func revealMenuItem(_ label: String) -> XCUIElement {
        // The row's label is the name followed by the summary subtitle.
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        let menu = app.collectionViews.firstMatch
        guard menu.waitForExistence(timeout: Self.timeout) else { return item }
        for _ in 0..<Self.menuScrollAttempts where !item.exists { menu.swipeDown() }
        for _ in 0..<Self.menuScrollAttempts where !item.exists { menu.swipeUp() }
        return item
    }

    /// Sliders go to 70 %; segmented choices switch to their second option.
    private func moveFirstControl(of operation: any ImageOperation) {
        guard let parameter = operation.parameters.first else { return }
        let identifier = "param-\(parameter.id)"
        if parameter.choices != nil {
            let control = app.segmentedControls[identifier]
            XCTAssertTrue(control.waitForExistence(timeout: Self.timeout), "\(identifier) de \(operation.name)")
            control.buttons.element(boundBy: 1).tap()
        } else {
            let slider = app.sliders[identifier]
            XCTAssertTrue(slider.waitForExistence(timeout: Self.timeout), "\(identifier) de \(operation.name)")
            slider.adjust(toNormalizedSliderPosition: Self.sliderPosition)
        }
    }

    private func assertResultAppears(for operation: any ImageOperation) {
        let caption = app.staticTexts["result-caption"]
        XCTAssertTrue(waitForLabel(caption, contains: Self.resultCaptionPrefix), "\(operation.name) sem resultado")
        let image = app.descendants(matching: .any)["result-image"]
        XCTAssertNotEqual(image.value as? String, Self.emptyPanelValue, "\(operation.name) sem imagem")
        print("TIMING \(operation.name): \(caption.label)")
    }

    // MARK: Helpers

    private func waitForLabel(_ element: XCUIElement, equals text: String) -> Bool {
        wait(for: element, predicate: NSPredicate(format: "label == %@", text))
    }

    private func waitForLabel(_ element: XCUIElement, contains text: String) -> Bool {
        wait(for: element, predicate: NSPredicate(format: "label CONTAINS %@", text))
    }

    private func wait(for element: XCUIElement, predicate: NSPredicate) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: Self.timeout) == .completed
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
