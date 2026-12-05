import XCTest
@testable import PepoMote

final class GamePadOverlayEditorTests: XCTestCase {
    func testMovedAndEnlargedControlStaysInsideCanvas() {
        let canvas = CGSize(width: 800, height: 360)
        let button = CGRect(x: 650, y: 200, width: 60, height: 60)
        let placement = GamePadOverlayPlacement(x: 1, y: -1, scale: 1.5)
            .constrained(base: button, canvas: canvas)
        let offset = placement.offset(in: canvas)
        XCTAssertEqual(button.midX + offset.width + 45, 800, accuracy: 0.001)
        XCTAssertEqual(button.midY + offset.height - 45, 44, accuracy: 0.001)
    }

    func testControlsSaveIndependentlyAndReset() throws {
        let suite = "GamePadOverlayEditorTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let editor = GamePadOverlayEditor(defaults: defaults)
        let custom = GamePadOverlayPlacement(x: -0.2, y: -0.1, scale: 1.2)
        editor.set(custom, for: .button(Btn.a))
        editor.finish()

        let reopened = GamePadOverlayEditor(defaults: defaults)
        XCTAssertEqual(reopened.placement(for: .button(Btn.a)), custom)
        XCTAssertEqual(reopened.placement(for: .button(Btn.b)), GamePadOverlayPlacement())
        XCTAssertEqual(reopened.placement(for: .leftStick), GamePadOverlayPlacement())
        reopened.reset()
        XCTAssertEqual(GamePadOverlayEditor(defaults: defaults).placement(for: .button(Btn.a)),
                       GamePadOverlayPlacement())
    }
}
