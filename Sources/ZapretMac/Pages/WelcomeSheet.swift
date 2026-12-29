import SwiftUI
import ZapretMacKit

/// Shown once, on the first launch: route the apps, turn the bypass on, and
/// try a blocked site. Help > Welcome to ZapretMac opens it again.
struct WelcomeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.vertical, Space.xxl)
            VStack(spacing: 0) {
                routeStep
                Divider()
                turnOnStep
                Divider()
                tryStep
            }
            .card()
            .gridProbe("steps", area: "welcome")
            .padding(.horizontal, Space.margin)
            if model.prefs.keepInMenuBar {
                Label("ZapretMac stays in the menu bar when you close its window.", systemImage: model.engine.menuBarSymbol)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Space.margin)
            } else {
                Spacer().frame(height: Space.margin)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Space.lg)
        }
        .frame(width: 520)
        .gridArea("welcome")
        .noInitialFocus()
        // Quitting must work from the very first screen.
        .presentationPreventsAppTermination(false)
    }

    private var header: some View {
        VStack(spacing: Space.sm) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Welcome to ZapretMac")
                .font(.title.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Open blocked sites in three steps.")
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, Space.margin)
    }

    // MARK: - Steps

    private var routeStep: some View {
        StepRow(number: 1, title: "Send your apps through ZapretMac",
                caption: model.prefs.transparentMode
                    ? String(localized: "On in Settings > Advanced. Apps need no proxy settings.")
                    : String(localized: "Safari, Chrome, and most other apps follow the system proxy. macOS may ask for your password, and your old setting comes back when ZapretMac stops."),
                problem: model.prefs.useSystemProxy ? model.proxy.lastError : nil) {
            if !model.prefs.transparentMode {
                Toggle("System proxy", isOn: Binding(get: { model.prefs.useSystemProxy },
                                                    set: { model.prefs.useSystemProxy = $0; model.systemProxyChanged() }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(model.proxy.isBusy)
            }
        }
    }

    private var turnOnStep: some View {
        StepRow(number: 2, title: "Turn the bypass on", isDone: isRunning,
                caption: String(localized: "Later, switch it on and off from the menu bar."),
                problem: failure) {
            if isRunning {
                Text("On").foregroundStyle(.secondary)
            } else if model.engine.state == .starting {
                ProgressView().controlSize(.small)
            } else {
                Button("Turn On") { model.turnOn() }
            }
        }
    }

    private var tryStep: some View {
        @Bindable var prefs = model.prefs
        return VStack(alignment: .leading, spacing: 0) {
            StepRow(number: 3, title: "Try a blocked site", isDone: opens,
                    caption: String(localized: "Type the address of a site that does not open for you.")) { EmptyView() }
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.sm) {
                    TextField("Address", text: $prefs.testURL, prompt: Text("discord.com"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(check)
                    Button(action: check) {
                        if model.isChecking {
                            ProgressView().controlSize(.small).frame(minWidth: 48)
                        } else {
                            Text("Check").frame(minWidth: 48)
                        }
                    }
                    .accessibilityLabel(Text("Check"))
                    .disabled(!canCheck)
                }
                if let result = currentCheck {
                    HStack(alignment: .firstTextBaseline) {
                        Text(result.verdict(transparent: model.checkTransparent))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Space.sm)
                        if !opens {
                            Button("Find a Strategy…") {
                                model.findAfterWelcome = true
                                dismiss()
                            }
                        }
                    }
                }
            }
            .padding(.leading, StepRow<EmptyView>.textInset)
            .padding(.trailing, Space.lg)
            .padding(.bottom, Space.lg)
        }
    }

    // MARK: - State

    private var isRunning: Bool { model.engine.state == .running }

    private var failure: String? {
        if case .failed(let message) = model.engine.state { message } else { nil }
    }

    /// The last check, when it went through the bypass and is about the address in the field.
    private var currentCheck: SiteCheck.Result? {
        guard isRunning, let result = model.check, model.checkedURL == SiteCheck.url(from: model.prefs.testURL),
              model.checkTransparent || result.throughZapret != nil else { return nil }
        return result
    }

    /// The checked site opens with the bypass on.
    private var opens: Bool {
        guard let result = currentCheck else { return false }
        return result.throughZapret?.isOK ?? result.direct.isOK
    }

    private var canCheck: Bool {
        isRunning && !model.isChecking && SiteCheck.url(from: model.prefs.testURL) != nil
    }

    private func check() {
        if canCheck { model.runCheck() }
    }
}

/// A numbered step; the number becomes a checkmark when it is done.
private struct StepRow<Control: View>: View {
    /// Where the title starts, for content under a step.
    static var textInset: CGFloat { Space.lg + Space.xxl + Space.md }

    let number: Int
    let title: LocalizedStringKey
    var isDone = false
    let caption: String
    var problem: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2)
                .foregroundStyle(isDone ? AnyShapeStyle(.green) : AnyShapeStyle(Palette.accentText))
                .frame(width: Space.xxl)
                .accessibilityLabel(isDone ? Text("Step \(number), done") : Text("Step \(number)"))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(caption)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Space.lg)
            control
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
    }
}
