import AppKit
import SwiftUI

let args = CommandLine.arguments
let dataURL = args.count > 3 && args[1] == "--snapshot"
  ? URL(fileURLWithPath: args[3])
  : FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".claude/usage-widget/usage.json")
let widgetWidth: CGFloat = 240
let dockBottomGap: CGFloat = 6
let dockTopGap: CGFloat = 2
let edgeGap: CGFloat = 5
let dockSideGap: CGFloat = 8
let snapDistance: CGFloat = 40
let minBar: CGFloat = 40
let glassTint: CGFloat = 0.45
let tabWidth: CGFloat = 11
let peekWidth: CGFloat = 18
let tabOffscreen: CGFloat = 20
let outGap: CGFloat = 8
let demoArg = args.count > 2 && args[1] == "--demo" ? args[2] : nil
let demoWidth = demoArg.flatMap(Double.init).map { CGFloat($0) }
let demoTab = demoArg.flatMap(Tab.init(rawValue:))
let themeArg = args.firstIndex(of: "--theme")
  .flatMap { $0 + 1 < args.count ? Theme(rawValue: args[$0 + 1]) : nil }

enum Tab: String { case tucked, peek, out }

enum Theme: String, CaseIterable {
  case glass, darkGlass, pearl, frosted

  var name: String {
    switch self {
    case .glass: "Glass"
    case .darkGlass: "Dark Glass"
    case .pearl: "Pearl"
    case .frosted: "Frosted"
    }
  }

  var isLight: Bool { self == .pearl || self == .frosted }
}

final class TabState: ObservableObject {
  @Published var tab: Tab?
  @Published var onRight = true
  @Published var theme = themeArg
    ?? Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .glass
}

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

func parseReset(_ text: String, zone: String, now: Date) -> Date? {
  guard let timeZone = TimeZone(identifier: zone) else { return nil }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = timeZone
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.timeZone = timeZone
  f.defaultDate = calendar.startOfDay(for: now)
  for format in ["MMM d 'at' h:mma", "MMM d 'at' ha", "h:mma", "ha"] {
    f.dateFormat = format
    guard var date = f.date(from: text) else { continue }
    let hasDay = format.hasPrefix("MMM")
    while date < (hasDay ? now.addingTimeInterval(-86400) : now) {
      date = calendar.date(byAdding: hasDay ? .year : .day, value: 1, to: date)!
    }
    return date
  }
  return nil
}

func usageFile(fromUsageCommand text: String, now: Date) -> Data? {
  let labels = [("five_hour", "Current session"), ("seven_day", "Current week \\(all models\\)")]
  var limits: [[String: Any]] = []
  for (kind, label) in labels {
    let pattern = label + ": (\\d+)% used[^\\n]*?· resets (.+?) \\(([^)]+)\\)"
    guard let match = try? NSRegularExpression(pattern: pattern)
            .firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let percent = Range(match.range(at: 1), in: text).flatMap({ Double(text[$0]) }),
          let resetText = Range(match.range(at: 2), in: text).map({ String(text[$0]) }),
          let zone = Range(match.range(at: 3), in: text).map({ String(text[$0]) }),
          let reset = parseReset(resetText, zone: zone, now: now) else { return nil }
    limits.append(["kind": kind, "percentUsed": percent,
                   "resetsAt": ISO8601DateFormatter().string(from: reset)])
  }
  return try? JSONSerialization.data(
    withJSONObject: ["updatedAt": now.timeIntervalSince1970 * 1000, "rateLimits": limits],
    options: [.prettyPrinted])
}

func fetchUsage(then done: @escaping @Sendable () -> Void) {
  DispatchQueue.global(qos: .utility).async {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\" "
                         + "claude -p /usage < /dev/null"]
    process.currentDirectoryURL = FileManager.default.temporaryDirectory
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return }
    DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
      if process.isRunning { process.terminate() }
    }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard let data = usageFile(fromUsageCommand: output, now: Date()) else { return }
    try? FileManager.default.createDirectory(at: dataURL.deletingLastPathComponent(),
                                             withIntermediateDirectories: true)
    try? data.write(to: dataURL)
    done()
  }
}

