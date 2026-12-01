import AppKit
import SwiftUI

let args = CommandLine.arguments
let dataURL = args.count > 3 && args[1] == "--snapshot"
  ? URL(fileURLWithPath: args[3])
  : FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".claude/usage-widget/usage.json")
let widgetWidth: CGFloat = 240
let dockBottomGap: CGFloat = 5
let dockTopGap: CGFloat = 1
let dockSideGap: CGFloat = 8
let snapDistance: CGFloat = 40
let minBar: CGFloat = 40

struct Limit: Decodable {
  let kind: String
  let percentUsed: Double
  let resetsAt: String?

  var resetDate: Date? {
    guard let resetsAt else { return nil }
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return iso.date(from: resetsAt) ?? ISO8601DateFormatter().date(from: resetsAt)
  }
}

struct Usage: Decodable {
  let updatedAt: Double?
  let rateLimits: [Limit]

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    updatedAt = try? c.decode(Double.self, forKey: .updatedAt)
    rateLimits = try c.decode([Limit].self, forKey: .rateLimits)
  }

  enum CodingKeys: String, CodingKey { case updatedAt, rateLimits }

  static func load() -> Usage? {
    guard let data = try? Data(contentsOf: dataURL) else { return nil }
    return try? JSONDecoder().decode(Usage.self, from: data)
  }

  func limit(_ kind: String) -> Limit? { rateLimits.first { $0.kind == kind } }
}

final class Model: ObservableObject {
  @Published var usage = Usage.load()
  @Published var now = Date()
  private var timer: Timer?

  init() {
    timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
      self?.usage = Usage.load()
      self?.now = Date()
    }
  }
}

func isReset(_ limit: Limit?, _ now: Date) -> Bool {
  limit?.resetDate.map { $0 <= now } ?? false
}

func shownPercent(_ limit: Limit?, _ now: Date) -> Double {
  isReset(limit, now) ? 0 : (limit?.percentUsed ?? 0).rounded()
}

func usageColor(_ percent: Double) -> Color {
  percent < 50 ? .green : percent <= 80 ? .orange : .red
}

enum Layout { case icon, noPercent, noTime, full }

let barOnlyWidth: CGFloat = 20 + 44 + 6 + minBar
let withPercentWidth = barOnlyWidth + 6 + 30
let withTimeWidth = withPercentWidth + 6 + 58

func fitLayout(_ width: CGFloat) -> Layout {
  width >= withTimeWidth ? .full
    : width >= withPercentWidth ? .noTime
    : width >= barOnlyWidth ? .noPercent
    : .icon
}

struct Ring: View {
  let percent: Double
  let diameter: CGFloat

  var body: some View {
    ZStack {
      Circle().stroke(Color.primary.opacity(0.25), lineWidth: 5)
      Circle().trim(from: 0, to: min(percent, 100) / 100)
        .stroke(usageColor(percent), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        .rotationEffect(.degrees(-90))
    }
    .frame(width: diameter, height: diameter)
  }
}

struct LimitRow: View {
  let title: String
  let limit: Limit?
  let now: Date
  let layout: Layout

  var body: some View {
    let percent = shownPercent(limit, now)
    HStack(spacing: 6) {
      Text(title)
        .fontWeight(.semibold)
        .frame(width: 44, alignment: .leading)
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.primary.opacity(0.25))
          Capsule().fill(usageColor(percent))
            .frame(width: geo.size.width * min(percent, 100) / 100)
        }
      }
      .frame(height: 6)
      if layout == .full || layout == .noTime {
        Text(limit == nil ? "–" : "\(Int(percent.rounded()))%")
          .fontWeight(.semibold)
          .frame(width: 30, alignment: .trailing)
          .transition(.opacity)
      }
      if layout == .full {
        Text(resetText(isReset(limit, now)))
          .foregroundStyle(Color.primary.opacity(0.8))
          .frame(width: 58, alignment: .trailing)
          .transition(.opacity)
      }
    }
    .font(.system(size: 11))
    .monospacedDigit()
  }

  func resetText(_ isReset: Bool) -> String {
    if isReset { return "Reset" }
    guard let date = limit?.resetDate else { return "" }
    let f = DateFormatter()
    f.dateFormat = "EEE HH:mm"
    return f.string(from: date)
  }
}

