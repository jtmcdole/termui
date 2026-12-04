import Cocoa
import FlutterMacOS
import ObjectiveC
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
    let wasKey = window.isKeyWindow
    let originalFrame = window.frame
    defer {
      window.setFrame(originalFrame, display: false)
      if wasKey {
        window.makeKeyAndOrderFront(nil)
      }
    }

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
    if let method = class_getInstanceMethod(type(of: window), shouldDragSelector),
       let rawEncoding = method_getTypeEncoding(method),
       ["B24@0:8@16", "c24@0:8@16"].contains(String(cString: rawEncoding)) {
      typealias ShouldDragIMP = @convention(c) (AnyObject, Selector, NSEvent) -> ObjCBool
      let shouldDrag = unsafeBitCast(
        method_getImplementation(method),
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
          shouldDrag(window, shouldDragSelector, downEvent).boolValue,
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

    // Losing key status via normal AppKit focus transfer must also keep
    // server-side titlebar dragging disabled.
    let tempWindow = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
      styleMask: [.titled],
      backing: .buffered,
      defer: false
    )
    tempWindow.isReleasedWhenClosed = false
    tempWindow.makeKey()
    tempWindow.close()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    XCTAssertFalse(
      window.isMovable,
      "Losing key status must not restore isMovable = true"
    )

    // Programmatic frame updates must continue to work with isMovable == false.
    let nudgedFrame = NSRect(
      x: originalFrame.origin.x + 12.0,
      y: originalFrame.origin.y,
      width: originalFrame.size.width,
      height: originalFrame.size.height
    )
    window.setFrame(nudgedFrame, display: false)
    XCTAssertEqual(window.frame.origin.x, nudgedFrame.origin.x, accuracy: 1.0)
  }

  func testScreenParametersChangeClampsOffscreenWindowIntoVisibleFrame() throws {
    let window = try liveMainWindow()
    let originalFrame = window.frame
    defer {
      window.setFrame(originalFrame, display: false)
    }

    let rightmost = try XCTUnwrap(
      NSScreen.screens.max(by: { $0.frame.maxX < $1.frame.maxX })
        ?? window.screen
        ?? NSScreen.main,
      "Expected at least one active screen"
    )
    let visible = rightmost.visibleFrame
    let offscreenFrame = NSRect(
      x: visible.maxX - 40.0,
      y: visible.minY,
      width: originalFrame.size.width,
      height: originalFrame.size.height
    )
    window.setFrame(offscreenFrame, display: false)
    XCTAssertGreaterThan(window.frame.maxX, visible.maxX)

    NotificationCenter.default.post(
      name: NSApplication.didChangeScreenParametersNotification,
      object: NSApp
    )
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

    XCTAssertLessThanOrEqual(
      window.frame.maxX,
      visible.maxX + 1.0,
      "Display reconfiguration must clamp a non-movable window back into the visible work area"
    )
    XCTAssertGreaterThanOrEqual(window.frame.minX, visible.minX - 1.0)
    XCTAssertFalse(window.isMovable)
  }

  func testCtrlCmdLeftMouseDownTriggersPerformDragWhenGestureEnabled() throws {
    final class MouseDownSpyView: NSView {
      var mouseDownCount = 0

      override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
      }

      override func mouseDown(with event: NSEvent) {
        mouseDownCount += 1
      }
    }

    final class DragSpyWindow: MainFlutterWindow {
      var dragEvents: [NSEvent] = []

      override func performDrag(with event: NSEvent) {
        dragEvents.append(event)
      }
    }

    let defaults = UserDefaults.standard
    let previousValue = defaults.object(forKey: "NSWindowShouldDragOnGesture")
    defer {
      if let previousValue {
        defaults.set(previousValue, forKey: "NSWindowShouldDragOnGesture")
      } else {
        defaults.removeObject(forKey: "NSWindowShouldDragOnGesture")
      }
    }

    let window = DragSpyWindow(
      contentRect: NSRect(x: 120, y: 120, width: 480, height: 320),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    let spyView = MouseDownSpyView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
    window.contentView = spyView
    window.isReleasedWhenClosed = false
    window.isMovable = false
    window.isMovableByWindowBackground = false
    window.makeKeyAndOrderFront(nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    defer { window.close() }

    func makeMouseDown(
      at point: NSPoint,
      modifiers: NSEvent.ModifierFlags
    ) throws -> NSEvent {
      try XCTUnwrap(
        NSEvent.mouseEvent(
          with: .leftMouseDown,
          location: point,
          modifierFlags: modifiers,
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber,
          context: nil,
          eventNumber: 42,
          clickCount: 1,
          pressure: 1.0
        )
      )
    }

    let contentPoint = NSPoint(x: 240, y: 160)

    // With NSWindowShouldDragOnGesture enabled, Ctrl+Cmd+LeftMouseDown invokes
    // performDrag(with:) and does not forward the click to content views.
    defaults.set(true, forKey: "NSWindowShouldDragOnGesture")
    window.sendEvent(try makeMouseDown(at: contentPoint, modifiers: [.control, .command]))
    XCTAssertEqual(window.dragEvents.count, 1)
    XCTAssertEqual(spyView.mouseDownCount, 0)
    XCTAssertFalse(window.isMovable)

    // Caps Lock must not break Ctrl+Cmd gesture dragging.
    window.sendEvent(
      try makeMouseDown(at: contentPoint, modifiers: [.control, .command, .capsLock])
    )
    XCTAssertEqual(window.dragEvents.count, 2)
    XCTAssertEqual(spyView.mouseDownCount, 0)

    // Extra modifiers or plain clicks must pass through normally without dragging.
    window.sendEvent(
      try makeMouseDown(at: contentPoint, modifiers: [.control, .command, .shift])
    )
    window.sendEvent(try makeMouseDown(at: contentPoint, modifiers: []))
    XCTAssertEqual(window.dragEvents.count, 2)
    XCTAssertEqual(spyView.mouseDownCount, 2)

    // With NSWindowShouldDragOnGesture disabled, Ctrl+Cmd+LeftMouseDown passes through.
    defaults.set(false, forKey: "NSWindowShouldDragOnGesture")
    window.sendEvent(try makeMouseDown(at: contentPoint, modifiers: [.control, .command]))
    XCTAssertEqual(window.dragEvents.count, 2)
    XCTAssertEqual(spyView.mouseDownCount, 3)

    // Traffic-light clicks must not be intercepted by gesture drag.
    defaults.set(true, forKey: "NSWindowShouldDragOnGesture")
    if let closeButton = window.standardWindowButton(.closeButton), !closeButton.isHidden {
      let buttonCenter = closeButton.convert(
        NSPoint(x: closeButton.bounds.midX, y: closeButton.bounds.midY),
        to: nil
      )
      window.sendEvent(try makeMouseDown(at: buttonCenter, modifiers: [.control, .command]))
      XCTAssertEqual(window.dragEvents.count, 2)
    }
  }

}