final class Model: ObservableObject {
  @Published var usage = Usage.load()
  @Published var now = Date()
  private var timer: Timer?
  private var fetchTimer: Timer?
  private var isLocked = false

  init() {
    timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
      self?.usage = Usage.load()
      self?.now = Date()
    }
  }

  func startFetching() {
    let fetch = { [weak self] in
      guard self?.isLocked == false else { return }
      fetchUsage { DispatchQueue.main.async { self?.usage = Usage.load() } }
    }
    fetch()
    fetchTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in fetch() }
    let distributed = DistributedNotificationCenter.default()
    distributed.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil,
                            queue: .main) { [weak self] _ in self?.isLocked = true }
    distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil,
                            queue: .main) { [weak self] _ in
      self?.isLocked = false
      fetch()
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in fetch() }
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

func trackColor(_ scheme: ColorScheme) -> Color {
  Color.primary.opacity(scheme == .light ? 0.13 : 0.25)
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
  let label: String
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let gap = 15 / (Double.pi * diameter)
    let start = gap / 2
    let end = 1 - gap / 2
    ZStack {
      ZStack {
        Circle().trim(from: start, to: end)
          .stroke(trackColor(scheme), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        Circle().trim(from: start, to: start + (end - start) * min(percent, 100) / 100)
          .stroke(usageColor(percent), style: StrokeStyle(lineWidth: 5, lineCap: .round))
      }
      .rotationEffect(.degrees(-90))
      Text(label)
        .font(.system(size: 8, weight: .heavy))
        .foregroundStyle(Color.primary)
        .offset(y: -diameter / 2)
    }
    .frame(width: diameter, height: diameter)
  }
}

struct LimitRow: View {
  let title: String
  let limit: Limit?
  let now: Date
  let layout: Layout
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let percent = shownPercent(limit, now)
    HStack(spacing: 6) {
      Text(title)
        .fontWeight(.semibold)
        .frame(width: 44, alignment: .leading)
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(trackColor(scheme))
          Capsule().fill(usageColor(percent))
            .frame(width: geo.size.width * min(percent, 100) / 100)
        }
      }
      .frame(height: 6)
      if layout == .full || layout == .noTime {
        Text(limit == nil ? "–" : "\(Int(percent.rounded()))%")
          .fontWeight(.semibold)
          .fixedSize()
          .frame(width: 30, alignment: .trailing)
          .transition(.opacity)
      }
      if layout == .full {
        Text(resetText(isReset(limit, now)))
          .foregroundStyle(Color.primary.opacity(scheme == .light ? 0.5 : 0.8))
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

struct TabContent: View {
  let five: Double
  let week: Double
  let peek: Bool
  let onRight: Bool
  let height: CGFloat
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    HStack(spacing: 0) {
      if !onRight { Spacer(minLength: 0) }
      Group {
        if peek {
          HStack(spacing: 0) {
            ForEach([("5", five), ("W", week)], id: \.0) { label, percent in
              VStack(spacing: 3) {
                ZStack(alignment: .bottom) {
                  Capsule().fill(trackColor(scheme))
                  Capsule().fill(usageColor(percent))
                    .frame(height: (height - 25) * min(percent, 100) / 100)
                }
                .frame(width: 3.5, height: height - 25)
                Text(label).font(.system(size: 6, weight: .heavy)).foregroundStyle(Color.primary)
                  .fixedSize()
              }
              .frame(width: 6.5)
            }
          }
        } else {
          ZStack(alignment: .bottom) {
            Capsule().fill(trackColor(scheme))
            Capsule().fill(usageColor(five)).frame(height: (height - 23) * min(five, 100) / 100)
          }
          .frame(width: 3, height: height - 23)
        }
      }
      .frame(width: peek ? peekWidth : tabWidth)
      if onRight { Spacer(minLength: 0) }
    }
  }
}

