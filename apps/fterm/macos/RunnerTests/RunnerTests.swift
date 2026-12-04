import Cocoa
import FlutterMacOS
import XCTest
@testable import fterm

class RunnerTests: XCTestCase {

  private func liveMainWindow() throws -> MainFlutterWindow {
    let window = try XCTUnwrap(
      NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first,
      "Expected MainFlutterWindow to be loaded by Runner host app"
    )
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    return window
  }

  func testMainWindowDisablesServerSideTitlebarDraggingAtIdleAndAfterClicks() throws {
    let window = try liveMainWindow()

    // WindowServer caches the titlebar drag region asynchronously from
    // `isMovable`, so `isMovable` must remain false at idle (not toggled
    // reactively inside `sendEvent`), otherwise clicking any top-bar tab
    // races WindowServer's armed drag region and moves the window.
    XCTAssertFalse(
      window.isMovable,
      "MainFlutterWindow must keep isMovable == false at idle so macOS WindowServer does not arm a server-side titlebar drag region over tabs"
    )
    XCTAssertFalse(window.isMovableByWindowBackground)

    // Verify AppKit does not treat top-bar tab positions as native window-drag
    // hits prior to any mouse-down event.
    let shouldDragSelector = NSSelectorFromString("_shouldStartWindowDragForEvent:")
    if window.responds(to: shouldDragSelector) {
      typealias ShouldDragIMP = @convention(c) (AnyObject, Selector, NSEvent) -> Bool
      let shouldDrag = unsafeBitCast(
        window.method(for: shouldDragSelector),
        to: ShouldDragIMP.self
      )
      let tabBarY = window.frame.height - 14.0
      for x in [90.0, 200.0, 350.0, 520.0] {
        let downEvent = try XCTUnwrap(
          NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: x, y: tabBarY),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
          )
        )
        XCTAssertFalse(
          shouldDrag(window, shouldDragSelector, downEvent),
          "AppKit must not arm native titlebar dragging at top-bar point (\(x), \(tabBarY))"
        )
      }
    }

    // Clicking and releasing in the top tab bar must not re-enable server-side
    // dragging afterward.
    let clickPoint = NSPoint(x: 120.0, y: window.frame.height - 14.0)
    let now = ProcessInfo.processInfo.systemUptime
    let down = try XCTUnwrap(
      NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: clickPoint,
        modifierFlags: [],
        timestamp: now,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 10,
        clickCount: 1,
        pressure: 1.0
      )
    )
    let up = try XCTUnwrap(
      NSEvent.mouseEvent(
        with: .leftMouseUp,
        location: clickPoint,
        modifierFlags: [],
        timestamp: now + 0.01,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 11,
        clickCount: 1,
        pressure: 0.0
      )
    )
    window.sendEvent(down)
    window.sendEvent(up)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    XCTAssertFalse(
      window.isMovable,
      "leftMouseUp must not restore isMovable = true and re-arm WindowServer titlebar dragging"
    )

    // Losing key status must also keep server-side titlebar dragging disabled.
    window.resignKey()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    XCTAssertFalse(
      window.isMovable,
      "resignKey() must not restore isMovable = true"
    )

    // Programmatic frame updates must continue to work with isMovable == false.
    let originalFrame = window.frame
    let nudgedFrame = NSRect(
      x: originalFrame.origin.x + 12.0,
      y: originalFrame.origin.y,
      width: originalFrame.size.width,
      height: originalFrame.size.height
    )
    window.setFrame(nudgedFrame, display: false)
    XCTAssertEqual(window.frame.origin.x, nudgedFrame.origin.x, accuracy: 1.0)
    window.setFrame(originalFrame, display: false)
  }

}
