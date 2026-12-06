import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private static let minLogicalWidth: CGFloat = 320.0
  private static let minLogicalHeight: CGFloat = 200.0
  private static let moveDebounceInterval: TimeInterval = 0.15

  private var lastLeftMouseDownEvent: NSEvent?
  private var windowChannel: FlutterMethodChannel?
  private var moveDebounceWorkItem: DispatchWorkItem?
  private var windowObservers: [NSObjectProtocol] = []
  private var isApplyingProgrammaticBounds = false

  deinit {
    moveDebounceWorkItem?.cancel()
    for observer in windowObservers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  override func sendEvent(_ event: NSEvent) {
    switch event.type {
    case .leftMouseDown:
      if shouldStartGestureWindowDrag(for: event) {
        lastLeftMouseDownEvent = nil
        self.performDrag(with: event)
        return
      }
      lastLeftMouseDownEvent = isPointInStandardWindowButton(event.locationInWindow)
        ? nil
        : event
    case .leftMouseUp:
      lastLeftMouseDownEvent = nil
    default:
      break
    }
    super.sendEvent(event)
  }

  private func shouldStartGestureWindowDrag(for event: NSEvent) -> Bool {
    guard UserDefaults.standard.bool(forKey: "NSWindowShouldDragOnGesture") else {
      return false
    }
    let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
    guard modifiers == [.control, .command] else {
      return false
    }
    return !isPointInStandardWindowButton(event.locationInWindow)
  }

  override func resignKey() {
    super.resignKey()
    lastLeftMouseDownEvent = nil
  }

  private func isPointInStandardWindowButton(_ pointInWindow: NSPoint) -> Bool {
    let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    for type in buttons {
      guard let button = standardWindowButton(type), !button.isHidden else {
        continue
      }
      let pointInButton = button.convert(pointInWindow, from: nil)
      if button.bounds.contains(pointInButton) {
        return true
      }
    }
    return false
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    self.styleMask.insert(.fullSizeContentView)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.isMovable = false
    self.isMovableByWindowBackground = false

    let channel = FlutterMethodChannel(
      name: "fterm/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.windowChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      self.handleWindowMethodCall(call, result: result)
    }

    registerWindowGeometryObservers()
    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  private func handleWindowMethodCall(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "startDrag":
      let current = NSApp.currentEvent
      let primaryDown = (NSEvent.pressedMouseButtons & 1) != 0
      if primaryDown, current?.type != .leftMouseUp {
        let dragEvent: NSEvent? = current?.type == .leftMouseDown
          ? current
          : self.lastLeftMouseDownEvent
        if let dragEvent {
          self.lastLeftMouseDownEvent = nil
          self.performDrag(with: dragEvent)
        }
      }
      result(nil)
    case "zoomWindow":
      self.performZoom(nil)
      result(nil)
    case "getBounds":
      result(queryWindowBounds())
    case "setBounds":
      guard let args = call.arguments as? [String: Any] else {
        result(
          FlutterError(
            code: "INVALID_ARGUMENTS",
            message: "setBounds expects a map of window bounds options.",
            details: nil
          )
        )
        return
      }
      result(applyWindowBounds(args))
    case "revealWindow":
      result(true)
    case "copyPngToClipboard":
      guard
        let args = call.arguments as? [String: Any],
        let typedData = args["png"] as? FlutterStandardTypedData,
        !typedData.data.isEmpty
      else {
        result(false)
        return
      }
      let pngData = typedData.data
      let item = NSPasteboardItem()
      let wrotePng = item.setData(pngData, forType: .png)
      var wroteTiff = false
      if let tiffData = NSImage(data: pngData)?.tiffRepresentation {
        wroteTiff = item.setData(tiffData, forType: .tiff)
      }
      guard wrotePng || wroteTiff else {
        result(false)
        return
      }
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      result(pasteboard.writeObjects([item]))
    case "listSystemFonts":
      result(querySystemFonts())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func isFontFamilyMonospace(_ family: String) -> Bool {
    guard let members = NSFontManager.shared.availableMembers(ofFontFamily: family) else {
      return false
    }
    for member in members {
      guard member.count >= 4, let rawTraits = (member[3] as? NSNumber)?.uintValue else {
        continue
      }
      if NSFontTraitMask(rawValue: rawTraits).contains(.fixedPitchFontMask) {
        return true
      }
    }
    return false
  }

  private func querySystemFonts() -> [[String: Any]] {
    var results: [[String: Any]] = []
    for family in NSFontManager.shared.availableFontFamilies {
      guard !family.isEmpty, !family.hasPrefix(".") else {
        continue
      }
      results.append([
        "family": family,
        "monospace": isFontFamilyMonospace(family),
      ])
    }
    return results
  }

  private func registerWindowGeometryObservers() {
    let center = NotificationCenter.default
    windowObservers.append(
      center.addObserver(
        forName: NSWindow.willStartLiveResizeNotification,
        object: self,
        queue: .main
      ) { [weak self] _ in
        guard let self = self, !self.isApplyingProgrammaticBounds else { return }
        self.moveDebounceWorkItem?.cancel()
        self.windowChannel?.invokeMethod("windowSizeMoveChanged", arguments: true)
      }
    )
    windowObservers.append(
      center.addObserver(
        forName: NSWindow.didEndLiveResizeNotification,
        object: self,
        queue: .main
      ) { [weak self] _ in
        guard let self = self, !self.isApplyingProgrammaticBounds else { return }
        self.lastLeftMouseDownEvent = nil
        self.moveDebounceWorkItem?.cancel()
        self.windowChannel?.invokeMethod("windowSizeMoveChanged", arguments: false)
      }
    )
    windowObservers.append(
      center.addObserver(
        forName: NSWindow.didMoveNotification,
        object: self,
        queue: .main
      ) { [weak self] _ in
        guard let self = self, !self.isApplyingProgrammaticBounds, !self.inLiveResize else {
          return
        }
        self.scheduleMoveSettledNotification()
      }
    )
    windowObservers.append(
      center.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        guard
          let self = self,
          !self.isApplyingProgrammaticBounds,
          !self.isMiniaturized,
          !self.styleMask.contains(.fullScreen)
        else { return }
        let clamped = self.clampToVisibleFrame(self.frame)
        if clamped != self.frame {
          self.isApplyingProgrammaticBounds = true
          defer { self.isApplyingProgrammaticBounds = false }
          self.setFrame(clamped, display: true)
        }
      }
    )
  }

  private func scheduleMoveSettledNotification() {
    moveDebounceWorkItem?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self = self, !self.isApplyingProgrammaticBounds else { return }
      self.windowChannel?.invokeMethod("windowSizeMoveChanged", arguments: false)
    }
    moveDebounceWorkItem = work
    DispatchQueue.main.asyncAfter(
      deadline: .now() + Self.moveDebounceInterval,
      execute: work
    )
  }

  private func primaryScreenHeight() -> CGFloat {
    if let primary = NSScreen.screens.first {
      return primary.frame.height
    }
    return self.screen?.frame.height ?? self.frame.height
  }

  private func currentScaleFactor() -> Double {
    let scale = Double(self.backingScaleFactor)
    return (scale.isFinite && scale > 0) ? scale : 1.0
  }

  private func makeRectMap(x: Double, y: Double, width: Double, height: Double) -> [String: Any] {
    return [
      "x": x,
      "y": y,
      "width": max(0.0, width),
      "height": max(0.0, height),
    ]
  }

  private func queryWindowBounds() -> [String: Any] {
    let dpr = currentScaleFactor()
    let primaryHeight = primaryScreenHeight()
    let cocoaFrame = self.frame
    let logicalX = Double(cocoaFrame.origin.x)
    let logicalY = Double(primaryHeight - (cocoaFrame.origin.y + cocoaFrame.size.height))
    let logicalW = Double(max(0, cocoaFrame.size.width))
    let logicalH = Double(max(0, cocoaFrame.size.height))

    let alwaysOnTop = self.level.rawValue >= NSWindow.Level.floating.rawValue
    let isFullScreen = self.styleMask.contains(.fullScreen)
    return [
      "supported": true,
      "physical": makeRectMap(
        x: logicalX * dpr,
        y: logicalY * dpr,
        width: logicalW * dpr,
        height: logicalH * dpr
      ),
      "logical": makeRectMap(
        x: logicalX,
        y: logicalY,
        width: logicalW,
        height: logicalH
      ),
      "dpr": dpr,
      "alwaysOnTop": alwaysOnTop,
      "squareCorners": false,
      "maximized": self.isZoomed || isFullScreen,
      "minimized": self.isMiniaturized,
    ]
  }

  private func finiteDouble(_ args: [String: Any], _ key: String) -> Double? {
    guard let raw = args[key] else { return nil }
    if let value = raw as? Double, value.isFinite {
      return value
    }
    if let value = raw as? NSNumber {
      let d = value.doubleValue
      return d.isFinite ? d : nil
    }
    return nil
  }

  private func resolveTargetScreen(for cocoaRect: NSRect) -> NSScreen? {
    let screens = NSScreen.screens
    if screens.isEmpty {
      return self.screen ?? NSScreen.main
    }
    let center = NSPoint(x: cocoaRect.midX, y: cocoaRect.midY)
    if let containing = screens.first(where: { $0.frame.contains(center) }) {
      return containing
    }
    var bestScreen: NSScreen?
    var bestArea: CGFloat = 0
    for screen in screens {
      let intersection = screen.visibleFrame.intersection(cocoaRect)
      if !intersection.isNull {
        let area = intersection.width * intersection.height
        if area > bestArea {
          bestArea = area
          bestScreen = screen
        }
      }
    }
    if let bestScreen {
      return bestScreen
    }
    return screens.min { a, b in
      distanceSquared(from: center, to: a.visibleFrame)
        < distanceSquared(from: center, to: b.visibleFrame)
    } ?? self.screen ?? NSScreen.main ?? screens.first
  }

  private func distanceSquared(from point: NSPoint, to rect: NSRect) -> CGFloat {
    let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
    let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
    return dx * dx + dy * dy
  }

  private func clampToVisibleFrame(_ cocoaRect: NSRect) -> NSRect {
    guard let screen = resolveTargetScreen(for: cocoaRect) else {
      return cocoaRect
    }
    let work = screen.visibleFrame
    guard work.width > 0, work.height > 0 else {
      return cocoaRect
    }
    let minW = min(Self.minLogicalWidth, work.width)
    let minH = min(Self.minLogicalHeight, work.height)
    let clampedW = min(max(cocoaRect.width, minW), work.width)
    let clampedH = min(max(cocoaRect.height, minH), work.height)
    let maxX = work.maxX - clampedW
    let maxY = work.maxY - clampedH
    let clampedX = min(max(cocoaRect.origin.x, work.minX), maxX)
    let clampedY = min(max(cocoaRect.origin.y, work.minY), maxY)
    return NSRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
  }

  private func applyWindowBounds(_ args: [String: Any]) -> [String: Any] {
    isApplyingProgrammaticBounds = true
    defer { isApplyingProgrammaticBounds = false }

    let units = args["units"] as? String ?? "physical"
    let scale = (units == "logical") ? 1.0 : currentScaleFactor()
    let reqX = finiteDouble(args, "x").map { $0 / scale }
    let reqY = finiteDouble(args, "y").map { $0 / scale }
    let reqW = finiteDouble(args, "width").flatMap { $0 > 0 ? $0 / scale : nil }
    let reqH = finiteDouble(args, "height").flatMap { $0 > 0 ? $0 / scale : nil }
    let alwaysOnTop = args["alwaysOnTop"] as? Bool
    let focus = args["focus"] as? Bool ?? false
    let maximized = args["maximized"] as? Bool
    let clampToWorkArea = args["clampToWorkArea"] as? Bool ?? false

    let hasMove = reqX != nil || reqY != nil
    let hasSize = reqW != nil || reqH != nil
    let isFullScreen = self.styleMask.contains(.fullScreen)

    prepareWindowForBoundsMutation(
      hasMoveOrSize: hasMove || hasSize,
      focus: focus,
      maximized: maximized,
      alwaysOnTop: alwaysOnTop,
      isFullScreen: isFullScreen
    )

    if (hasMove || hasSize) && !isFullScreen {
      applyTargetFrame(
        reqX: reqX,
        reqY: reqY,
        reqW: reqW,
        reqH: reqH,
        clampToWorkArea: clampToWorkArea
      )
    }

    if maximized == true && !self.isZoomed && !isFullScreen {
      self.zoom(nil)
    }

    if focus {
      self.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }

    return queryWindowBounds()
  }

  private func prepareWindowForBoundsMutation(
    hasMoveOrSize: Bool,
    focus: Bool,
    maximized: Bool?,
    alwaysOnTop: Bool?,
    isFullScreen: Bool
  ) {
    if self.isMiniaturized && (hasMoveOrSize || focus || maximized != nil) {
      self.deminiaturize(nil)
    }
    if let alwaysOnTop {
      self.level = alwaysOnTop ? .floating : .normal
    }
    if (hasMoveOrSize || maximized == false) && self.isZoomed && !isFullScreen {
      self.zoom(nil)
    }
  }

  private func applyTargetFrame(
    reqX: Double?,
    reqY: Double?,
    reqW: Double?,
    reqH: Double?,
    clampToWorkArea: Bool
  ) {
    let primaryHeight = primaryScreenHeight()
    let current = self.frame
    let curLogicalX = Double(current.origin.x)
    let curLogicalY = Double(primaryHeight - (current.origin.y + current.size.height))
    let targetX = CGFloat(reqX ?? curLogicalX)
    let targetW = CGFloat(reqW ?? Double(current.size.width))
    let targetH = CGFloat(reqH ?? Double(current.size.height))
    let targetTopLeftY = CGFloat(reqY ?? curLogicalY)
    let targetCocoaY = primaryHeight - targetTopLeftY - targetH
    let desired = NSRect(x: targetX, y: targetCocoaY, width: targetW, height: targetH)
    let target = clampToWorkArea ? clampToVisibleFrame(desired) : desired
    self.setFrame(target, display: true)
  }
}
