import SwiftUI
import UniformTypeIdentifiers

struct MarkupToolsPreferencesView: View {
    @ObservedObject var state: StudioState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draggedTool: MarkTool?

    var body: some View {
        let editableTools = MarkTool.editableCases
        let enabledTools = state.functions.enabledTools.filter { $0 != .select }

        GroupedSection(title: "Tools") {
            GroupedRow(label: MarkTool.select.title, symbol: MarkTool.select.symbol) {
                LockBadge()
            }
            ForEach(orderedItems(editableTools, enabled: enabledTools), id: \.id) { tool in
                let enabled = state.functions.enabledTools.contains(tool)
                let row = GroupedRow(label: tool.title, symbol: tool.symbol) {
                    HStack(spacing: 8) {
                        if enabled {
                            DragHandle()
                        }
                        Toggle(tool.title, isOn: Binding(
                            get: { enabled },
                            set: { _ in reorder(reduceMotion: reduceMotion) { state.functions.toggleTool(tool) } }
                        ))
                        .labelsHidden()
                        .toggleStyle(AccentSwitchStyle())
                    }
                }
                .opacity(draggedTool == tool ? 0.5 : 1.0)
                .contentShape(Rectangle())

                if enabled {
                    row
                        .onDrag {
                            draggedTool = tool
                            return NSItemProvider(object: tool.rawValue as NSString)
                        }
                        .onDrop(of: [.text], delegate: ReorderDropDelegate(
                            item: tool,
                            dragging: $draggedTool,
                            reduceMotion: reduceMotion,
                            onMove: { from, to in state.functions.moveTool(from, to: to) }
                        ))
                } else {
                    row
                }
            }
        }
    }
}

struct ActionStripPreferencesView: View {
    @ObservedObject var state: StudioState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draggedAction: ToolbarActionItem?

    var body: some View {
        let primaryItem = state.functions.primaryAction.toolbarItem
        let baseActions = ToolbarActionItem.editableCases
            + (ToolbarActionItem.editableCases.contains(primaryItem) ? [] : [primaryItem])
        let allowedActions = Set(baseActions)
        let enabledActions = state.functions.enabledActions.filter { allowedActions.contains($0) }

        VStack(spacing: Space.xl) {
            GroupedSection(title: "Behavior") {
                GroupedRow(label: "Primary action") {
                    PillMenuButton(
                        options: PrimaryEditorAction.allCases,
                        selection: Binding(
                            get: { state.functions.primaryAction },
                            set: { next in reorder(reduceMotion: reduceMotion) { state.functions.setPrimaryAction(next) } }
                        ),
                        label: \.title
                    )
                }
                .help("Highlighted button in the editor strip")
            }

            GroupedSection(title: "Items") {
                ForEach(orderedItems(baseActions, enabled: enabledActions), id: \.id) { item in
                    let enabled = enabledActions.contains(item)
                    let isPrimary = item == primaryItem
                    let row = GroupedRow(label: item.title, symbol: item.symbol) {
                        HStack(spacing: 8) {
                            if isPrimary {
                                LockBadge()
                            }
                            if enabled {
                                DragHandle()
                            }
                            Toggle(item.title, isOn: Binding(
                                get: { enabled },
                                set: { _ in
                                    guard !isPrimary else { return }
                                    reorder(reduceMotion: reduceMotion) { state.functions.toggleAction(item) }
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(AccentSwitchStyle())
                            .disabled(isPrimary)
                        }
                    }
                    .opacity(draggedAction == item ? 0.5 : 1.0)
                    .contentShape(Rectangle())

                    if enabled {
                        row
                            .onDrag {
                                draggedAction = item
                                return NSItemProvider(object: item.rawValue as NSString)
                            }
                            .onDrop(of: [.text], delegate: ReorderDropDelegate(
                                item: item,
                                dragging: $draggedAction,
                                reduceMotion: reduceMotion,
                                onMove: { from, to in state.functions.moveAction(from, to: to) }
                            ))
                    } else {
                        row
                    }
                }
            }
        }
    }
}

private func reorder(reduceMotion: Bool, _ update: @escaping () -> Void) {
    if reduceMotion { update() } else { withAnimation(.snappy(duration: 0.22), update) }
}

private func orderedItems<Item: Equatable>(_ all: [Item], enabled: [Item]) -> [Item] {
    enabled + all.filter { !enabled.contains($0) }
}

private struct LockBadge: View {
    var body: some View {
        Image(systemName: "lock")
            .font(.system(size: 11, weight: .medium))
            .imageScale(.medium)
            .foregroundStyle(GlassInk.secondary.opacity(0.6))
            .accessibilityLabel("Locked")
    }
}

private struct DragHandle: View {
    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11.5, weight: .medium))
            .imageScale(.medium)
            .foregroundStyle(GlassInk.secondary.opacity(0.65))
            .frame(width: 20, height: 24)
            .accessibilityHidden(true)
    }
}

private struct ReorderDropDelegate<Item: Equatable>: DropDelegate {
    let item: Item
    @Binding var dragging: Item?
    let reduceMotion: Bool
    let onMove: (Item, Item) -> Void

    func dropEntered(info: DropInfo) {
        guard let source = dragging, source != item else { return }
        reorder(reduceMotion: reduceMotion) { onMove(source, item) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}
