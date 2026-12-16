import SwiftUI
import AppKit

enum Paint: String, CaseIterable {
    case panel, card, title, server, details, index, memory, percent
    case usage, warning, track, error
    case statusIcon, icons, logo, pin, accent, footer, idle, refreshing, chip, chipIcon

    var spec: (label: String, rgb: Int) {
        switch self {
        case .panel: return ("Panel background", 0x12161D)
        case .card: return ("Server background", 0x1F242B)
        case .title: return ("Panel title", 0xF2F2F7)
        case .server: return ("Server names", 0xF2F2F7)
        case .details: return ("GPU model, time and units", 0xA6A7AC)
        case .index: return ("GPU labels", 0xA6A7AC)
        case .memory: return ("Memory values", 0xF2F2F7)
        case .percent: return ("Percentages", 0xF2F2F7)
        case .usage: return ("Memory in use", 0x52E0C2)
        case .warning: return ("High usage (90% or more)", 0xFF9F0A)
        case .track: return ("Unused memory", 0x363A40)
        case .error: return ("Connection errors", 0xFF9F0A)
        case .icons: return ("Toolbar buttons", 0xF2F2F7)
        case .statusIcon: return ("macOS menu bar icon", 0x52E0C2)
        case .logo: return ("Panel chip", 0x52E0C2)
        case .pin: return ("Active pin", 0x52E0C2)
        case .accent: return ("Selection and Save", 0x52E0C2)
        case .footer: return ("Footer text", 0xA6A7AC)
        case .idle: return ("Idle indicator", 0x92949A)
        case .refreshing: return ("Refresh indicator", 0x52E0C2)
        case .chip: return ("Collapsed background", 0x12161D)
        case .chipIcon: return ("Collapsed icon", 0x52E0C2)
        }
    }
}

final class Palette: ObservableObject {
    private let defaults: UserDefaults
    private let key = "widgetColors"
    @Published private var values: [String: Int]

    var onStatusIconChange: ((Color?) -> Void)?
    var statusColor: Color? { values[Paint.statusIcon.rawValue] == nil ? nil : self[.statusIcon] }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = defaults.dictionary(forKey: key) as? [String: Int] ?? [:]
    }

    subscript(_ paint: Paint) -> Color {
        get {
            let rgb = values[paint.rawValue] ?? paint.spec.rgb
            return Color(.sRGB, red: Double(rgb >> 16 & 255) / 255,
                         green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
        }
        set {
            guard let c = NSColor(newValue).usingColorSpace(.sRGB) else { return }
            func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
            values[paint.rawValue] = byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
            defaults.set(values, forKey: key)
            if paint == .statusIcon { onStatusIconChange?(statusColor) }
        }
    }

    func reset() {
        values = [:]
        defaults.removeObject(forKey: key)
        onStatusIconChange?(nil)
    }

    var scheme: ColorScheme {
        let c = NSColor(self[.panel]).usingColorSpace(.sRGB)!
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.55 ? .light : .dark
    }
}

struct ColorEditor: View {
    static let size = NSSize(width: 350, height: 560)
    @ObservedObject var colors: Palette
    let close: () -> Void

    func group(_ title: String, _ paints: [Paint]) -> some View {
        Section(title) {
            ForEach(paints, id: \.self) { paint in
                ColorPicker(paint.spec.label, selection: Binding(
                    get: { colors[paint] }, set: { colors[paint] = $0 }
                ), supportsOpacity: false)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                group("Panel", [.panel, .card, .title, .server, .details])
                group("GPU memory", [.usage, .warning, .track, .index, .memory, .percent, .error])
                group("Controls", [.logo, .icons, .pin, .accent, .statusIcon])
                group("Status", [.footer, .idle, .refreshing])
                group("Collapsed chip", [.chip, .chipIcon])
            }.formStyle(.grouped)
            Divider()
            HStack {
                Button("Restore Defaults") { colors.reset() }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }.padding()
        }.frame(width: Self.size.width, height: Self.size.height)
    }
}

struct RestoreChip: View {
    @ObservedObject var colors: Palette
    let restore: () -> Void
    var body: some View {
        Button(action: restore) {
            Image(systemName: "memorychip").font(.title2).foregroundStyle(colors[.chipIcon])
                .frame(width: 44, height: 40).background(colors[.chip], in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Show GPU Memory").help("Show GPU Memory")
    }
}
