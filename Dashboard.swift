import SwiftUI
import AppKit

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

struct PanelLayout: Equatable {
    var compact = false
    var horizontal = false

    static let standardWidth: CGFloat = 380
    static let compactToolbarWidth: CGFloat = 210

    var frameName: String {
        switch (compact, horizontal) {
        case (false, false): return "GPUPosition"
        case (true, false): return "GPUPositionCompact"
        case (false, true): return "GPUPositionHorizontal"
        case (true, true): return "GPUPositionHorizontalCompact"
        }
    }

    var minimumSize: NSSize {
        if horizontal { return NSSize(width: 380, height: compact ? 66 : 102) }
        return compact ? NSSize(width: 128, height: 96) : NSSize(width: 304, height: 240)
    }

    func usesTightSpacing(at size: NSSize) -> Bool {
        compact && !horizontal && (size.width < Self.compactToolbarWidth || size.height < 155)
    }

    func defaultFrame(in area: NSRect) -> NSRect {
        if horizontal {
            let width = min(area.width - 24, compact ? 940 : 1400)
            let height: CGFloat = compact ? 72 : 116
            return NSRect(x: area.midX - width / 2, y: area.maxY - height - 6, width: width, height: height)
        }
        let width = compact ? 300 : Self.standardWidth
        let height = min(compact ? 310 : 626, area.height - 30)
        return NSRect(x: area.maxX - width - 17, y: area.maxY - height - 16, width: width, height: height)
    }

    func fittedFrame(_ frame: NSRect, in area: NSRect) -> NSRect {
        let width = min(max(frame.width, minimumSize.width), area.width)
        let height = min(max(frame.height, minimumSize.height), area.height)
        let x = min(max(frame.minX, area.minX), area.maxX - width)
        let y = min(max(frame.maxY - height, area.minY), area.maxY - height)
        return NSRect(x: x, y: y, width: width, height: height)
    }
}

final class PanelControls: ObservableObject {
    @Published var pinned = UserDefaults.standard.bool(forKey: "keepOnTop")
    @Published var layout = PanelLayout(compact: UserDefaults.standard.bool(forKey: "compactMode"),
                                        horizontal: UserDefaults.standard.bool(forKey: "horizontalMode"))
    var togglePin: () -> Void = {}
    var collapse: () -> Void = {}
    var chooseServers: () -> Void = {}
}

struct GPUUsageBar: View {
    @EnvironmentObject var colors: Palette
    let gpu: GPU

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(colors[.track])
                .overlay(alignment: .leading) {
                    Capsule().fill(gpu.fraction >= 0.9 ? colors[.warning] : colors[.usage])
                        .frame(width: geo.size.width * gpu.fraction)
                }
        }
        .frame(height: 6)
        .accessibilityLabel("GPU \(gpu.index)")
        .accessibilityValue(Text(gpu.fraction, format: .percent.precision(.fractionLength(0))))
    }
}

struct Server: View {
    @EnvironmentObject var colors: Palette
    let host: String
    let reading: Reading?
    let busy: Bool
    let retry: Date?
    let layout: PanelLayout
    var tightSpacing = false

