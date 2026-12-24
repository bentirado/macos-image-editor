import SwiftUI
import AppKit
import Combine

/// Docked color controls shared by the brush's primary and secondary paints.
struct ColorsPanel: View {
    @Binding var primary: PaintColor
    @Binding var secondary: PaintColor
    @State private var editingSecondary = false
    var onExpansionChange: (Bool) -> Void = { _ in }
    @State private var expanded = false
    @State private var hue: Double = 0
    @State private var saturation: Double = 0
    @State private var value: Double = 1

    private var current: PaintColor { editingSecondary ? secondary : primary }
    private func setColor(_ color: PaintColor) {
        if editingSecondary { secondary = color } else { primary = color }
    }
    private func sync() {
        let hsv = current.hsv
        hue = hsv.hue
        saturation = hsv.saturation
        value = hsv.value
    }
    private func update() {
        setColor(PaintColor(hue: hue, saturation: saturation, value: value, alpha: current.alpha))
    }

    /// A grid of neutral and chromatic shades for quick selection.
    private var palette: [PaintColor] {
        (0..<5).flatMap { row in
            (0..<12).map { column -> PaintColor in
                if column == 0 {
                    let gray = Double(4 - row) / 4
                    return PaintColor(red: gray, green: gray, blue: gray)
                }
                let saturation = [0.25, 0.55, 1.0, 1.0, 1.0][row]
                let value = [1.0, 1.0, 1.0, 0.75, 0.45][row]
                return PaintColor(hue: Double(column - 1) / 11, saturation: saturation, value: value)
            }
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            compactControls.frame(width: 216)
            if expanded {
                expandedControls.frame(width: 218)
            }
        }
        .onChange(of: expanded) { _, new in onExpansionChange(new) }
        .onAppear { sync() }
        .onChange(of: editingSecondary) { _, _ in sync() }
    }

    private var compactControls: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                VStack(alignment: .trailing, spacing: 0) {
                    Button(expanded ? "Less" : "More") { expanded.toggle() }
                        .controlSize(.small)
                    colorWheel
                        .frame(width: 154, height: 154)
                        .accessibilityIdentifier("colors-wheel")
                        .padding(.trailing, 14)
                }
                .frame(width: 216, alignment: .trailing)
                HStack(alignment: .top, spacing: 2) {
                    ZStack(alignment: .topLeading) {
                        swatch(secondary, title: "Secondary", selected: editingSecondary) { editingSecondary = true; sync() }
                            .offset(x: 16, y: 12)
                        swatch(primary, title: "Primary", selected: !editingSecondary) { editingSecondary = false; sync() }
                    }
                    .frame(width: 44, height: 44, alignment: .topLeading)
                    Button {
                        let old = primary
                        primary = secondary
                        secondary = old
                        sync()
                    } label: { Image(systemName: "arrow.left.arrow.right") }
                    .buttonStyle(.plain)
                    .help("Swap colors")
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(16), spacing: 1), count: 12), spacing: 1) {
                ForEach(palette.indices, id: \.self) { index in
                    Button {
                        let c = palette[index]
                        setColor(PaintColor(red: c.red, green: c.green, blue: c.blue, alpha: current.alpha))
                        sync()
                    } label: {
                        Rectangle().fill(Color(nsColor: palette[index].nsColor)).frame(width: 16, height: 13)
                    }.buttonStyle(.plain).accessibilityLabel("Palette color \(index + 1)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("colors-palette")
            .padding(.top, 6)
        }
    }

    private var colorWheel: some View {
        GeometryReader { proxy in
            let d = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, Color(red: 1, green: 0, blue: 1), .red], center: .center))
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: d/2))
                Circle().strokeBorder(.secondary.opacity(0.35))
                Circle().strokeBorder(.black, lineWidth: 2)
                    .background(Circle().fill(.white.opacity(0.2)))
                    .frame(width: 10, height: 10)
                    .offset(x: cos(hue * 2 * .pi) * saturation * d/2,
                            y: sin(hue * 2 * .pi) * saturation * d/2)
            }
            .frame(width: d, height: d)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                let x = event.location.x - d/2, y = event.location.y - d/2
                hue = (atan2(y, x) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                saturation = min(1, hypot(x, y) / (d/2))
                let selected = current.selectingWheelColor(hue: hue, saturation: saturation)
                value = selected.hsv.value
                setColor(selected)
            })
        }
    }

    private var expandedControls: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("RGB").font(.caption.weight(.semibold))
            channelRows(["R", "G", "B"])
            HexColorField(color: current) { setColor($0); sync() }
            Text("HSV").font(.caption.weight(.semibold)).padding(.top, 4)
            channelRows(["H", "S", "V"])
            Text("Opacity - Alpha").font(.caption.weight(.semibold)).padding(.top, 4)
            HStack {
                Slider(value: Binding(get: { current.alpha }, set: {
                    setColor(PaintColor(red: current.red, green: current.green, blue: current.blue, alpha: $0))
                }), in: 0...1)
                Text("\(Int((current.alpha * 255).rounded()))").monospacedDigit().frame(width: 32)
            }
        }
        .font(.caption)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("color-values")
    }

    private func channelRows(_ channels: [String]) -> some View {
        ForEach(channels, id: \.self) { channel in
            HStack(spacing: 4) {
                Text(channel).frame(width: 14)
                Slider(value: Binding(get: { component(channel) }, set: { change(channel, to: $0) }), in: 0...1)
                Text("\(Int((component(channel) * (channel == "H" ? 360 : 255)).rounded()))")
                    .monospacedDigit().frame(width: 32)
            }
        }
    }

    private func component(_ channel: String) -> Double {
        switch channel {
        case "R": current.red
        case "G": current.green
        case "B": current.blue
        case "H": hue
        case "S": saturation
        default: value
        }
    }
    private func change(_ channel: String, to v: Double) {
        switch channel {
        case "H": hue = v; update()
        case "S": saturation = v; update()
        case "V": value = v; update()
        default:
            setColor(PaintColor(red: channel == "R" ? v : current.red,
                                green: channel == "G" ? v : current.green,
                                blue: channel == "B" ? v : current.blue, alpha: current.alpha))
            sync()
        }
    }
    private func swatch(_ color: PaintColor, title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Canvas { context, size in
                    let cell: CGFloat = 7
                    context.fill(Path(CGRect(origin: .zero, size: size)),
                                 with: .color(Color(nsColor: .lightGray)))
                    for row in 0..<4 {
                        for column in 0..<4 where (row + column).isMultiple(of: 2) {
                            let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell,
                                              width: cell, height: cell)
                            context.fill(Path(rect), with: .color(.white))
                        }
                    }
                }
                RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: color.nsColor))
            }
            .frame(width: 28, height: 28)
            .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(selected ? Color.accentColor : .secondary, lineWidth: selected ? 3 : 1))
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

