import SwiftUI
import AppKit

// Keep the native outer resize border and extend its hit area into the panel padding.
final class ResizeContainer: NSView {
    typealias Position = NSCursor.FrameResizePosition
    private var drag: (position: Position, start: NSPoint, frame: NSRect)?
    var layout = PanelLayout() {
        didSet { window?.invalidateCursorRects(for: self) }
    }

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
        let edge: CGFloat
        if layout.horizontal {
            edge = 10
        } else if layout.compact {
            edge = layout.usesTightSpacing(at: bounds.size) ? 9 : 14
        } else {
            edge = min(16, 14 * w / PanelLayout.standardWidth)
        }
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
    lazy var serverPicker: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "SSH Servers"
        window.isReleasedWhenClosed = false
        window.level = Panel.pinnedLevel
        window.contentView = NSHostingView(rootView: ServerPicker(monitor: monitor, colors: colors) { [weak window] in
            window?.close()
        })
        return window
    }()
    let menu = NSMenu()
    let intervals = NSMenu(title: "Refresh Interval")
    let visibilityItem = NSMenuItem(title: "Collapse to Chip", action: #selector(toggle), keyEquivalent: "")
    let pinItem = NSMenuItem(title: "Pin the window", action: #selector(pin), keyEquivalent: "")
    let compactItem = NSMenuItem(title: "Super Compact", action: #selector(toggleCompact), keyEquivalent: "")
    let horizontalItem = NSMenuItem(title: "Horizontal", action: #selector(toggleHorizontal), keyEquivalent: "")
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let panel = Panel(contentRect: .zero, styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
    func applicationDidFinishLaunching(_ notification: Notification) {
        restorePanelFrame()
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
        let servers = NSMenuItem(title: "Choose SSH Servers…", action: #selector(chooseServers), keyEquivalent: "")
        let quit = NSMenuItem(title: "Quit GPU Memory", action: #selector(quit), keyEquivalent: "")
        for entry in [visibilityItem, pinItem, compactItem, horizontalItem, servers, refresh, frequency, customize, quit] {
            entry.target = self
            menu.addItem(entry)
        }
        item.menu = menu
        controls.togglePin = { [weak self] in self?.pin() }
        controls.collapse = { [weak self] in self?.collapse() }
        controls.chooseServers = { [weak self] in self?.chooseServers() }
        applyPin()
        updateLayoutMenu()
        let dashboard = Dashboard(colors: colors, controls: controls, menu: menu, monitor: monitor)
        let hostingView = NSHostingView(rootView: dashboard)
        hostingView.sizingOptions = [] // AppKit owns the frame and restores the saved size.
        let container = ResizeContainer(content: hostingView, size: panel.frame.size)
        container.layout = controls.layout
        panel.contentView = container
        show()
        monitor.start()
    }

    private func restorePanelFrame(on preferredScreen: NSScreen? = nil) {
        let layout = controls.layout
        guard let fallback = preferredScreen ?? NSScreen.main else { return }
        panel.setFrameAutosaveName("")
        panel.minSize = layout.minimumSize
        panel.setFrame(layout.defaultFrame(in: fallback.visibleFrame), display: false)
        if panel.setFrameUsingName(layout.frameName, force: true) {
            let frame = panel.frame
            let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }
            let fitted = screen.map { layout.fittedFrame(frame, in: $0.visibleFrame) }
                ?? layout.defaultFrame(in: fallback.visibleFrame)
            panel.setFrame(fitted, display: true)
        }
        panel.setFrameAutosaveName(layout.frameName)
    }

    private func updateLayoutMenu() {
        compactItem.state = controls.layout.compact ? .on : .off
        horizontalItem.state = controls.layout.horizontal ? .on : .off
    }

    private func setLayout(_ layout: PanelLayout) {
        let screen = (panel.isVisible ? panel.screen : chip.screen) ?? NSScreen.main
        panel.saveFrame(usingName: controls.layout.frameName)
        controls.layout = layout
        UserDefaults.standard.set(layout.compact, forKey: "compactMode")
        UserDefaults.standard.set(layout.horizontal, forKey: "horizontalMode")
        restorePanelFrame(on: screen)
        (panel.contentView as? ResizeContainer)?.layout = layout
        updateLayoutMenu()
        show()
    }

    @objc func toggleCompact() {
        setLayout(PanelLayout(compact: !controls.layout.compact, horizontal: controls.layout.horizontal))
    }

    @objc func toggleHorizontal() {
        setLayout(PanelLayout(compact: controls.layout.compact, horizontal: !controls.layout.horizontal))
    }

    @objc func chooseServers() {
        if !serverPicker.isVisible {
            monitor.selection = monitor.hosts
            monitor.choices = monitor.selection + aliases().filter { !monitor.selection.contains($0) }
            monitor.search = ""
            if let area = (panel.isVisible ? panel.screen : chip.screen)?.visibleFrame ?? NSScreen.main?.visibleFrame {
                let frame = panel.isVisible ? panel.frame : chip.frame
                let size = serverPicker.frame.size
                let x = controls.layout.horizontal ? frame.midX - size.width / 2 : frame.minX - size.width - 10
                let top = controls.layout.horizontal ? frame.minY - 8 : frame.maxY
                serverPicker.setFrameTopLeftPoint(NSPoint(x: min(max(x, area.minX), area.maxX - size.width),
                    y: min(max(top, area.minY + size.height), area.maxY)))
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        serverPicker.makeKeyAndOrderFront(nil)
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