    var body: some View {
        VStack(alignment: .leading, spacing: tightSpacing ? 3 : (layout.horizontal || layout.compact ? 5 : 8)) {
            header
            if let reading, reading.error == nil {
                if layout.horizontal {
                    HStack(alignment: .top, spacing: 7) {
                        ForEach(reading.cards, id: \.index) { gpu in
                            if layout.compact {
                                GPUUsageBar(gpu: gpu).frame(width: 38)
                            } else {
                                horizontalGPU(gpu)
                            }
                        }
                    }
                } else if layout.compact {
                    ForEach(reading.cards, id: \.index) { GPUUsageBar(gpu: $0) }
                } else {
                    detailedRows(reading.cards)
                }
            } else if let error = reading?.error, !layout.compact {
                errorStatus(error)
            }
        }
        .padding(tightSpacing ? 6 : (layout.horizontal ? (layout.compact ? 7 : 9) : (layout.compact ? 10 : 14)))
        .frame(minWidth: layout.horizontal ? (layout.compact ? 108 : 180) : nil,
               maxWidth: layout.horizontal ? nil : .infinity, alignment: .leading)
        .background(colors[.card], in: RoundedRectangle(cornerRadius: layout.horizontal ? 8 : 13))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(host).foregroundStyle(colors[.server])
                .font(.system(size: layout.compact || layout.horizontal ? 12 : 14, weight: .semibold))
                .lineLimit(1)
                .help(host)
            if !layout.compact {
                if layout.horizontal, let reading, reading.error == nil {
                    Text(gpuModels(reading.cards)).lineLimit(1).foregroundStyle(colors[.details])
                }
                Spacer(minLength: 0)
                if let reading {
                    Text(reading.time, style: .time).foregroundStyle(colors[.details])
                } else if busy {
                    spinner
                } else {
                    Text("Click Refresh to check").foregroundStyle(colors[.details])
                }
            } else if let error = reading?.error {
                Spacer(minLength: 0)
                if busy { spinner } else {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(colors[.error]).accessibilityLabel(error)
                }
            } else if reading == nil {
                Spacer(minLength: 0)
                if busy { spinner } else {
                    Image(systemName: "minus.circle").foregroundStyle(colors[.details])
                        .accessibilityLabel("Awaiting first reading")
                }
            }
        }.font(.caption)
    }

    private var spinner: some View { ProgressView().controlSize(.small).frame(width: 16, height: 16) }

    private func gpuModels(_ cards: [GPU]) -> String {
        let models = Set(cards.map(\.model))
        if models.count == 1, let model = models.first { return "\(cards.count) × \(model)" }
        return "\(cards.count) GPUs"
    }

    private func errorStatus(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(error).foregroundStyle(colors[.error])
                .lineLimit(layout.horizontal ? 1 : 3).help(error)
            if busy {
                Text("Retrying…")
            } else if let retry {
                HStack(spacing: 4) {
                    Text("Retry in")
                    Text(retry, style: .timer)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(colors[.details])
        .frame(width: layout.horizontal ? 200 : nil, alignment: .leading)
    }

    private func detailedRows(_ cards: [GPU]) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(gpuModels(cards))
                Spacer()
                Text("Used / total GiB")
            }.font(.caption).foregroundStyle(colors[.details])
            ForEach(cards, id: \.index) { gpu in
                HStack(spacing: 9) {
                    Text("GPU \(gpu.index)").foregroundStyle(colors[.index])
                    GPUUsageBar(gpu: gpu)
                    Text(memory(gpu)).foregroundStyle(colors[.memory]).frame(width: 92, alignment: .trailing)
                    Text(gpu.fraction, format: .percent.precision(.fractionLength(0)))
                        .foregroundStyle(colors[.percent]).frame(width: 33, alignment: .trailing)
                }
                .font(.system(size: 11, design: .monospaced))
                .help(gpuDetails(gpu))
            }
        }
    }

    private func horizontalGPU(_ gpu: GPU) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                Text("GPU \(gpu.index)").foregroundStyle(colors[.index])
                Spacer(minLength: 0)
                Text(gpu.fraction, format: .percent.precision(.fractionLength(0)))
                    .foregroundStyle(colors[.percent])
            }
            GPUUsageBar(gpu: gpu)
            Text(String(format: "%.1f/%.1f GiB", gpu.used / 1024, gpu.total / 1024))
                .foregroundStyle(colors[.memory]).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: 66)
        .font(.system(size: 10, design: .monospaced))
        .help(gpuDetails(gpu))
    }

    private func memory(_ gpu: GPU) -> String {
        String(format: "%.1f / %.1f", gpu.used / 1024, gpu.total / 1024)
    }

    private func gpuDetails(_ gpu: GPU) -> String {
        "\(gpu.model) · \(Int(gpu.used)) / \(Int(gpu.total)) MiB"
    }
}

struct Dashboard: View {
    @ObservedObject var colors: Palette
    @ObservedObject var controls: PanelControls
    let menu: NSMenu
    @ObservedObject var monitor: Monitor

    private var layout: PanelLayout { controls.layout }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let scale: CGFloat = layout.compact || layout.horizontal ? 1
                : min(1.6, max(0.8, size.width / PanelLayout.standardWidth))
            content(at: size)
                .frame(width: size.width / scale, height: size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
        .foregroundStyle(colors[.title])
        .tint(colors[.accent])
        .environmentObject(colors)
        .preferredColorScheme(colors.scheme)
    }

