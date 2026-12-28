import AppKit
import SwiftUI

struct ScreenshotPage: View {
    @ObservedObject var state: StudioState
    let app: AppController
    @State private var tool: MenuBarCaptureItem
    @State private var openTick = 0
    @State private var captureTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: StudioState, app: AppController) {
        self.state = state
        self.app = app
        _tool = State(initialValue: .capture)
    }

    var body: some View {
        VStack(spacing: Space.l) {
            CaptureStage(tool: tool) {
                ForEach(MenuBarCaptureItem.visibleCases) { item in
                    SourceButton(title: item == .previous ? "Previous" : item.title, symbol: item.symbol,
                                 selected: tool == item) { tool = item }
                        .disabled(item == .previous && state.lastCaptureArea == nil)
                        .help(item == .previous && state.lastCaptureArea == nil ? "Capture an area first" : item.fullTitle)
                }
            }
            HStack(spacing: Space.s) {
                Button {
                    if !reduceMotion { openTick += 1 }
                    app.openImage()
                } label: {
                    HoverLabel(
                        title: "Open Image",
                        systemImage: "folder",
                        size: 13,
                        weight: .medium,
                        trigger: openTick
                    )
                }
                .buttonStyle(.glassCapsule)
                Spacer()
                if tool != .previous {
                    StudioOption(symbol: "timer", title: state.functions.captureDelay == .off ? "Timer" : state.functions.captureDelay.title) {
                        Picker("Timer", selection: $state.functions.captureDelay) {
                            ForEach(CaptureDelay.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.inline)
                    }
                }
                if tool != .ocr {
                    StudioOption(symbol: "photo", title: state.format.rawValue) {
                        Picker("Image format", selection: $state.format) {
                            ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.inline)
                    }
                }
                Button {
                    if !reduceMotion { captureTick += 1 }
                    capture()
                } label: {
                    HoverLabel(
                        title: tool == .ocr ? "Read Text" : "Capture",
                        systemImage: tool == .ocr ? "text.viewfinder" : "camera.fill",
                        size: 13,
                        weight: .medium,
                        trigger: captureTick
                    )
                    .frame(minWidth: 96, minHeight: 34)
                }
                .buttonStyle(.glassCapsule(.prominent))
                .keyboardShortcut(.defaultAction)
                .disabled(state.working || (tool == .previous && state.lastCaptureArea == nil))
            }.font(.studioBody.weight(.medium))
        }
        .padding(.horizontal, Space.edge)
        .padding(.top, Space.xs)
        .padding(.bottom, Space.l)
    }

    private func capture() {
        switch tool {
        case .capture, .area: app.capture.start(.area)
        case .window: app.capture.start(.window)
        case .display: app.capture.start(.display)
        case .scroll: app.capture.startScrollCapture()
        case .ocr: app.capture.startOCRCapture()
        case .previous: app.capture.capturePreviousArea()
        }
    }
}