struct WidgetView: View {
  @ObservedObject var model: Model
  @ObservedObject var tabState: TabState

  var body: some View {
    GeometryReader { geo in
      let layout = fitLayout(geo.size.width)
      let tab = tabState.tab
      Group {
        if tab == .tucked || tab == .peek {
          TabContent(five: shownPercent(model.usage?.limit("five_hour"), model.now),
                     week: shownPercent(model.usage?.limit("seven_day"), model.now),
                     peek: tab == .peek, onRight: tabState.onRight, height: geo.size.height)
            .transition(.opacity)
        } else if layout == .icon {
          ZStack {
            Ring(percent: shownPercent(model.usage?.limit("five_hour"), model.now),
                 diameter: geo.size.height - 14, label: "5")
            Ring(percent: shownPercent(model.usage?.limit("seven_day"), model.now),
                 diameter: geo.size.height - 30, label: "W")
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
      .background(ThemeBackground(theme: tabState.theme,
                                  radius: tab == .tucked || tab == .peek ? 7 : 14))
      .animation(.easeInOut(duration: 0.25), value: layout)
      .animation(.easeInOut(duration: 0.25), value: tab)
      .animation(.easeInOut(duration: 0.25), value: tabState.theme)
    }
    .environment(\.colorScheme, tabState.theme.isLight ? .light : .dark)
  }
}

struct ThemeBackground: View {
  let theme: Theme
  let radius: CGFloat

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: radius)
    switch theme {
    case .glass:
      Color.clear
    case .darkGlass:
      Color.black.opacity(glassTint)
    case .pearl:
      shape
        .fill(LinearGradient(colors: [Color(white: 0.97), Color(white: 0.88), Color(white: 0.93)],
                             startPoint: .top, endPoint: .bottom))
        .overlay(shape.fill(LinearGradient(stops: [
          .init(color: .white.opacity(0), location: 0.25),
          .init(color: .white.opacity(0.55), location: 0.45),
          .init(color: .white.opacity(0), location: 0.65),
        ], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white, Color(white: 0.7)],
                                                   startPoint: .top, endPoint: .bottom),
                                    lineWidth: 0.75))
    case .frosted:
      shape
        .fill(Color.white.opacity(0.78))
        .overlay(shape.fill(LinearGradient(
          colors: [.white.opacity(0.5), .clear, Color(white: 0.8).opacity(0.4)],
          startPoint: .top, endPoint: .bottom)))
        .overlay(shape.strokeBorder(Color.white, lineWidth: 0.75))
    }
  }
}

final class Panel: NSPanel {
  override var canBecomeKey: Bool { false }
  var onRelease: ((NSPoint) -> Void)?
  var onClick: (() -> Void)?
  var onRightClick: (() -> Void)?
  var dragEnabled = true

  override func sendEvent(_ event: NSEvent) {
    if event.type == .rightMouseDown {
      onRightClick?()
    } else if event.type == .leftMouseDown && !dragEnabled {
      onClick?()
    } else if event.type == .leftMouseDown {
      let start = frame.origin
      performDrag(with: event)
      onRelease?(start)
    } else {
      super.sendEvent(event)
    }
  }
}

final class HoverGlass: NSGlassEffectView {
  var onHover: ((Bool) -> Void)?
  private var hoverArea: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(rect: .zero,
                              options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                              owner: self)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) { onHover?(true) }
  override func mouseExited(with event: NSEvent) { onHover?(false) }
}

func isMousePressed() -> Bool { NSEvent.pressedMouseButtons & 1 != 0 }

