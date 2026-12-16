import SwiftUI
import AppKit

struct Server: View {
    @EnvironmentObject var colors: Palette
    let host: String
    let reading: Reading?
    let busy: Bool
    let retry: Date?
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(host).foregroundStyle(colors[.server]).font(.system(size: 14, weight: .semibold)).lineLimit(1).help(host)
                Spacer()
                if let r = reading {
                    Text(r.time, style: .time).font(.caption).foregroundStyle(colors[.details])
                } else if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Click Refresh to check").font(.caption).foregroundStyle(colors[.details])
                }
            }
            if let r = reading {
                if let error = r.error {
                    Text(error).font(.caption).foregroundStyle(colors[.error]).lineLimit(3).help(error)
                    if busy {
                        Text("Retrying…").font(.caption).foregroundStyle(colors[.details])
                    } else if let retry {
                        HStack(spacing: 4) {
                            Text("Retry in")
                            Text(retry, style: .timer)
                        }.font(.caption).foregroundStyle(colors[.details])
                    }
                } else {
                    let models = Set(r.cards.map(\.model))
                    HStack {
                        Text(models.count == 1 ? "\(r.cards.count) × \(models.first!)" : "\(r.cards.count) GPUs")
                        Spacer()
                        Text("Used / total GiB")
                    }.font(.caption).foregroundStyle(colors[.details])
                    ForEach(r.cards, id: \.index) { gpu in
                        HStack(spacing: 9) {
                            Text("GPU \(gpu.index)").foregroundStyle(colors[.index])
                            GeometryReader { geo in
                                Capsule().fill(colors[.track])
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(gpu.fraction >= 0.9 ? colors[.warning] : colors[.usage])
                                            .frame(width: geo.size.width * gpu.fraction)
                                    }
                            }.frame(height: 6)
                            Text(String(format: "%.1f / %.1f", gpu.used / 1024, gpu.total / 1024))
                                .foregroundStyle(colors[.memory]).frame(width: 92, alignment: .trailing)
                            Text(String(format: "%.0f%%", gpu.fraction * 100))
                                .foregroundStyle(colors[.percent]).frame(width: 33, alignment: .trailing)
                        }.font(.system(size: 11, design: .monospaced))
                        .help("\(gpu.model) · \(Int(gpu.used)) / \(Int(gpu.total)) MiB")
                    }
                }
            }
        }.padding(14).background(colors[.card], in: RoundedRectangle(cornerRadius: 13))
    }
}

