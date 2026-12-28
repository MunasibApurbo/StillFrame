import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct StudioView: View {
    @ObservedObject var state: StudioState
    let app: AppController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(GlassKeys.style) private var glassStyle: GlassPreference = .glass
    @State private var isDropTargeted = false

    var body: some View {
        ZStack(alignment: .bottom) {
            StudioWindowBackdrop()

            VStack(spacing: 0) {
                if !state.hasAccess && !state.showingHistory {
                    permissionStrip
                        .padding(.horizontal, Space.edge)
                        .padding(.bottom, Space.xs)
                }

                Group {
                    if state.showingHistory {
                        LibraryPage(state: state, app: app)
                    } else {
                        switch state.page {
                        case .screenshot: ScreenshotPage(state: state, app: app)
                        case .record: RecordPage(state: state, recorder: app.recorder, app: app)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // The window already supplies the native glass. Controls inside it
            // use Desktudio's inset treatment, except over an opaque image.
            .environment(\.insideGlassPanel, true)
            .foregroundStyle(glassStyle == .solid || reduceTransparency ? BrandSolid.ink(isDark: colorScheme == .dark) : .primary)

            if isDropTargeted {
                RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(10)
                    .overlay {
                        Label("Drop to Edit", systemImage: "photo.badge.plus")
                            .font(.studioDetail.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .glassSurface(elevation: .medium)
                    }
                    .allowsHitTesting(false)
            }

            if let message = state.message {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .symbolEffect(.bounce.up.byLayer, options: .nonRepeating, value: reduceMotion ? "" : message)
                    Text(message)
                        .font(.studioDetail.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassSurface(elevation: .medium)
                .padding(.bottom, 16)
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(minWidth: 680, minHeight: 480)
        .studioAppearance()
        .animation(reduceMotion ? nil : Motion.swap, value: state.message != nil)
        .onAppear { app.refreshAccess() }
        .onChange(of: state.page) { _, _ in
            app.refreshAccess()
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedFiles(providers)
        }
    }

    private var permissionStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "record.circle")
                .font(.system(size: 13.5, weight: .medium))
                .imageScale(.medium)
                .foregroundStyle(Color.accentColor)
            Text("Allow screen recording to take screenshots and record video.")
                .font(.studioDetail.weight(.medium))
                .foregroundStyle(GlassInk.secondary)
            Spacer()
            GlassCapsuleButton(
                title: "Allow",
                tint: .accentColor,
                fontSize: 11.5,
                horizontalPadding: 11,
                verticalPadding: 4.5
            ) {
                app.openScreenRecordingSettings()
            }
        }
        .frame(minHeight: Hit.row)
    }

    private func handleDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        for provider in matching {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                guard let data,
                      let url = URL(dataRepresentation: data, relativeTo: nil),
                      let type = UTType(filenameExtension: url.pathExtension),
                      type.conforms(to: .image) else { return }
                Task { @MainActor in
                    app.editFile(url)
                }
            }
        }
        return true
    }

    static let barHeight = Hit.bar + 2 * Space.toolbarTop
}

extension View {
    func captureContextMenu(
        for item: SavedCapture,
        state: StudioState,
        app: AppController,
        reduceMotion: Bool
    ) -> some View {
        contextMenu {
            Button("Edit", systemImage: "square.and.pencil") {
                app.editFile(item.url)
            }
            Button("Copy", systemImage: "doc.on.doc") {
                app.copyFile(item.url)
            }
            Button("Pin", systemImage: "pin") {
                app.pinFile(item.url)
            }
            Button("Reveal in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
            Divider()
            Button("Remove from Library", systemImage: "xmark.circle") {
                if reduceMotion {
                    state.forget(item)
                } else {
                    withAnimation(.snappy(duration: 0.22)) {
                        state.forget(item)
                    }
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                if reduceMotion {
                    app.deleteFile(item)
                } else {
                    withAnimation(.snappy(duration: 0.22)) {
                        app.deleteFile(item)
                    }
                }
            }
        }
    }
}
