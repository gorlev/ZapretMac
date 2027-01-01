import SwiftUI
import ZapretMacKit

/// Shown once, on the first launch: what ZapretMac does, then three steps that
/// set it up (route the apps, turn the bypass on, try a blocked site).
/// Help > Welcome to ZapretMac opens it again.
struct WelcomeSheet: View {
    enum Page { case intro, steps }

    /// What a snapshot shows: a page, and how its picture is drawn.
    struct Sample {
        var page: Page
        var isStill = false
        var isHighContrast = false
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page
    @FocusState private var addressFocused: Bool
    /// The login item's state is not observable: read on appear and after a change.
    @State private var opensAtLogin = false
    private let sample: Sample?

    init(sample: Sample? = nil) {
        self.sample = sample
        _page = State(initialValue: sample?.page ?? .intro)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // Both pages are as tall as the steps, so the buttons stay in place.
                if page == .intro {
                    stepsPage.hidden().accessibilityHidden(true)
                    introPage.transition(.opacity)
                } else {
                    stepsPage.transition(.opacity)
                }
            }
            Divider()
            buttons
                .padding(Space.lg)
        }
        .frame(width: 520)
        .gridArea("welcome")
        .noInitialFocus()
        // Quitting must work from the very first screen.
        .presentationPreventsAppTermination(false)
    }

    private var buttons: some View {
        HStack {
            if page == .intro {
                Spacer()
                Button("Not Now") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Continue") { show(.steps) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Back") { show(.intro) }
                    .keyboardShortcut("[")
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    // In the address field, Return checks the site.
                    .keyboardShortcut(addressFocused ? nil : .defaultAction)
                    .background {
                        // Escape closes too: a button takes one shortcut.
                        Button("Done") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
            }
        }
    }

    private func show(_ next: Page) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            page = next
        } completion: {
            // VoiceOver starts at the top of the new page.
            AccessibilityNotification.ScreenChanged().post()
        }
    }

    // MARK: - Introduction

    private var introPage: some View {
        VStack(spacing: 0) {
            PacketScene(frozen: sample == nil ? nil : PacketScene.sampleMoment, isStill: sample?.isStill ?? false,
                        isHighContrast: sample?.isHighContrast ?? false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, Space.xl)
                .background(LinearGradient(colors: [Palette.accent.opacity(0.2), Palette.accent.opacity(0)],
                                           startPoint: .top, endPoint: .bottom))
            VStack(spacing: Space.sm) {
                Text("Welcome to ZapretMac")
                    .font(.largeTitle.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Your provider's filter looks for the site's name at the start of a connection. ZapretMac sends that start in pieces, so the filter finds no name and the site opens.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.section)
            .padding(.vertical, Space.xxl)
        }
    }

    private var stepsPage: some View {
        VStack(spacing: 0) {
            Text("Open blocked sites in three steps")
                .font(.title.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.margin)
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
            footer
        }
    }

    /// What is not a step: opening at login, and where the app goes when closed.
    private var footer: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Toggle(isOn: Binding(get: { opensAtLogin }, set: {
                model.launchAtLogin = $0
                opensAtLogin = model.launchAtLogin
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open at login")
                    Text("After a restart or power cut, sites may not open until ZapretMac runs.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)
            .onAppear { opensAtLogin = model.launchAtLogin }
            if model.prefs.keepInMenuBar {
                Label("ZapretMac stays in the menu bar when you close its window.", systemImage: model.engine.menuBarSymbol)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.lg)
        .gridProbe("footer", area: "welcome")
        .padding(Space.margin)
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
                        .focused($addressFocused)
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
                    checkOutcome(result)
                }
            }
            .padding(.leading, StepRow<EmptyView>.textInset)
            .padding(.trailing, Space.lg)
            .padding(.bottom, Space.lg)
        }
    }

    /// What the check found. A site that stays blocked shows its kind of block
    /// once known, and offers a strategy search only when a strategy can help.
    @ViewBuilder private func checkOutcome(_ result: SiteCheck.Result) -> some View {
        if !opens && model.isDiagnosingCheck {
            HStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                Text("Finding out what kind of block it is…").foregroundStyle(.secondary)
            }
            .font(.callout)
        } else if !opens, let kind = model.checkDiagnosis, kind != .none {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                BlockVerdictLine(kind: kind).tint(Palette.accentText)
                if kind.strategyCanHelp { findButton }
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text(result.verdict(transparent: model.checkTransparent))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.sm)
                if !opens { findButton }
            }
        }
    }

    private var findButton: some View {
        Button("Find a Strategy…") {
            model.findAfterWelcome = true
            dismiss()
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
