import AppKit
import AVFoundation
import SwiftUI

struct LibraryPage: View {
    @ObservedObject var state: StudioState
    let app: AppController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selecting = false
    @State private var selectedIDs: [URL] = []
    @State private var backTick = 0

    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 12)]

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        if !reduceMotion { backTick += 1 }
                        state.showingHistory = false
                    } label: {
                        HoverLabel(
                            title: "History",
                            systemImage: "chevron.left",
                            size: 13,
                            weight: .semibold,
                            trigger: backTick
                        )
                    }
                    .buttonStyle(.glassCapsule(size: .small))
                    .help("Back to " + state.page.title)

                    if !state.saved.isEmpty || !state.savedRecordings.isEmpty {
                        Text("\(state.saved.count + state.savedRecordings.count)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }

                    Spacer()

                    if state.saved.count >= 2 {
                        GlassCapsuleButton(
                            title: selecting ? "Done" : "Select",
                            symbol: selecting ? "checkmark" : "checkmark.circle",
                            tint: selecting ? .accentColor : nil,
                            horizontalPadding: 11,
                            verticalPadding: 5.5
                        ) {
                            selecting.toggle()
                            if !selecting { selectedIDs.removeAll() }
                        }
                    }

                    if !state.saved.isEmpty && !selecting {
                        GlassCapsuleButton(title: "Clear Images", symbol: "trash", horizontalPadding: 11, verticalPadding: 5.5) {
                            if reduceMotion {
                                state.clearHistory()
                            } else {
                                withAnimation(.snappy(duration: 0.24)) {
                                    state.clearHistory()
                                }
                            }
                        }
                    }

                    GlassCapsuleButton(title: "Open", symbol: "plus", horizontalPadding: 11, verticalPadding: 5.5) {
                        if state.page == .record { app.openVideo() } else { app.openImage() }
                    }
                }
                .padding(.horizontal, Space.edge)
                .padding(.top, Space.s)
                .padding(.bottom, 12)

                if state.saved.isEmpty && state.savedRecordings.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 28, weight: .regular))
                            .imageScale(.large)
                            .foregroundStyle(.tertiary)
                        Text("No captures yet")
                            .font(.studioHeading)
                            .foregroundStyle(GlassInk.secondary)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.l) {
                            if !state.savedRecordings.isEmpty {
                                VStack(alignment: .leading, spacing: Space.s) {
                                    Text("Recordings")
                                        .font(.studioHeading)
                                    LazyVGrid(columns: columns, spacing: 12) {
                                        ForEach(state.savedRecordings) { rec in
                                            RecordingCard(rec: rec, state: state, app: app)
                                        }
                                    }
                                }
                            }
                            if !state.saved.isEmpty {
                                VStack(alignment: .leading, spacing: Space.s) {
                                    if !state.savedRecordings.isEmpty {
                                        Text("Screenshots")
                                            .font(.studioHeading)
                                    }
                                    LazyVGrid(columns: columns, spacing: 12) {
                                        ForEach(state.saved) { item in
                                            let order = selectedIDs.firstIndex(of: item.id).map { $0 + 1 }
                                            LibraryCard(
                                                item: item,
                                                state: state,
                                                app: app,
                                                selecting: selecting,
                                                selectionOrder: order,
                                                onToggleSelect: { toggleSelection(for: item) }
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, Space.edge)
                        .padding(.bottom, selecting ? 68 : 20)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .overlayScrollThumb(top: 4, bottom: 16, trailing: 4)
                }
            }

            let chosen = selectedIDs.compactMap { id in state.saved.first { $0.id == id } }
            if selecting && chosen.count >= 2 {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Text("\(chosen.count) Selected")
                            .font(.studioMeta.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                        GlassCapsuleButton(title: "Combine Vertical", symbol: "rectangle.split.1x2", tint: .accentColor) {
                            app.combineCaptures(chosen, direction: .vertical)
                            selecting = false
                            selectedIDs.removeAll()
                        }
                        GlassCapsuleButton(title: "Horizontal", symbol: "rectangle.split.2x1") {
                            app.combineCaptures(chosen, direction: .horizontal)
                            selecting = false
                            selectedIDs.removeAll()
                        }
                    }
                    .environment(\.insideGlassPanel, true)
                    .padding(6)
                    .glassSurface(elevation: .medium)
                }
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear { state.pruneMissingFiles() }
        .onChange(of: state.saved) { _, saved in
            let valid = Set(saved.map(\.id))
            selectedIDs.removeAll { !valid.contains($0) }
            if saved.count < 2 {
                selecting = false
                selectedIDs.removeAll()
            }
        }
    }

    private func toggleSelection(for item: SavedCapture) {
        if let idx = selectedIDs.firstIndex(of: item.id) {
            selectedIDs.remove(at: idx)
        } else {
            selectedIDs.append(item.id)
        }
    }
}

private struct LibraryCard: View {
    let item: SavedCapture
    @ObservedObject var state: StudioState
    let app: AppController
    let selecting: Bool
    let selectionOrder: Int?
    let onToggleSelect: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var thumb: CGImage?
    @State private var hovering = false

    init(
        item: SavedCapture,
        state: StudioState,
        app: AppController,
        selecting: Bool,
        selectionOrder: Int?,
        onToggleSelect: @escaping () -> Void
    ) {
        self.item = item
        self.state = state
        self.app = app
        self.selecting = selecting
        self.selectionOrder = selectionOrder
        self.onToggleSelect = onToggleSelect
        _thumb = State(initialValue: ThumbnailCache.shared.cachedThumbnail(for: item, maxSize: 320))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
                    .fill(Color.primary.opacity(0.05))

                if let thumb {
                    Color.clear
                        .overlay {
                            Image(decorative: thumb, scale: 1)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        }
                        .clipped()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 18))
                        .foregroundStyle(.tertiary)
                }

                if selecting {
                    ZStack {
                        Circle()
                            .fill(selectionOrder != nil ? Color.accentColor : Color.black.opacity(0.45))
                            .frame(width: 22, height: 22)
                        if let selectionOrder {
                            Text("\(selectionOrder)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                        } else {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.8), lineWidth: 1.5)
                                .frame(width: 22, height: 22)
                        }
                    }
                    .padding(7)
                } else if hovering {
                    GlassEffectContainer(spacing: 4) {
                        HStack(spacing: 4) {
                            GlassCircleButton(symbol: "doc.on.doc") { app.copyFile(item.url) }
                                .help("Copy image").accessibilityLabel("Copy image")
                            GlassCircleButton(symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                                .help("Reveal in Finder").accessibilityLabel("Reveal in Finder")
                            GlassCircleButton(symbol: "xmark") {
                                if reduceMotion {
                                    state.forget(item)
                                } else {
                                    withAnimation(.snappy(duration: 0.22)) {
                                        state.forget(item)
                                    }
                                }
                            }
                            .help("Remove from library").accessibilityLabel("Remove from library")
                        }
                    }
                    .environment(\.insideGlassPanel, false)
                    .padding(6)
                    .transition(.opacity.combined(with: .scale(scale: 0.88)).combined(with: .move(edge: .top)))
                }
            }
            .frame(height: 108)
            .clipShape(RoundedRectangle(cornerRadius: Corner.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
                    .strokeBorder(selectionOrder != nil ? Color.accentColor : Color.primary.opacity(hovering ? 0.24 : 0.08),
                                  lineWidth: selectionOrder != nil ? 2 : 0.75)
            )

            HStack {
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                Text("\(item.width)×\(item.height)")
                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .scaleEffect(hovering && !reduceMotion ? 1.015 : 1.0)
        .animation(reduceMotion ? nil : .snappy(duration: 0.20, extraBounce: 0.06), value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture {
            if selecting { onToggleSelect() } else { app.editFile(item.url) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(item.title), \(item.width) by \(item.height)")
        .accessibilityValue(selectionOrder.map { "Selected, item \($0)" } ?? "")
        .captureContextMenu(for: item, state: state, app: app, reduceMotion: reduceMotion)
        .task(id: item) {
            thumb = await ThumbnailCache.shared.thumbnail(for: item, maxSize: 320)
        }
    }
}

private struct RecordingCard: View {
    let rec: SavedRecording
    @ObservedObject var state: StudioState
    let app: AppController
    @State private var thumb: CGImage?
    @State private var hovering = false

    init(rec: SavedRecording, state: StudioState, app: AppController) {
        self.rec = rec
        self.state = state
        self.app = app
        _thumb = State(initialValue: RecordingThumbnailCache.shared.cachedThumbnail(for: rec, maxSize: 320))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.10 : 0.06))
                if let thumb {
                    Color.clear
                        .overlay {
                            Image(decorative: thumb, scale: 1)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        }
                        .clipped()
                } else {
                    Image(systemName: "film")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(GlassInk.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Text(rec.formattedDuration)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .foregroundStyle(.white)
                    .padding(8)
            }
            .frame(height: 108)
            .clipShape(RoundedRectangle(cornerRadius: Corner.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Corner.control, style: .continuous)
                    .strokeBorder(Color.primary.opacity(hovering ? 0.24 : 0.08), lineWidth: 0.75)
            )
            HStack {
                Text(rec.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                Text("\(rec.width)×\(rec.height)")
                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { app.openRecording(rec.url) }
        .contextMenu {
            Button("Edit", systemImage: "slider.horizontal.3") { app.openRecording(rec.url) }
            Button("Reveal in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([rec.url])
            }
            Divider()
            Button("Remove from Library", systemImage: "xmark.circle") { state.forgetRecording(rec) }
        }
        .task(id: rec) {
            thumb = await RecordingThumbnailCache.shared.thumbnail(for: rec, maxSize: 320)
        }
    }
}

/// Async cached first-frame video thumbnail loader for `.sfrec` bundles and standalone videos.
@MainActor final class RecordingThumbnailCache {
    static let shared = RecordingThumbnailCache()
    private let cache = NSCache<NSString, CGImage>()
    private var pending: [String: Task<CGImage?, Never>] = [:]
    private var revision: UInt64 = 0

    init() {
        cache.countLimit = 48
        cache.totalCostLimit = 16 * 1024 * 1024
    }

    private func resolvedVideoURL(for url: URL) -> URL {
        if url.pathExtension.lowercased() == "sfrec" {
            let candidate = url.appendingPathComponent("screen.mov")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return url
    }

    private func cacheKey(for rec: SavedRecording, videoURL: URL, maxSize: Int) -> NSString {
        let mtime = (try? videoURL.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSinceReferenceDate ?? rec.date.timeIntervalSinceReferenceDate
        return "\(maxSize):\(mtime):\(videoURL.standardizedFileURL.absoluteString)" as NSString
    }

    func cachedThumbnail(for rec: SavedRecording, maxSize: Int = 320) -> CGImage? {
        let videoURL = resolvedVideoURL(for: rec.url)
        return cache.object(forKey: cacheKey(for: rec, videoURL: videoURL, maxSize: maxSize))
    }

    func thumbnail(for rec: SavedRecording, maxSize: Int = 320) async -> CGImage? {
        let videoURL = resolvedVideoURL(for: rec.url)
        guard FileManager.default.fileExists(atPath: videoURL.path) else { return nil }
        let key = cacheKey(for: rec, videoURL: videoURL, maxSize: maxSize)
        if let hit = cache.object(forKey: key) { return hit }
        let keyString = key as String
        let startedAt = revision
        if let existing = pending[keyString] {
            let img = await existing.value
            return revision == startedAt ? img : nil
        }

        let job = Task.detached(priority: .utility) { () -> CGImage? in
            let asset = AVURLAsset(url: videoURL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: maxSize, height: maxSize)
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
            if let img = try? await gen.image(at: .zero).image {
                return img
            }
            return try? await gen.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image
        }
        pending[keyString] = job
        let img = await job.value
        guard revision == startedAt else { return nil }
        pending[keyString] = nil
        if let img {
            cache.setObject(img, forKey: key, cost: img.bytesPerRow * img.height)
        }
        return img
    }

    func clear() {
        revision &+= 1
        for task in pending.values { task.cancel() }
        pending.removeAll()
        cache.removeAllObjects()
    }
}