func isFrontWindowFullScreen(on screen: NSScreen) -> Bool {
  guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]] else {
    return false
  }
  let me = ProcessInfo.processInfo.processIdentifier
  let top = NSScreen.screens.first?.frame.maxY ?? 0
  let screenRect = CGRect(x: screen.frame.minX, y: top - screen.frame.maxY,
                          width: screen.frame.width, height: screen.frame.height)
  var frontPID: Int32?
  var frontRects: [CGRect] = []
  for window in windows {
    guard window[kCGWindowLayer as String] as? Int == 0,
          let pid = window[kCGWindowOwnerPID as String] as? Int32, pid != me,
          let bounds = window[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: bounds),
          rect.intersects(screenRect) else { continue }
    if frontPID == nil {
      guard rect.width > 100, rect.height > 100 else { continue }
      frontPID = pid
    }
    if pid == frontPID && rect.minX == screenRect.minX && rect.width == screenRect.width {
      frontRects.append(rect)
    }
  }
  var coveredTo = screenRect.minY + screen.safeAreaInsets.top + 1
  for rect in frontRects.sorted(by: { $0.minY < $1.minY }) {
    if rect.minY > coveredTo { return false }
    coveredTo = max(coveredTo, rect.maxY)
  }
  return coveredTo == screenRect.maxY
}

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
  var strip = screen.visibleFrame.minY - screen.frame.minY
  let defaults = UserDefaults.standard
  if strip > dockBottomGap + dockTopGap + 20 {
    if defaults.double(forKey: "dockStrip") != strip { defaults.set(strip, forKey: "dockStrip") }
  } else {
    // No Dock on this screen (it moved to another display): keep the last Dock height.
    strip = defaults.object(forKey: "dockStrip") != nil ? defaults.double(forKey: "dockStrip") : 59
  }
  return (screen.frame.minY + dockBottomGap, max(strip - dockBottomGap - dockTopGap, 36))
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  var panel: Panel!
  let model = Model()
  var expandedOrigin = NSPoint.zero
  var anchorRight = false
  var expandedByClick = false
  var overlapTimer: Timer?
  let tabState = TabState()
  let glass = HoverGlass()
  var leaveWork: DispatchWorkItem?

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
    glass.cornerRadius = 14
    glass.contentView = NSHostingView(rootView: WidgetView(model: model, tabState: tabState))
    glass.onHover = { [weak self] inside in self?.hover(inside) }
    panel.contentView = glass
    applyThemeAppearance()
    expandedOrigin = savedOrigin()
    resize(to: demoWidth ?? fittedWidth(), animate: false)
    if let demoTab { setTab(demoTab, animate: false) }
    panel.orderFrontRegardless()
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.resize(to: self.panel.frame.width, animate: false)
      }
    }
    panel.onRightClick = { [weak self] in self?.showMenu() }
    guard demoArg == nil else { return }
    panel.onRelease = { [weak self] start in self?.handleRelease(from: start) }
    panel.onClick = { [weak self] in self?.clickTab() }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.checkOverlap() }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        MainActor.assumeIsolated { self?.checkOverlap() }
      }
    }
    model.startFetching()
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
      origin.x = screen.frame.minX + edgeGap
    } else if origin.x + width > screen.frame.maxX - snapDistance {
      origin.x = screen.frame.maxX - edgeGap - width
    }
    panel.setFrameOrigin(origin)
    if let dock = dockBarFrame() { anchorRight = panel.frame.midX > dock.midX }
    saveExpandedOrigin()
  }

  func showMenu() {
    let themes = NSMenu()
    for theme in Theme.allCases {
      let item = NSMenuItem(title: theme.name, action: #selector(pickTheme(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = theme.rawValue
      item.state = theme == tabState.theme ? .on : .off
      themes.addItem(item)
    }
    let themeItem = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
    themeItem.submenu = themes
    let quit = NSMenuItem(title: "Quit Usage Widget",
                          action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    quit.target = NSApp
    let menu = NSMenu()
    menu.addItem(themeItem)
    menu.addItem(.separator())
    menu.addItem(quit)
    menu.appearance = NSApp.effectiveAppearance
    // Asked to open at the widget's top edge. There's no room below that point (only the Dock's
    // strip), so macOS flips the menu up and its bottom edge lands just above the widget.
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: glass.bounds.height + 4), in: glass)
  }

  @objc func pickTheme(_ item: NSMenuItem) {
    guard let raw = item.representedObject as? String, let theme = Theme(rawValue: raw) else {
      return
    }
    tabState.theme = theme
    UserDefaults.standard.set(raw, forKey: "theme")
    applyThemeAppearance()
  }

  func applyThemeAppearance() {
    glass.appearance = NSAppearance(named: tabState.theme.isLight ? .aqua : .darkAqua)
  }

  func homeScreen() -> NSScreen? {
    NSScreen.screens.first { $0.frame.contains(expandedOrigin) } ?? NSScreen.main
  }

  func setTab(_ tab: Tab?, animate: Bool = true) {
    leaveWork?.cancel()
    tabState.tab = tab
    panel.dragEnabled = tab == nil
    glass.cornerRadius = tab == .tucked || tab == .peek ? 7 : 14
    guard let tab, let screen = homeScreen() else {
      return resize(to: fittedWidth(), animate: animate)
    }
    let height = dockBand(screen).height
    let right = tabState.onRight
    let frame: NSRect
    switch tab {
    case .tucked, .peek:
      let visible = tab == .peek ? peekWidth : tabWidth
      let x = right ? screen.frame.maxX - visible : screen.frame.minX - tabOffscreen
      frame = NSRect(x: x, y: expandedOrigin.y, width: visible + tabOffscreen, height: height)
    case .out:
      let x = right ? screen.frame.maxX - outGap - widgetWidth : screen.frame.minX + outGap
      frame = NSRect(x: x, y: expandedOrigin.y, width: widgetWidth, height: height)
    }
    move(to: frame, animate: animate)
  }

  func hover(_ inside: Bool) {
    leaveWork?.cancel()
    guard let tab = tabState.tab else { return }
    if inside {
      if tab == .tucked { setTab(.peek) }
      return
    }
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        if self?.tabState.tab != nil { self?.setTab(.tucked) }
      }
    }
    leaveWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + (tab == .out ? 1 : 0.2), execute: work)
  }

  func clickTab() {
    if tabState.tab == .tucked || tabState.tab == .peek { setTab(.out) }
  }

  func checkOverlap() {
    guard !isMousePressed(), let screen = homeScreen() else { return }
    let fullScreen = isFrontWindowFullScreen(on: screen)
    if fullScreen != (tabState.tab != nil) {
      if fullScreen { tabState.onRight = expandedOrigin.x + widgetWidth / 2 > screen.frame.midX }
      setTab(fullScreen ? .tucked : nil)
      return
    }
    guard tabState.tab == nil else { return }
    if expandedByClick && !panel.frame.contains(NSEvent.mouseLocation) {
      expandedByClick = false
    }
    let width = expandedByClick ? widgetWidth : fittedWidth()
    if width != panel.frame.width { resize(to: width, animate: true) }
  }

  func fittedWidth() -> CGFloat {
    let screen = panel.screen ?? NSScreen.main
    let height = dockBand(screen).height
    let full = NSRect(origin: expandedOrigin, size: NSSize(width: widgetWidth, height: height))
    guard let dock = dockBarFrame(), screen?.frame.intersects(dock) == true,
          full.minY < dock.maxY else { return widgetWidth }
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
    move(to: NSRect(x: x, y: expandedOrigin.y, width: width, height: height), animate: animate)
  }

  func move(to frame: NSRect, animate: Bool) {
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

if args.count > 1 && args[1] == "--parse-usage" {
  let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
  let now = args.count > 2 ? Date(timeIntervalSince1970: Double(args[2])!) : Date()
  guard let data = usageFile(fromUsageCommand: text, now: now) else { print("no match"); exit(1) }
  print(String(decoding: data, as: UTF8.self))
  exit(0)
}

if args.count > 2 && args[1] == "--snapshot" {
  MainActor.assumeIsolated {
    let width = args.count > 4 ? CGFloat(Double(args[4]) ?? Double(widgetWidth)) : widgetWidth
    let renderer = ImageRenderer(
      content: WidgetView(model: Model(), tabState: TabState())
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