struct DragHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private var grabPoint = NSPoint.zero

        override func mouseDown(with event: NSEvent) {
            grabPoint = event.locationInWindow
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            let origin = NSPoint(x: pointer.x - grabPoint.x, y: pointer.y - grabPoint.y)
            window.setFrameOrigin(origin)
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

final class PanelControls: ObservableObject {
    @Published var pinned = UserDefaults.standard.bool(forKey: "keepOnTop")
    var togglePin: () -> Void = {}
    var collapse: () -> Void = {}
}

struct Dashboard: View {
    @ObservedObject var colors: Palette
    @ObservedObject var controls: PanelControls
    let menu: NSMenu
    @ObservedObject var monitor: Monitor
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Button {
                    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                } label: {
                    Image(systemName: "memorychip").foregroundStyle(colors[.logo])
                        .frame(width: 26, height: 28).contentShape(Rectangle())
                }
                .accessibilityLabel("GPU Memory menu")
                .help("GPU Memory menu")
                Text(monitor.editing ? "SSH servers" : "GPU memory")
                    .font(.headline).foregroundStyle(colors[.title])
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .overlay { DragHandle().help("Drag to move the panel") }
                if monitor.editing {
                    Button("Cancel") { monitor.editing = false }
                    Button("Save") { monitor.save(monitor.selection); monitor.editing = false }.tint(colors[.accent]).buttonStyle(.borderedProminent)
                } else {
                    Button(action: controls.togglePin) {
                        Image(systemName: controls.pinned ? "pin.fill" : "pin")
                            .foregroundStyle(controls.pinned ? colors[.pin] : colors[.icons])
                            .frame(width: 26, height: 28).contentShape(Rectangle())
                    }
                    .accessibilityLabel(controls.pinned ? "Unpin the window" : "Pin the window")
                    .help(controls.pinned ? "Unpin the window" : "Pin the window")
                    Button { monitor.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(monitor.hosts.allSatisfy { monitor.busy.contains($0) }).help("Refresh now")
                    Button {
                        monitor.selection = monitor.hosts
                        monitor.choices = monitor.selection + aliases().filter { !monitor.selection.contains($0) }
                        monitor.search = ""
                        monitor.editing = true
                    } label: { Image(systemName: "slider.horizontal.3") }.help("Choose SSH servers")
                    Button(action: controls.collapse) { Image(systemName: "xmark") }.help("Collapse to a chip")
                }
            }.buttonStyle(.plain).foregroundStyle(colors[.icons]).padding(.horizontal, 6).frame(height: 28)
            if monitor.editing {
                TextField("Search ~/.ssh/config", text: $monitor.search).textFieldStyle(.roundedBorder)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(monitor.choices.filter { monitor.search.isEmpty || $0.localizedCaseInsensitiveContains(monitor.search) }, id: \.self) { host in
                            Toggle(host, isOn: Binding(get: { monitor.selection.contains(host) }, set: { on in
                                if on { monitor.selection.append(host) } else { monitor.selection.removeAll { $0 == host } }
                            })).toggleStyle(.checkbox)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                Text("\(monitor.selection.count) selected").font(.caption)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(monitor.hosts, id: \.self) { host in
                            Server(host: host, reading: monitor.readings[host],
                                   busy: monitor.busy.contains(host), retry: monitor.nextPoll(host))
                        }
                        if monitor.hosts.isEmpty { Text("Use the sliders above to choose servers.") }
                    }
                }
                HStack {
                    Circle().fill(monitor.busy.isEmpty ? colors[.idle] : colors[.refreshing]).frame(width: 6, height: 6)
                    if !monitor.busy.isEmpty {
                        Text("Refreshing…")
                    } else if monitor.interval == .manual {
                        Text("Manual refresh")
                    } else {
                        Text("Every \(monitor.interval.label)")
                    }
                    Spacer()
                    Text("\(monitor.readings.values.reduce(0) { $0 + $1.cards.count }) GPUs reporting")
                }.font(.caption).foregroundStyle(colors[.footer]).padding(.horizontal, 6)
            }
        }.padding(14).background(colors[.panel]).clipShape(RoundedRectangle(cornerRadius: 20))
            .foregroundStyle(colors[.title]).tint(colors[.accent])
            .environmentObject(colors).preferredColorScheme(colors.scheme)
    }
}

struct ResizableDashboard: View {
    let dashboard: Dashboard
    static let defaultWidth: CGFloat = 380
    static let minimumSize = NSSize(width: 304, height: 240)