/// Edits an sRGB hexadecimal color while preserving alpha.
private struct HexColorField: View {
    let color: PaintColor
    let onChange: (PaintColor) -> Void
    @State private var draft = ""
    private var hex: String { String(format: "%02X%02X%02X", Int((color.red*255).rounded()), Int((color.green*255).rounded()), Int((color.blue*255).rounded())) }
    var body: some View {
        HStack {
            Text("Hex").font(.caption)
            TextField("RRGGBB", text: $draft)
                .onSubmit {
                    let clean = draft.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                    guard clean.count == 6, let n = UInt32(clean, radix: 16) else { draft = hex; return }
                    onChange(PaintColor(red: Double((n >> 16) & 255)/255, green: Double((n >> 8) & 255)/255,
                                        blue: Double(n & 255)/255, alpha: color.alpha))
                }
        }.onAppear { draft = hex }.onChange(of: hex) { _, new in draft = new }
    }
}

/// Controls brush diameter in image pixels and normalized coverage settings.
struct BrushControls: View {
    @Binding var settings: BrushSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Brush").font(.headline)
            HStack { Text("Size"); Slider(value: $settings.size, in: 1...200); Text("\(Int(settings.size)) px").monospacedDigit() }
            HStack { Text("Opacity"); Slider(value: $settings.opacity, in: 0...1); Text("\(Int(settings.opacity*100))%").monospacedDigit() }
            HStack { Text("Hardness"); Slider(value: $settings.hardness, in: 0...1); Text("\(Int(settings.hardness*100))%").monospacedDigit() }
        }.font(.caption)
    }
}

/// Horizontal controls shown above the canvas while painting.
struct BrushToolbar: View {
    @Binding var settings: BrushSettings

    var body: some View {
        HStack(spacing: 14) {
            Text("Brush").font(.headline)
            HStack { Text("Size"); Slider(value: $settings.size, in: 1...200).frame(width: 100); Text("\(Int(settings.size)) px") }
            HStack { Text("Opacity"); Slider(value: $settings.opacity, in: 0...1).frame(width: 90); Text("\(Int(settings.opacity * 100))%") }
            HStack { Text("Hardness"); Slider(value: $settings.hardness, in: 0...1).frame(width: 90); Text("\(Int(settings.hardness * 100))%") }
        }
        .font(.caption)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Owns the Colors utility window for one editor.
@MainActor
final class ColorsWindowController: NSObject, ObservableObject, NSWindowDelegate {
    @Published var isVisible = true {
        didSet {
            guard isVisible != oldValue else { return }
            if isVisible { panel?.orderFront(nil) } else { panel?.orderOut(nil) }
        }
    }
    private var panel: NSPanel?

    func configure(primary: Binding<PaintColor>, secondary: Binding<PaintColor>) {
        guard panel == nil else { return }
#if DEBUG
        // Canvas UI tests run on small displays where the floating panel can cover the canvas.
        if ProcessInfo.processInfo.environment["IMAGE_EDITOR_UI_TEST_HIDE_COLORS"] == "1" {
            isVisible = false
        }
#endif
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 285),
                             styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.title = "Colors"
        window.isFloatingPanel = true
        window.hidesOnDeactivate = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        let hosting = NSHostingView(rootView: ColorsPanel(primary: primary, secondary: secondary,
            onExpansionChange: { [weak self] expanded in self?.resize(expanded: expanded) }).padding(12))
        hosting.sizingOptions = []
        window.contentView = hosting
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: visible.minX + 12, y: visible.minY + 12))
        } else {
            window.center()
        }
        panel = window
        if isVisible { window.orderFront(nil) }
    }

    /// Keeps the top edge fixed while making room for the color values column.
    private func resize(expanded: Bool) {
        guard let panel else { return }
        let old = panel.frame
        var frame = old
        frame.size.width += expanded ? 230 : -230
        if let screen = panel.screen?.visibleFrame {
            frame.origin.x = max(screen.minX, min(frame.minX, screen.maxX - frame.width))
        }
        panel.setFrame(frame, display: true)
    }

    func windowWillClose(_ notification: Notification) {
        isVisible = false
    }

    func close() {
        panel?.close()
        panel = nil
    }
}
