import SwiftUI

public extension View {
    func overlayScrollThumb(top: CGFloat = 8, bottom: CGFloat = 8, trailing: CGFloat = 4) -> some View {
        scrollIndicators(.never)
            .modifier(OverlayScrollThumbModifier(top: top, bottom: bottom, trailing: trailing))
    }
}

private struct OverlayScrollThumbModifier: ViewModifier {
    let top: CGFloat
    let bottom: CGFloat
    let trailing: CGFloat

    @State private var offsetY: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var visibleHeight: CGFloat = 0
    @State private var visible = false
    @State private var hideTask: Task<Void, Never>?
    @Environment(\.colorScheme) private var scheme

    private var scrollable: Bool { contentHeight > visibleHeight + 2 }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: ScrollMetrics.self) { geo in
                ScrollMetrics(
                    offsetY: geo.contentOffset.y + geo.contentInsets.top,
                    contentHeight: geo.contentSize.height,
                    visibleHeight: geo.containerSize.height
                )
            } action: { old, next in
                offsetY = next.offsetY
                contentHeight = next.contentHeight
                visibleHeight = next.visibleHeight
                if abs(next.offsetY - old.offsetY) > 0.5 && next.contentHeight > next.visibleHeight + 2 {
                    reveal()
                }
            }
            .overlay(alignment: .topTrailing) {
                if scrollable {
                    let trackHeight = max(1, visibleHeight - top - bottom)
                    let thumbHeight = min(trackHeight, max(28, trackHeight * (visibleHeight / max(contentHeight, 1))))
                    let maxOffset = max(1, contentHeight - visibleHeight)
                    let fraction = min(max(offsetY / maxOffset, 0), 1)
                    let thumbY = top + fraction * max(0, trackHeight - thumbHeight)
                    Capsule()
                        .fill(Color.primary.opacity(scheme == .dark ? 0.36 : 0.28))
                        .frame(width: 4, height: thumbHeight)
                        .padding(.trailing, trailing)
                        .offset(y: thumbY)
                        .opacity(visible ? 1 : 0)
                        .animation(.easeOut(duration: visible ? 0.12 : 0.32), value: visible)
                        .allowsHitTesting(false)
                }
            }
            .onDisappear { hideTask?.cancel() }
    }

    private func reveal() {
        visible = true
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(750))
            if !Task.isCancelled { visible = false }
        }
    }

    private struct ScrollMetrics: Equatable {
        let offsetY: CGFloat
        let contentHeight: CGFloat
        let visibleHeight: CGFloat
    }
}
