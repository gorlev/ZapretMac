import SwiftUI
import ZapretMacKit

/// Why Transparent mode went off by itself, and the way back, as a card on Overview.
struct TransparentBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let notice = model.transparentNotice {
            TransparentNotice(message: notice, iconWidth: Space.xxl, spacing: Space.md)
                .padding(Space.lg)
                .card()
                .gridProbe("transparent", area: "overview")
        }
    }
}

/// The same in the menu bar panel: the app can start without a window.
struct TransparentPanelRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let notice = model.transparentNotice {
            // The panel has no other place that says that no app uses the bypass.
            TransparentNotice(message: model.needsProxy ? "\(notice) \(model.needsProxyText)" : notice,
                              iconWidth: Space.xl, spacing: Space.sm)
                .controlSize(.small)
                .padding(Space.md)
                .background(.quinary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.bottom, Space.md)
        }
    }
}

private struct TransparentNotice: View {
    let message: String
    /// Lines the text up with the rows below it.
    let iconWidth: CGFloat
    let spacing: CGFloat
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: spacing) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Transparent mode is off").font(.body.weight(.medium))
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                // One above the other where long names do not fit side by side.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.sm) { buttons }
                    VStack(alignment: .leading, spacing: Space.sm) { buttons }
                }
                .disabled(model.helper.isWorking)
                // An update that was cancelled or failed.
                if let error = model.helper.message {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var buttons: some View {
        switch model.helper.state {
        case .outdated:
            Button("Update Helper…") { Task { await model.updateHelper() } }
                .buttonStyle(.borderedProminent)
                .help("macOS asks for an administrator password")
        case .needsApproval:
            Button("Open Login Items…") { model.helper.openSystemSettingsLoginItems() }
                .buttonStyle(.borderedProminent)
        default:
            Button("Settings…") {
                model.settingsTab = .advanced
                openSettings()
                MenuBarMode.windowOpened()
            }
            .buttonStyle(.borderedProminent)
            .help("Open Settings > Advanced")
        }
        Button("Leave It Off") { model.setTransparentMode(false) }
            .tint(Palette.accentText)
            .help("Keep using ZapretMac without Transparent mode")
    }
}
