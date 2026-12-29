#if os(macOS)
import SwiftUI

/// The Dark Side page of Settings: what the section is, then a row per tool. What is on and
/// the switch are passed in, so a picture can show any state without touching stored settings.
struct DarkSideSettingsPage: View {
    let isOn: (TellurionFeature) -> Bool
    let set: (TellurionFeature, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text(FeatureGroup.darkSide.title).font(Tellurion.mono(.large)).foregroundColor(Tellurion.text)
                    .accessibilityAddTraits(.isHeader)
                Text(FeatureGroup.darkSide.detail).font(Tellurion.font(.label)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(DarkSide.epigraph).font(Tellurion.mono(.label)).foregroundColor(Tellurion.dim)
            VStack(alignment: .leading, spacing: 8) {
                TellurionSectionLabel("Tools")
                DarkSideToolList(tools: DarkSide.tools, isOn: isOn, set: set)
                Text(DarkSide.caption).font(Tellurion.font(.caption)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A row per tool: what it does, that it is for authorized testing, what turning it off does,
/// and its one switch. No animation, and no control that reaches more than one tool.
struct DarkSideToolList: View {
    let tools: [DarkSideTool]
    let isOn: (TellurionFeature) -> Bool
    let set: (TellurionFeature, Bool) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tellurion.Radius.card, style: .continuous)
        VStack(spacing: 0) {
            ForEach(Array(tools.enumerated()), id: \.element.id) { index, tool in
                if index > 0 { Rectangle().fill(Tellurion.line.opacity(0.6)).frame(height: 1) }
                row(tool)
            }
        }
        .tellurionPanel()
        .overlay(HStack(spacing: 0) {
            Rectangle().fill(Tellurion.danger).frame(width: 2)
            Spacer(minLength: 0)
        }.clipShape(shape).allowsHitTesting(false))
    }

    private func row(_ tool: DarkSideTool) -> some View {
        let feature = tool.feature
        let on = isOn(feature)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: tool.symbol).font(.system(size: 12, weight: .medium))
                        .foregroundColor(Tellurion.muted).frame(width: 16).accessibilityHidden(true)
                    Text(feature.title).font(Tellurion.font(.body, weight: .semibold)).foregroundColor(Tellurion.text)
                    Text(DarkSide.tag).font(Tellurion.mono(.micro)).foregroundColor(Tellurion.danger)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Tellurion.danger.opacity(0.5), lineWidth: 1))
                }
                Text(feature.detail).font(Tellurion.font(.caption, weight: .regular)).foregroundColor(Tellurion.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let warning = tool.warning {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                        Text(warning).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(Tellurion.font(.caption)).foregroundColor(Tellurion.warn)
                }
            }
            Spacer(minLength: 12)
            if on {
                Button("Open…", action: tool.open).accessibilityLabel("Open \(feature.title)")
            }
            Toggle("", isOn: Binding(get: { isOn(feature) }, set: { set(feature, $0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityLabel(feature.title)
        }
        .padding(.leading, 12).padding(.trailing, 10)
        .padding(.vertical, 10)
    }
}
#endif