struct WidgetView: View {
  @ObservedObject var model: Model

  var body: some View {
    GeometryReader { geo in
      let layout = fitLayout(geo.size.width)
      Group {
        if layout == .icon {
          ZStack {
            Ring(percent: shownPercent(model.usage?.limit("five_hour"), model.now),
                 diameter: geo.size.height - 14)
            Ring(percent: shownPercent(model.usage?.limit("seven_day"), model.now),
                 diameter: geo.size.height - 30)
          }
          .transition(.opacity)
        } else {
          VStack(spacing: 7) {
            if let usage = model.usage {
              LimitRow(title: "5-hour", limit: usage.limit("five_hour"), now: model.now,
                       layout: layout)
              LimitRow(title: "Weekly", limit: usage.limit("seven_day"), now: model.now,
                       layout: layout)
            } else {
              Text("Waiting for Claude Code usage data")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
          }
          .padding(.horizontal, 10)
          .transition(.opacity)
        }
      }
      .frame(width: geo.size.width, height: geo.size.height)
      .animation(.easeInOut(duration: 0.25), value: layout)
    }
    .contextMenu {
      Button("Quit Usage Widget") { NSApp.terminate(nil) }
    }
  }
}

final class Panel: NSPanel {
  override var canBecomeKey: Bool { false }
  var onRelease: ((NSPoint) -> Void)?

  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown {
      let start = frame.origin
      performDrag(with: event)
      onRelease?(start)
    } else {
      super.sendEvent(event)
    }
  }
}

func isMousePressed() -> Bool { NSEvent.pressedMouseButtons & 1 != 0 }

func axValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
  var value: CFTypeRef?
  return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
    ? value : nil
}

func dockBarFrame() -> NSRect? {
  guard let pid = NSRunningApplication
          .runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier,
        let children = axValue(AXUIElementCreateApplication(pid), kAXChildrenAttribute)
          as? [AXUIElement],
        let list = children.first(where: {
          axValue($0, kAXRoleAttribute) as? String == kAXListRole
        }),
        let posValue = axValue(list, kAXPositionAttribute),
        let sizeValue = axValue(list, kAXSizeAttribute) else { return nil }
  var pos = CGPoint.zero
  var size = CGSize.zero
  AXValueGetValue(posValue as! AXValue, .cgPoint, &pos)
  AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
  let top = NSScreen.screens.first?.frame.maxY ?? 0
  return NSRect(x: pos.x, y: top - pos.y - size.height, width: size.width, height: size.height)
}

