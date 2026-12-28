import SwiftUI

struct EditorPreferencesView: View {
    @ObservedObject var state: StudioState

    var body: some View {
        switch state.editorGroup {
        case .actionStrip: ActionStripPreferencesView(state: state)
        case .markupTools: MarkupToolsPreferencesView(state: state)
        case .toolEffects: spotlightAndBlurSection
        }
    }

    private var spotlightAndBlurSection: some View {
        VStack(spacing: Space.xl) {
            GroupedSection(title: "Spotlight") {
                GroupedRow(label: "Shape") {
                    SettingsSegment(
                        options: RegionShape.allCases,
                        selection: $state.functions.spotlightShape,
                        title: \.shortTitle, fill: true
                    )
                    .frame(width: 196)
                }
                GroupedRow(label: "Dim") {
                    strengthSliderRow(
                        value: $state.functions.spotlightStrength,
                        label: "\(Annotation.spotlightDimPercent(for: state.functions.spotlightStrength))%",
                        accessibilityTitle: "Spotlight dim strength"
                    )
                }
                SettingSwitchRow(
                    title: "Soft blur",
                    isOn: $state.functions.spotlightSoftBackdrop
                )
                SettingSwitchRow(
                    title: "Tinted border",
                    isOn: $state.functions.spotlightTintedBorder
                )
            }

            GroupedSection(title: "Blur") {
                GroupedRow(label: "Shape") {
                    SettingsSegment(
                        options: RegionShape.allCases,
                        selection: $state.functions.blurShape,
                        title: \.shortTitle, fill: true
                    )
                    .frame(width: 196)
                }
                GroupedRow(label: "Intensity") {
                    strengthSliderRow(
                        value: $state.functions.blurStrength,
                        label: "\(Annotation.blurPercent(for: state.functions.blurStrength))%",
                        accessibilityTitle: "Blur intensity"
                    )
                }
                SettingSwitchRow(
                    title: "Frosted",
                    isOn: $state.functions.blurFrosted
                )
            }
        }
    }

    private func strengthSliderRow(value: Binding<CGFloat>, label: String, accessibilityTitle: String) -> some View {
        HStack(spacing: 8) {
            GlassSlider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = CGFloat($0.rounded()) }
                ),
                range: Double(EditorCanvas.strokeWidthRange.lowerBound)...Double(EditorCanvas.strokeWidthRange.upperBound),
                label: accessibilityTitle
            )
            .frame(width: 148)
            Text(label)
                .font(.studioMeta.monospacedDigit())
                .foregroundStyle(GlassInk.secondary)
                .frame(width: 40, alignment: .trailing)
        }
    }
}