    var body: some View {
        GeometryReader { geometry in
            // Scale controls uniformly. Extra height belongs to the scrolling server list.
            let size = geometry.size
            let scale = min(1.6, max(0.8, size.width / Self.defaultWidth))
            dashboard
                .frame(width: size.width / scale, height: size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
    }
}

// Keep the native outer resize border and extend its hit area into the panel padding.
final class ResizeContainer: NSView {
    typealias Position = NSCursor.FrameResizePosition
    private var drag: (position: Position, start: NSPoint, frame: NSRect)?

    init(content: NSView, size: NSSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError("Use init(content:size:)") }

    // L-shaped corner targets leave the chip and collapse button clickable.
    private var zones: [(NSRect, Position)] {
        let w = bounds.width, h = bounds.height
        let edge = min(16, 14 * w / ResizableDashboard.defaultWidth)
        let corner: CGFloat = 34
        func cornerZone(_ position: Position, right: Bool, top: Bool) -> [(NSRect, Position)] {
            let horizontal = NSRect(x: right ? w - corner : 0, y: top ? h - edge : 0,
                                    width: corner, height: edge)
            let vertical = NSRect(x: right ? w - edge : 0, y: top ? h - corner : edge,
                                  width: edge, height: corner - edge)
            return [(horizontal, position), (vertical, position)]
        }
        var result = cornerZone(.topLeft, right: false, top: true)
        result += cornerZone(.topRight, right: true, top: true)
        result += cornerZone(.bottomLeft, right: false, top: false)
        result += cornerZone(.bottomRight, right: true, top: false)
        return result + [
            (NSRect(x: corner, y: 0, width: w-2*corner, height: edge), .bottom),
            (NSRect(x: corner, y: h-edge, width: w-2*corner, height: edge), .top),
            (NSRect(x: 0, y: corner, width: edge, height: h-2*corner), .left),
            (NSRect(x: w-edge, y: corner, width: edge, height: h-2*corner), .right)
        ]
    }

    func position(at point: NSPoint) -> Position? {
        zones.first { $0.0.contains(point) }?.1
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if position(at: convert(point, from: superview)) != nil { return self }
        return super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        for (rect, position) in zones {
            addCursorRect(rect, cursor: .frameResize(position: position, directions: .all))
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window, let position = position(at: convert(event.locationInWindow, from: nil)) else { return }
        drag = (position, window.convertPoint(toScreen: event.locationInWindow), window.frame)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let drag else { return }
        let pointer = window.convertPoint(toScreen: event.locationInWindow)
        let dx = pointer.x - drag.start.x, dy = pointer.y - drag.start.y
        var frame = drag.frame
        switch drag.position {
        case .left, .topLeft, .bottomLeft:
            frame.size.width = max(window.minSize.width, frame.width - dx)
            frame.origin.x = drag.frame.maxX - frame.width
        case .right, .topRight, .bottomRight:
            frame.size.width = max(window.minSize.width, frame.width + dx)
        default: break
        }
        switch drag.position {
        case .bottom, .bottomLeft, .bottomRight:
            frame.size.height = max(window.minSize.height, frame.height - dy)
            frame.origin.y = drag.frame.maxY - frame.height
        case .top, .topLeft, .topRight:
            frame.size.height = max(window.minSize.height, frame.height + dy)
        default: break
        }
        window.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) { drag = nil }
}

class Panel: NSPanel {
    // Stay above other apps' floating palettes without covering menus or system alerts.
    static let pinnedLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    static let spaces: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    static let pinnedSpaces = spaces.union(.canJoinAllApplications)

    override var canBecomeKey: Bool { true }
}

class Delegate: NSObject, NSApplicationDelegate {
    let monitor = Monitor()
    let controls = PanelControls()
    let colors = Palette()
    lazy var editor: NSWindow = {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: ColorEditor.size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Customize Colors"
        window.isReleasedWhenClosed = false
        window.level = Panel.pinnedLevel
        window.contentView = NSHostingView(rootView: ColorEditor(colors: colors) { [weak window] in window?.close() })
        return window
    }()
    let chip = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 44, height: 40),
                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let menu = NSMenu()
    let intervals = NSMenu(title: "Refresh Interval")
    let visibilityItem = NSMenuItem(title: "Collapse to Chip", action: #selector(toggle), keyEquivalent: "")
    let pinItem = NSMenuItem(title: "Pin the window", action: #selector(pin), keyEquivalent: "")
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let panel = Panel(contentRect: .zero, styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
    func applicationDidFinishLaunching(_ notification: Notification) {
        let area = NSScreen.main!.visibleFrame
        let height = min(626, area.height - 30)
        let width = ResizableDashboard.defaultWidth
        panel.minSize = ResizableDashboard.minimumSize
        panel.setFrame(NSRect(x: area.maxX - width - 17, y: area.maxY - height - 16,
                              width: width, height: height), display: false)
        panel.setFrameAutosaveName("GPUPosition")
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovable = true
        chip.backgroundColor = .clear
        chip.isOpaque = false
        chip.hasShadow = true
        chip.hidesOnDeactivate = false
        chip.collectionBehavior = Panel.pinnedSpaces
        chip.level = Panel.pinnedLevel
        chip.contentView = NSHostingView(rootView: RestoreChip(colors: colors) { [weak self] in self?.show() })
        colors.onStatusIconChange = { [weak self] color in
            let icon = NSImage(systemSymbolName: "memorychip", accessibilityDescription: "GPU Memory")
            if let color {
                let tinted = icon?.withSymbolConfiguration(.init(paletteColors: [NSColor(color)]))
                tinted?.isTemplate = false
                self?.item.button?.image = tinted
            } else {
                self?.item.button?.image = icon
            }
        }
        colors.onStatusIconChange?(colors.statusColor)
        let customize = NSMenuItem(title: "Customize Colors…", action: #selector(customizeColors), keyEquivalent: "")
        let refresh = NSMenuItem(title: "Refresh Now", action: #selector(refreshNow), keyEquivalent: "")
        let frequency = NSMenuItem(title: "Refresh Interval", action: nil, keyEquivalent: "")
        for value in RefreshInterval.allCases {
            let option = intervals.addItem(withTitle: value.label, action: #selector(changeInterval(_:)), keyEquivalent: "")
            option.target = self
            option.tag = value.rawValue
            option.state = monitor.interval == value ? .on : .off
        }
        frequency.submenu = intervals
        for entry in [visibilityItem, pinItem, refresh, frequency, customize, NSMenuItem(title: "Quit GPU Memory", action: #selector(quit), keyEquivalent: "")] {
            entry.target = self
            menu.addItem(entry)
        }
        item.menu = menu
        controls.togglePin = { [weak self] in self?.pin() }
        controls.collapse = { [weak self] in self?.collapse() }
        applyPin()
        let dashboard = Dashboard(colors: colors, controls: controls, menu: menu, monitor: monitor)
        let hostingView = NSHostingView(rootView: ResizableDashboard(dashboard: dashboard))
        hostingView.sizingOptions = [] // AppKit owns the frame and restores the saved size.
        panel.contentView = ResizeContainer(content: hostingView, size: panel.frame.size)
        show()
        monitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) { monitor.stop() }

    @objc func refreshNow() { monitor.refresh() }

    @objc func changeInterval(_ sender: NSMenuItem) {
        guard let interval = RefreshInterval(rawValue: sender.tag) else { return }
        monitor.setInterval(interval)
        for option in intervals.items { option.state = option === sender ? .on : .off }
    }

    @objc func customizeColors() {
        show()
        if !editor.isVisible, let area = panel.screen?.visibleFrame {
            let width = editor.frame.width
            let left = panel.frame.minX - width - 12
            let x = left >= area.minX ? left : panel.frame.maxX + 12
            editor.setFrameTopLeftPoint(NSPoint(x: min(x, area.maxX - width),
                y: min(area.maxY, max(panel.frame.maxY, area.minY + editor.frame.height))))
        }
        editor.makeKeyAndOrderFront(nil)
    }

    func show() {
        monitor.setCollapsed(false)
        chip.orderOut(nil)
        visibilityItem.title = "Collapse to Chip"
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func collapse() {
        monitor.setCollapsed(true)
        visibilityItem.title = "Show GPU Memory"
        chip.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: panel.frame.maxY))
        chip.orderFrontRegardless()
        panel.orderOut(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return true }

    @objc func toggle() {
        if panel.isVisible { collapse() } else { show() }
    }

    func applyPin() {
        panel.isFloatingPanel = controls.pinned
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = controls.pinned ? Panel.pinnedSpaces : Panel.spaces
        panel.level = controls.pinned ? Panel.pinnedLevel : .normal
        pinItem.state = controls.pinned ? .on : .off
    }

    @objc func pin() {
        controls.pinned.toggle()
        UserDefaults.standard.set(controls.pinned, forKey: "keepOnTop")
        applyPin()
        show()
    }
    @objc func quit() { NSApp.terminate(nil) }
}

if CommandLine.arguments.dropFirst().first == "--check" {
    let hosts = CommandLine.arguments.dropFirst(2)
    guard !hosts.isEmpty else {
        print("Usage: GPUMemory --check <ssh-alias> [ssh-alias ...]")
        exit(2)
    }
    let known = Set(aliases())
    var failed = false
    for host in hosts {
        guard known.contains(host) else {
            print(host, "Unknown SSH alias")
            failed = true
            continue
        }
        let reading = query(host)
        print(host, reading.cards.count, reading.error ?? "OK")
        if reading.cards.isEmpty { failed = true }
    }
    exit(failed ? 1 : 0)
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.run()