func dockBand(_ screen: NSScreen?) -> (y: CGFloat, height: CGFloat) {
  guard let screen else { return (0, 53) }
  let strip = screen.visibleFrame.minY - screen.frame.minY
  return (screen.frame.minY + dockBottomGap, max(strip - dockBottomGap - dockTopGap, 36))
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  var panel: Panel!
  let model = Model()
  var expandedOrigin = NSPoint.zero
  var anchorRight = false
  var expandedByClick = false
  var overlapTimer: Timer?

  func applicationDidFinishLaunching(_ notification: Notification) {
    panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                  backing: .buffered, defer: false)
    panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary,
                                .ignoresCycle]
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.isMovableByWindowBackground = true
    panel.delegate = self
    let glass = NSGlassEffectView()
    glass.cornerRadius = 14
    glass.contentView = NSHostingView(rootView: WidgetView(model: model))
    panel.contentView = glass
    expandedOrigin = savedOrigin()
    resize(to: fittedWidth(), animate: false)
    panel.orderFrontRegardless()
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.resize(to: self.panel.frame.width, animate: false)
      }
    }
    panel.onRelease = { [weak self] start in self?.handleRelease(from: start) }
    AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    overlapTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.checkOverlap() }
    }
  }

  func handleRelease(from start: NSPoint) {
    guard !isMousePressed() else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.handleRelease(from: start) }
      return
    }
    if panel.frame.origin == start {
      if panel.frame.width < widgetWidth {
        expandedByClick = true
        resize(to: widgetWidth, animate: true)
      }
      return
    }
    guard let screen = panel.screen else { return }
    var origin = panel.frame.origin
    let width = panel.frame.width
    if origin.y < screen.visibleFrame.minY + snapDistance { origin.y = dockBand(screen).y }
    if origin.x < screen.frame.minX + snapDistance {
      origin.x = screen.frame.minX + dockBottomGap
    } else if origin.x + width > screen.frame.maxX - snapDistance {
      origin.x = screen.frame.maxX - dockBottomGap - width
    }
    panel.setFrameOrigin(origin)
    if let dock = dockBarFrame() { anchorRight = panel.frame.midX > dock.midX }
    saveExpandedOrigin()
  }

  func checkOverlap() {
    guard !isMousePressed() else { return }
    if expandedByClick && !panel.frame.contains(NSEvent.mouseLocation) {
      expandedByClick = false
    }
    let width = expandedByClick ? widgetWidth : fittedWidth()
    if width != panel.frame.width { resize(to: width, animate: true) }
  }

  func fittedWidth() -> CGFloat {
    let height = dockBand(panel.screen ?? NSScreen.main).height
    let full = NSRect(origin: expandedOrigin, size: NSSize(width: widgetWidth, height: height))
    guard let dock = dockBarFrame(), full.minY < dock.maxY else { return widgetWidth }
    anchorRight = full.midX > dock.midX
    let room = anchorRight
      ? full.maxX - dock.maxX - dockSideGap
      : dock.minX - dockSideGap - full.minX
    let width = room.rounded(.down)
    return width >= barOnlyWidth ? width : height
  }

  func resize(to width: CGFloat, animate: Bool) {
    let height = dockBand(panel.screen ?? NSScreen.main).height
    let x = anchorRight ? expandedOrigin.x + widgetWidth - width : expandedOrigin.x
    let frame = NSRect(x: x, y: expandedOrigin.y, width: width, height: height)
    guard animate else { return panel.setFrame(frame, display: true) }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.3
      context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      panel.animator().setFrame(frame, display: true)
    }
  }

  func savedOrigin() -> NSPoint {
    let d = UserDefaults.standard
    let x = d.object(forKey: "originX") != nil
      ? d.double(forKey: "originX")
      : (NSScreen.main?.frame.maxX ?? widgetWidth) - widgetWidth - 16
    let y = d.object(forKey: "originY") != nil
      ? d.double(forKey: "originY")
      : dockBand(NSScreen.main).y
    return NSPoint(x: x, y: y)
  }

  func saveExpandedOrigin() {
    let f = panel.frame
    expandedOrigin = NSPoint(x: anchorRight ? f.maxX - widgetWidth : f.minX, y: f.minY)
    UserDefaults.standard.set(expandedOrigin.x, forKey: "originX")
    UserDefaults.standard.set(expandedOrigin.y, forKey: "originY")
  }
}

if args.count > 2 && args[1] == "--snapshot" {
  MainActor.assumeIsolated {
    let width = args.count > 4 ? CGFloat(Double(args[4]) ?? Double(widgetWidth)) : widgetWidth
    let renderer = ImageRenderer(
      content: WidgetView(model: Model())
        .frame(width: width, height: dockBand(NSScreen.main).height))
    renderer.scale = 2
    if let tiff = renderer.nsImage?.tiffRepresentation,
       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
      try? png.write(to: URL(fileURLWithPath: args[2]))
    }
  }
  exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
