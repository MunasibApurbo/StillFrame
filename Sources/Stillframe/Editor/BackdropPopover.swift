import AppKit
import SwiftUI

/// Liquid Glass popover for editing presentation background padding, preset gradients, radius, shadow, and aspect ratio.
struct BackdropControlsView: View {
    @State var backdrop: CanvasBackdrop
    let onChange: (CanvasBackdrop) -> Void
    @State private var headerTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    HoverSymbol(systemName: "rectangle.inset.filled", size: 13, weight: .semibold, active: backdrop.enabled, hoverTick: headerTick)
                    Text("Background")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if backdrop != CanvasBackdrop(enabled: backdrop.enabled) {
                    Button {
                        let wasEnabled = backdrop.enabled
                        backdrop = CanvasBackdrop(enabled: wasEnabled)
                        onChange(backdrop)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Reset")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.primary.opacity(0.09)))
                    }
                    .buttonStyle(.plain)
                    .help("Reset background settings")
                }
                Toggle("", isOn: Binding(
                    get: { backdrop.enabled },
                    set: { backdrop.enabled = $0; onChange(backdrop) }
                ))
                .labelsHidden()
                .toggleStyle(AccentSwitchStyle(compact: true))
            }
            .frame(height: 22)

            HStack(spacing: 0) {
                ForEach(BackdropPreset.allCases) { preset in
                    let selected = backdrop.customRGB == nil && backdrop.preset == preset
                    Button {
                        backdrop.preset = preset
                        backdrop.customRGB = nil
                        if !backdrop.enabled { backdrop.enabled = true }
                        onChange(backdrop)
                    } label: {
                        swatchCircle(selected: selected) {
                            presetSwatch(for: preset)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(preset.title)
                    .accessibilityLabel(preset.title)

                    Spacer(minLength: 4)
                }

                let customSelected = backdrop.customRGB != nil
                ZStack {
                    swatchCircle(selected: customSelected) {
                        if customSelected {
                            customColorValue
                        } else {
                            AngularGradient(
                                colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
                                center: .center
                            )
                            .overlay(Circle().fill(Color.white.opacity(0.10)))
                        }
                    }

                    ColorWellHitArea(color: customColorNSColor) { nextColor in
                        if let rgb = nextColor.usingColorSpace(.sRGB) {
                            backdrop.customRGB = [
                                Double(rgb.redComponent),
                                Double(rgb.greenComponent),
                                Double(rgb.blueComponent),
                                Double(rgb.alphaComponent)
                            ]
                            if !backdrop.enabled { backdrop.enabled = true }
                            onChange(backdrop)
                        }
                    }
                    .frame(width: 23, height: 23)
                    .clipShape(Circle())
                }
                .frame(width: 23, height: 23)
                .help("Custom solid color")
                .accessibilityLabel("Custom solid color")
            }

            Divider().opacity(0.22)

            VStack(spacing: 8) {
                sliderRow("Padding", value: $backdrop.padding, range: 0...120, suffix: " px")
                sliderRow("Corners", value: $backdrop.cornerRadius, range: 0...32, suffix: " px")
                sliderRow("Shadow", value: Binding(
                    get: { backdrop.shadow * 100 },
                    set: { backdrop.shadow = $0 / 100 }
                ), range: 0...100, suffix: "%")
            }

            Divider().opacity(0.22)

            VStack(alignment: .leading, spacing: 6) {
                Text("Aspect")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                GlassPillSegment(
                    options: BackdropAspect.allCases,
                    selection: Binding(
                        get: { backdrop.aspect },
                        set: { backdrop.aspect = $0; if !backdrop.enabled { backdrop.enabled = true }; onChange(backdrop) }
                    ),
                    title: \.title,
                    horizontalPadding: 6,
                    verticalPadding: 4.5,
                    fontSize: 11,
                    expandWidth: true
                )
            }
        }
        .padding(14)
        .frame(width: 288)
        .fixedSize()
        .environment(\.insideGlassPanel, true)
        .studioAppearance()
    }

    @ViewBuilder
    private func swatchCircle<Content: View>(selected: Bool, @ViewBuilder fill: () -> Content) -> some View {
        fill()
            .frame(width: 23, height: 23)
            .clipShape(Circle())
            .overlay(
                Circle()
                    .strokeBorder(selected ? Color.primary : Color.primary.opacity(0.22), lineWidth: selected ? 2.0 : 0.8)
            )
            .overlay(
                Circle()
                    .inset(by: 1.8)
                    .strokeBorder(selected ? Color.white.opacity(0.92) : Color.clear, lineWidth: 1.0)
            )
            .shadow(color: .black.opacity(selected ? 0.25 : 0.10), radius: 2.5, y: 1)
    }

    @ViewBuilder
    private func presetSwatch(for preset: BackdropPreset) -> some View {
        if preset == .alpine, let sample = ImageFile.cachedSampleImage(maxSize: 96) {
            Image(decorative: sample, scale: 1)
                .resizable()
                .scaledToFill()
        } else {
            LinearGradient(
                colors: preset.colors.map { Color(cgColor: $0) },
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var customColorValue: Color {
        Color(nsColor: customColorNSColor)
    }

    private var customColorNSColor: NSColor {
        if let rgb = backdrop.customRGB, rgb.count >= 3 {
            return NSColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: rgb.count > 3 ? rgb[3] : 1)
        }
        return NSColor(srgbRed: 0.24, green: 0.42, blue: 0.94, alpha: 1)
    }

    private func sliderRow(_ title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>, suffix: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 54, alignment: .leading)
            Slider(value: Binding(
                get: { Double(value.wrappedValue) },
                set: {
                    value.wrappedValue = CGFloat($0.rounded())
                    if !backdrop.enabled { backdrop.enabled = true }
                    onChange(backdrop)
                }
            ), in: Double(range.lowerBound)...Double(range.upperBound))
            .controlSize(.small)
            Text("\(Int(value.wrappedValue.rounded()))\(suffix)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
    }
}

private struct ColorWellHitArea: NSViewRepresentable {
    let color: NSColor
    let onPick: (NSColor) -> Void

    @MainActor final class Coordinator: NSObject {
        var onPick: (NSColor) -> Void
        init(onPick: @escaping (NSColor) -> Void) { self.onPick = onPick }
        @objc func colorChanged(_ sender: NSColorWell) {
            onPick(sender.color)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell(style: .minimal)
        well.supportsAlpha = false
        well.color = color
        well.alphaValue = 0.015
        well.target = context.coordinator
        well.action = #selector(Coordinator.colorChanged(_:))
        well.setAccessibilityLabel("Custom solid color")
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        context.coordinator.onPick = onPick
        if well.color != color {
            well.color = color
        }
    }
}