struct StudioOption<Items: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder var items: Items
    @State private var hovered = false
    @Environment(\.insideGlassPanel) private var insidePanel

    var body: some View {
        Menu { items } label: {
            HStack(spacing: 6) {
                HoverSymbol(
                    systemName: symbol,
                    size: 13,
                    weight: .medium,
                    hoverTick: 0
                )
                .foregroundStyle(hovered ? Color.primary : GlassInk.secondary)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(GlassInk.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: Hit.regular)
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .background {
            if insidePanel {
                Color.clear.nestedSurface(Capsule(), role: .control, hovering: hovered)
                    .allowsHitTesting(false)
            } else {
                Color.clear.glassSurface(Capsule(), interactive: true, elevation: .low)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovered = $0 }
        .fixedSize()
    }
}

struct SourceButton: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    @State private var clickTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if !reduceMotion { clickTick += 1 }
            action()
        } label: {
            VStack(spacing: 4) {
                HoverSymbol(
                    systemName: symbol,
                    size: 17,
                    weight: .medium,
                    active: selected,
                    hoverTick: clickTick
                )
                .frame(height: 21)
                Text(title).font(.studioMeta.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(selected || hovered ? Color.primary : GlassInk.secondary)
            .frame(width: 76, height: 54)
            .background {
                if selected { GlassSelectionIndicator(shape: RoundedRectangle(cornerRadius: Corner.control, style: .continuous)) }
                else if hovered { GlassHoverIndicator(shape: RoundedRectangle(cornerRadius: Corner.control, style: .continuous)) }
            }
            .contentShape(RoundedRectangle(cornerRadius: Corner.control, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The illustration uses bundled artwork only. No screen pixels are sampled before capture.
struct CaptureStage<Choices: View>: View {
    let tool: MenuBarCaptureItem
    var recording = false
    @ViewBuilder var choices: Choices
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image = StudioWallpaper.image(dark: scheme == .dark) {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                } else {
                    LinearGradient(colors: [.teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                StageIllustration(tool: tool, recording: recording)
                    .padding(.bottom, 76)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                VStack {
                    Spacer()
                    HStack(spacing: 2) { choices }
                        .padding(6)
                        .glassPanel(cornerRadius: Corner.panel, elevation: .medium)
                        .environment(\.insideGlassPanel, false)
                        .padding(.bottom, Space.l)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Corner.panel, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Corner.panel, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1).allowsHitTesting(false)
        }
    }
}

private enum StudioWallpaper {
    static let light = load("PreviewWallpaperLight")
    static let darkImage = load("PreviewWallpaperDark")
    static func image(dark: Bool) -> NSImage? { dark ? darkImage : light }
    private static func load(_ name: String) -> NSImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "jpg") ?? Bundle.module.url(forResource: name, withExtension: "jpg")
        return url.flatMap { NSImage(contentsOf: $0) }
    }
}

private struct StageIllustration: View {
    let tool: MenuBarCaptureItem
    let recording: Bool

    var body: some View {
        GeometryReader { geo in
            let height = min(geo.size.height * 0.68, geo.size.width * 0.32)
            let width = height * (tool == .scroll ? 0.83 : tool == .display ? 1.72 : 1.53)
            let frame = CGRect(x: (geo.size.width - width) / 2, y: (geo.size.height - height) / 2, width: width, height: height)
            let area = tool == .capture || tool == .area || tool == .previous || tool == .ocr
            let radius: CGFloat = area ? 3 : 12
            ZStack {
                Path { path in
                    path.addRect(CGRect(x: 0, y: 0, width: geo.size.width, height: geo.size.height + 76))
                    path.addRoundedRect(in: frame, cornerSize: CGSize(width: radius, height: radius))
                }
                .fill(.black.opacity(0.25), style: FillStyle(eoFill: true))
                RoundedRectangle(cornerRadius: radius)
                    .stroke(.white, style: StrokeStyle(lineWidth: area ? 1.4 : 2, dash: area ? [6, 4] : []))
                    .frame(width: width, height: height)
                    .shadow(color: .black.opacity(0.28), radius: 3)
                if area {
                    ForEach(0..<4, id: \.self) { i in
                        Circle().fill(.white).frame(width: 9, height: 9)
                            .shadow(color: .black.opacity(0.35), radius: 2)
                            .position(x: i % 2 == 0 ? frame.minX : frame.maxX, y: i < 2 ? frame.minY : frame.maxY)
                    }
                }
                if tool == .window || tool == .scroll {
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { _ in Circle().fill(.white).frame(width: 6, height: 6) }
                        Spacer()
                    }
                    .padding(.horizontal, 10).frame(width: width, height: 24)
                    .background(.white.opacity(0.25))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
                    .offset(y: -height / 2 + 12)
                }
                if tool == .display {
                    Capsule().fill(.white).frame(width: width * 0.3, height: 4).offset(y: height / 2 + 10)
                }
                if recording {
                    let topInset: CGFloat = tool == .window ? 24 : 0
                    ViewfinderFrame(
                        size: CGSize(width: max(48, width - 38), height: max(34, height - topInset - 32)),
                        cornerLength: 16,
                        lineWidth: 1.8
                    )
                    .offset(y: topInset / 2)
                    .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
                } else if tool == .scroll || tool == .ocr || tool == .previous {
                    Image(systemName: tool.symbol).font(.system(size: 32, weight: .medium)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 5)
                } else {
                    Image(systemName: "cursorarrow").font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 3, y: 2)
                        .position(x: frame.maxX + 9, y: frame.maxY + 13)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

private struct ViewfinderFrame: View {
    let size: CGSize
    let cornerLength: CGFloat
    let lineWidth: CGFloat

    var body: some View {
        Path { path in
            let w = size.width
            let h = size.height
            let c = min(cornerLength, min(w, h) * 0.3)

            // Top-left
            path.move(to: CGPoint(x: 0, y: c))
            path.addLine(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: c, y: 0))
            // Top-right
            path.move(to: CGPoint(x: w - c, y: 0))
            path.addLine(to: CGPoint(x: w, y: 0))
            path.addLine(to: CGPoint(x: w, y: c))
            // Bottom-right
            path.move(to: CGPoint(x: w, y: h - c))
            path.addLine(to: CGPoint(x: w, y: h))
            path.addLine(to: CGPoint(x: w - c, y: h))
            // Bottom-left
            path.move(to: CGPoint(x: c, y: h))
            path.addLine(to: CGPoint(x: 0, y: h))
            path.addLine(to: CGPoint(x: 0, y: h - c))
        }
        .stroke(.white.opacity(0.82), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        .frame(width: size.width, height: size.height)
    }
}
