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
let snapDistance: CGFloat = 40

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

struct LimitRow: View {
  let title: String
  let limit: Limit?
  let now: Date

  var body: some View {
    let isReset = limit?.resetDate.map { $0 <= now } ?? false
    let percent = isReset ? 0 : (limit?.percentUsed ?? 0).rounded()
    HStack(spacing: 6) {
      Text(title)
        .fontWeight(.semibold)
        .frame(width: 44, alignment: .leading)
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.primary.opacity(0.25))
          Capsule().fill(percent < 50 ? Color.green : percent <= 80 ? Color.orange : Color.red)
            .frame(width: geo.size.width * min(percent, 100) / 100)
        }
      }
      .frame(height: 6)
      Text(limit == nil ? "–" : "\(Int(percent.rounded()))%")
        .fontWeight(.semibold)
        .frame(width: 30, alignment: .trailing)
      Text(resetText(isReset))
        .foregroundStyle(Color.primary.opacity(0.8))
        .frame(width: 58, alignment: .trailing)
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
  let height: CGFloat

  var body: some View {
    VStack(spacing: 7) {
      if let usage = model.usage {
        LimitRow(title: "5-hour", limit: usage.limit("five_hour"), now: model.now)
        LimitRow(title: "Weekly", limit: usage.limit("seven_day"), now: model.now)
      } else {
        Text("Waiting for Claude Code usage data")
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, 10)
    .frame(width: widgetWidth, height: height)
    .contextMenu {
      Button("Quit Usage Widget") { NSApp.terminate(nil) }
    }
  }
}

final class Panel: NSPanel {
  override var canBecomeKey: Bool { false }
  var onDrop: (() -> Void)?

  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown {
      performDrag(with: event)
      onDrop?()
    } else {
      super.sendEvent(event)
    }
  }
}

func isMousePressed() -> Bool { NSEvent.pressedMouseButtons & 1 != 0 }

func dockBand(_ screen: NSScreen?) -> (y: CGFloat, height: CGFloat) {
  guard let screen else { return (0, 53) }
  let strip = screen.visibleFrame.minY - screen.frame.minY
  return (screen.frame.minY + dockBottomGap, max(strip - dockBottomGap - dockTopGap, 36))
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  var panel: Panel!
  let model = Model()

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
    place(at: savedOrigin())
    panel.orderFrontRegardless()
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.place(at: self?.panel.frame.origin ?? .zero) }
    }
    panel.onDrop = { [weak self] in self?.snapWhenReleased() }
  }

  func snapWhenReleased() {
    guard !isMousePressed() else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.snapWhenReleased() }
      return
    }
    guard let screen = panel.screen else { return }
    var origin = panel.frame.origin
    if origin.y < screen.visibleFrame.minY + snapDistance { origin.y = dockBand(screen).y }
    if origin.x < screen.frame.minX + snapDistance {
      origin.x = screen.frame.minX + dockBottomGap
    } else if origin.x + widgetWidth > screen.frame.maxX - snapDistance {
      origin.x = screen.frame.maxX - dockBottomGap - widgetWidth
    }
    panel.setFrameOrigin(origin)
  }

  func place(at origin: NSPoint) {
    let height = dockBand(panel.screen ?? NSScreen.main).height
    let glass = NSGlassEffectView()
    glass.cornerRadius = 14
    glass.contentView = NSHostingView(rootView: WidgetView(model: model, height: height))
    panel.contentView = glass
    panel.setFrame(NSRect(origin: origin, size: NSSize(width: widgetWidth, height: height)),
                   display: true)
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

  func windowDidMove(_ notification: Notification) {
    UserDefaults.standard.set(panel.frame.minX, forKey: "originX")
    UserDefaults.standard.set(panel.frame.minY, forKey: "originY")
  }
}

if args.count > 2 && args[1] == "--snapshot" {
  MainActor.assumeIsolated {
    let renderer = ImageRenderer(
      content: WidgetView(model: Model(), height: dockBand(NSScreen.main).height))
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