    private func content(at size: NSSize) -> some View {
        let tightSpacing = layout.usesTightSpacing(at: size)
        let toolbarHeight: CGFloat = tightSpacing ? 24 : 28
        return Group {
            if layout.horizontal {
                HStack(spacing: 8) {
                    menuButton()
                    dragGrip()
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) { serverCards() }
                            .frame(maxHeight: .infinity)
                    }
                    toolbarButtons
                }
                .padding(.horizontal, 15).padding(.vertical, 10)
            } else {
                VStack(spacing: tightSpacing ? 4 : (layout.compact ? 7 : 12)) {
                    HStack(spacing: layout.compact ? 8 : 14) {
                        menuButton(height: toolbarHeight)
                        if layout.compact {
                            dragGrip(height: toolbarHeight, fillsWidth: true)
                        } else {
                            Text("GPU memory").font(.headline)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                .overlay { DragHandle().help("Drag to move the panel") }
                        }
                        if layout.compact && size.width < PanelLayout.compactToolbarWidth {
                            collapseButton
                        } else {
                            toolbarButtons
                        }
                    }.padding(.horizontal, tightSpacing ? 0 : 6).frame(height: toolbarHeight)
                    ScrollView {
                        VStack(spacing: tightSpacing ? 4 : (layout.compact ? 6 : 10)) {
                            serverCards(tightSpacing: tightSpacing)
                        }
                    }
                    if !layout.compact { footer }
                }.padding(tightSpacing ? 9 : 14)
            }
        }
        .buttonStyle(.plain)
        .background(colors[.panel])
        .clipShape(RoundedRectangle(cornerRadius: layout.horizontal ? 14 : 20))
    }

    @ViewBuilder private func serverCards(tightSpacing: Bool = false) -> some View {
        ForEach(monitor.hosts, id: \.self) { host in
            Server(host: host, reading: monitor.readings[host], busy: monitor.busy.contains(host),
                   retry: monitor.nextPoll(host), layout: layout, tightSpacing: tightSpacing)
        }
        if monitor.hosts.isEmpty {
            if layout.compact {
                Button(action: controls.chooseServers) {
                    Image(systemName: "plus.circle").foregroundStyle(colors[.icons])
                }.accessibilityLabel("Choose SSH servers")
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                Text("Use the sliders to choose servers.").font(.caption)
            }
        }
    }

    private func menuButton(height: CGFloat = 28) -> some View {
        Button {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } label: {
            Image(systemName: "memorychip").foregroundStyle(colors[.logo])
                .frame(width: 26, height: height).contentShape(Rectangle())
        }.accessibilityLabel("GPU Memory menu").help("GPU Memory menu")
    }

    private func dragGrip(height: CGFloat = 28, fillsWidth: Bool = false) -> some View {
        Image(systemName: "line.3.horizontal").rotationEffect(.degrees(90))
            .foregroundStyle(colors[.details])
            .frame(minWidth: 16, maxWidth: fillsWidth ? .infinity : 16)
            .frame(height: height)
            .overlay { DragHandle().help("Drag to move the panel") }
            .accessibilityHidden(true)
    }

    private var toolbarButtons: some View {
        HStack(spacing: layout.compact || layout.horizontal ? 8 : 14) {
            Button(action: controls.togglePin) {
                Image(systemName: controls.pinned ? "pin.fill" : "pin")
                    .foregroundStyle(controls.pinned ? colors[.pin] : colors[.icons])
                    .frame(width: 26, height: 28).contentShape(Rectangle())
            }
            .accessibilityLabel(controls.pinned ? "Unpin the window" : "Pin the window")
            .help(controls.pinned ? "Unpin the window" : "Pin the window")
            Button { monitor.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .disabled(monitor.hosts.allSatisfy { monitor.busy.contains($0) }).help("Refresh now")
            Button(action: controls.chooseServers) { Image(systemName: "slider.horizontal.3") }
                .accessibilityLabel("Choose SSH servers").help("Choose SSH servers")
            collapseButton
        }
        .foregroundStyle(colors[.icons])
    }

    private var collapseButton: some View {
        Button(action: controls.collapse) {
            Image(systemName: "xmark")
                .foregroundStyle(colors[.icons])
                .frame(minWidth: 18, minHeight: 20)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Collapse to a chip").help("Collapse to a chip")
    }

    private var footer: some View {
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
}

struct ServerPicker: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var colors: Palette
    let close: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            TextField("Search ~/.ssh/config", text: $monitor.search).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(monitor.choices.filter { monitor.search.isEmpty || $0.localizedCaseInsensitiveContains(monitor.search) },
                            id: \.self) { host in
                        Toggle(host, isOn: Binding(get: { monitor.selection.contains(host) }, set: { on in
                            if on { monitor.selection.append(host) }
                            else { monitor.selection.removeAll { $0 == host } }
                        })).toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            HStack {
                Text("\(monitor.selection.count) selected").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save") {
                    monitor.save(monitor.selection)
                    close()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .tint(colors[.accent])
    }
}
