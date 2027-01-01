import SwiftData
import SwiftUI
import ZapretMacKit

/// The home page: one big switch, what it is doing, and a site check.
struct OverviewPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: Space.xl) {
                Hero()
                if model.updates.available != nil {
                    UpdateLink()
                }
                StrategyBanner()
                SetupCard()
                CheckCard()
                if !model.engine.recentHosts.isEmpty { RecentSitesCard() }
            }
            .frame(maxWidth: 640)
            .gridArea("overview", inset: 0)
            .padding(.horizontal, Space.margin)
            // The power button's halo already leaves room above it.
            .padding(.top, Space.md)
            .padding(.bottom, Space.margin)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
    }
}

// MARK: - Hero

private struct Hero: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: Space.sm) {
            PowerButton(state: model.engine.state, size: 112) { model.toggle() }
            VStack(spacing: Space.xs) {
                Text(headline)
                    .font(.title.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(subline)
                    .font(.callout)
                    .foregroundStyle(failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .textSelection(.enabled)
                if needsProxy {
                    Button("Use as System Proxy") {
                        model.prefs.useSystemProxy = true
                        model.systemProxyChanged()
                    }
                    .tint(Palette.accentText)
                    .disabled(model.proxy.isBusy)
                    .padding(.vertical, Space.xs)
                }
                if model.transparentHasNoEffect {
                    Button("Use as System Proxy") { model.useSystemProxyInstead() }
                        .tint(Palette.accentText)
                        .padding(.vertical, Space.xs)
                }
                NetworkLine()
                // S-104: the address other devices use while sharing.
                if model.engine.state == .running, let shared = model.sharedProxyText {
                    Label("Devices on this network can use SOCKS5 \(shared).", systemImage: "wifi")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if model.engine.state == .running { StatsLine().padding(.top, Space.xs) }
            }
            if let error = model.proxy.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity)
        .gridProbe("hero", area: "overview", edge: nil)
    }

    private var failed: Bool { if case .failed = model.engine.state { true } else { false } }

    /// Running, but no app is sent through the bypass unless the user set the
    /// address by hand.
    private var needsProxy: Bool {
        model.engine.state == .running && !model.prefs.transparentMode && !model.prefs.useSystemProxy
    }

    private var proxyHint: String {
        String(localized: "Apps do not use the bypass until you turn on the system proxy or point your browser at SOCKS5 127.0.0.1:\(String(model.prefs.port)).")
    }

    private var headline: String {
        switch model.engine.state {
        case .stopped: String(localized: "Bypass is off")
        case .starting: String(localized: "Starting…")
        case .running where model.transparentHasNoEffect: String(localized: "Transparent mode has no effect")
        case .running: String(localized: "Bypass is on")
        case .failed: String(localized: "tpws stopped")
        }
    }

    private var subline: String {
        // S-082: Transparent mode turned itself off; say why once.
        if let notice = model.transparentNotice, !failed { return needsProxy ? "\(notice) \(proxyHint)" : notice }
        return switch model.engine.state {
        case .stopped:
            String(localized: "Click the switch to open blocked sites with \(model.activeStrategy.name).")
        case .starting:
            String(localized: "Starting tpws on port \(String(model.prefs.port)).")
        case .running where model.transparentHasNoEffect:
            AppModel.transparentNoEffectText
        case .running where model.prefs.transparentMode:
            String(localized: "Every app's web traffic now goes through \(model.activeStrategy.name). No proxy settings needed.")
        case .running where needsProxy:
            proxyHint
        case .running:
            model.proxy.isApplied
                ? (model.proxyMode == .pac
                    ? String(localized: "The sites in your list now go through \(model.activeStrategy.name); other sites connect directly.")
                    : String(localized: "Every app that uses the system proxy now goes through \(model.activeStrategy.name)."))
                : String(localized: "SOCKS5 proxy ready at 127.0.0.1:\(String(model.prefs.port)). Point your browser at it.")
        case .failed(let message):
            message
        }
    }
}

/// The round on/off switch: large on the Overview page, smaller in the
/// menu bar panel. Rings, glow, and symbol scale with `size`.
struct PowerButton: View {
    let state: Engine.State
    let size: CGFloat
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The rings, glow, and symbol are drawn for a 148 pt button.
    private var scale: CGFloat { size / 148 }

    var body: some View {
        Button(action: action) {
            ZStack {
                // Soft halo while on.
                Circle()
                    .fill(Palette.accent.opacity(isOn ? 0.18 : 0))
                    .frame(width: size + 48 * scale, height: size + 48 * scale)
                    .blur(radius: 12 * scale)
                Circle()
                    .strokeBorder(isOn ? AnyShapeStyle(Palette.accent.opacity(0.35)) : AnyShapeStyle(.quaternary),
                                  lineWidth: 8 * scale)
                    .frame(width: size + 24 * scale, height: size + 24 * scale)
                Circle()
                    .fill(fill)
                    .frame(width: size, height: size)
                    .shadow(color: isOn ? Palette.accent.opacity(0.45) : .black.opacity(0.12),
                            radius: (isOn ? 20 : 8) * scale, y: (isOn ? 8 : 4) * scale)
                    .overlay(Circle().strokeBorder(.white.opacity(isOn ? 0.25 : 0.08), lineWidth: 1))
                if state == .starting {
                    ProgressView()
                        .controlSize(scale < 1 ? .regular : .large)
                        .tint(Palette.onAccent)
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 52 * scale, weight: .semibold))
                        .foregroundStyle(isOn ? AnyShapeStyle(Palette.onAccent) : AnyShapeStyle(.secondary))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .scaleEffect(hovering && !reduceMotion ? 1.03 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: state)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(isOn ? String(localized: "Turn the bypass off (Command-B)") : String(localized: "Turn the bypass on (Command-B)"))
        .accessibilityLabel(Text("Bypass"))
        .accessibilityValue(spokenValue)
    }

    private var isOn: Bool { state == .running || state == .starting }

    private var spokenValue: String {
        switch state {
        case .running: String(localized: "On")
        case .stopped: String(localized: "Off")
        case .starting, .failed: state.title
        }
    }

    private var fill: AnyShapeStyle {
        if isOn {
            AnyShapeStyle(Palette.heroFill)
        } else {
            AnyShapeStyle(.background.secondary)
        }
    }
}

// MARK: - Stats

/// Uptime and counts on one quiet line, while the bypass runs.
private struct StatsLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: Space.sm) {
            item("Running for") {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(model.engine.startedAt.map { Uptime.format(context.date.timeIntervalSince($0)) } ?? "—")
                }
            }
            // In Transparent mode tpws runs inside the helper and its output,
            // which these counts come from, is not seen.
            if !model.prefs.transparentMode {
                separator
                item("Connections") { Text(model.engine.connections.formatted()) }
                separator
                item("Sites seen") { Text(model.engine.hostsSeen.count.formatted()) }
            }
        }
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var separator: some View {
        Text(verbatim: "·").accessibilityHidden(true)
    }

    private func item(_ title: LocalizedStringKey, @ViewBuilder value: () -> some View) -> some View {
        HStack(spacing: Space.xs) {
            Text(title)
            value()
        }
    }
}

// MARK: - Setup

private struct SetupCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Query private var domains: [DomainEntry]

    private var includeCount: Int { domains.filter { !$0.isExcluded && $0.isEnabled }.count }

    var body: some View {
        @Bindable var prefs = model.prefs
        VStack(alignment: .leading, spacing: 0) {
            CardRow(title: "Strategy", symbol: "slider.horizontal.3",
                    caption: String(localized: "How tpws changes your traffic so the filter cannot read it.")) {
                StrategyMenu()
            }
            Divider().padding(.leading, 48)
            CardRow(title: "Sites", symbol: "globe",
                    caption: prefs.scope == .listOnly && includeCount == 0
                        ? String(localized: "Your list is empty. Add sites on the Sites page, or choose All sites.")
                        : (prefs.scope == .allSites ? String(localized: "Every site goes through the bypass.")
                                                    : String(localized: "Only the \(includeCount) sites in your list."))) {
                Picker("Sites", selection: Binding(get: { prefs.scope },
                                                  set: { prefs.scope = $0; model.restartIfRunning() })) {
                    Text("All sites").tag(Scope.allSites)
                    Text("My list").tag(Scope.listOnly)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Divider().padding(.leading, 48)
            if !prefs.transparentMode {
                systemProxyRow
                Divider().padding(.leading, 48)
            }
            transparentModeRow
        }
        .card()
        .gridProbe("setup", area: "overview")
    }

    /// Shown in both modes, so the way to Settings is always in the same place.
    private var transparentModeRow: some View {
        CardRow(title: "Transparent mode", symbol: "arrow.triangle.branch",
                caption: transparentModeCaption, info: .transparentMode) {
            Button("Settings…") {
                model.settingsTab = .advanced
                openSettings()
            }
            .tint(Palette.accentText)
            .help("Open Settings > Advanced")
        }
    }

    private var transparentModeCaption: String {
        guard model.prefs.transparentMode else {
            return String(localized: "Also covers apps that ignore the system proxy. Turn it on in Settings > Advanced.")
        }
        if model.prefs.blockQUIC, let version = model.helper.helperVersion, !HelperInfo.canBlockQUIC(version: version) {
            return String(localized: "QUIC is not blocked: the helper needs an update.")
        }
        return String(localized: "On in Settings > Advanced. Apps need no proxy settings.")
    }

    private var systemProxyRow: some View {
        let prefs = model.prefs
        return CardRow(title: "System proxy", symbol: "point.3.connected.trianglepath.dotted",
                       caption: prefs.useSystemProxy && model.proxyMode == .pac
                           ? String(localized: "Only the sites in your list go through ZapretMac; others connect directly.")
                           : String(localized: "Sends Safari, Chrome, and other apps through ZapretMac. Turned back when it stops.")) {
            Toggle("System proxy", isOn: Binding(get: { prefs.useSystemProxy },
                                                set: { prefs.useSystemProxy = $0; model.systemProxyChanged() }))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(model.proxy.isBusy)
        }
    }
}

/// A menu of every strategy, built-in and custom.
struct StrategyMenu: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \CustomStrategy.createdAt) private var custom: [CustomStrategy]

    var body: some View {
        Menu {
            Section("Built-in") {
                ForEach(Preset.all) { preset in
                    Toggle(isOn: Binding(get: { model.prefs.strategyID == "preset:\(preset.id)" },
                                         set: { _ in model.choose(strategy: "preset:\(preset.id)") })) {
                        Label(preset.name, systemImage: preset.symbol)
                    }
                }
            }
            if !custom.isEmpty {
                Section("Yours") {
                    ForEach(custom) { strategy in
                        Toggle(strategy.name, isOn: Binding(get: { model.prefs.strategyID == strategy.selectionID },
                                                            set: { _ in model.choose(strategy: strategy.selectionID) }))
                    }
                }
            }
            Divider()
            Button("New Strategy…") { model.newStrategy() }
        } label: {
            Text(activeName)
        }
        .tint(Palette.accentText)
        .fixedSize()
        .accessibilityLabel(Text("Strategy"))
        .accessibilityValue(activeName)
    }

    private var activeName: String {
        custom.first { $0.selectionID == model.prefs.strategyID }?.name ?? model.activeStrategy.name
    }
}

private struct CardRow<Control: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    let caption: String
    /// A "?" after the title that explains the term.
    var info: InfoButton? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(Palette.accentText)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.xs) {
                    Text(title).font(.body.weight(.medium))
                    if let info { info.tint(Palette.accentText) }
                }
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.lg)
            control
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
    }
}

// MARK: - Site check

private struct CheckCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var prefs = model.prefs
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Label("Check a site", systemImage: "checkmark.seal")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            HStack(spacing: Space.sm) {
                TextField("Address", text: $prefs.testURL, prompt: Text("discord.com"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.runCheck() }
                Button {
                    model.runCheck()
                } label: {
                    if model.isChecking {
                        ProgressView().controlSize(.small).frame(minWidth: 48)
                    } else {
                        Text("Check").frame(minWidth: 48)
                    }
                }
                .buttonStyle(.borderedProminent)
                // The spinner has no words of its own.
                .accessibilityLabel(Text("Check"))
                .disabled(model.isChecking || SiteCheck.url(from: prefs.testURL) == nil)
                .help("Open the site with and without ZapretMac (Command-T)")
            }
            if let result = model.check, model.checkTransparent {
                // In Transparent mode there is no direct path to compare with:
                // pf sends the check through tpws like every other app.
                CheckRow(title: "With ZapretMac", outcome: result.direct)
                    .padding(.top, Space.xs)
                HStack(alignment: .firstTextBaseline) {
                    Text(result.verdict(transparent: true))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else if let result = model.check {
                VStack(spacing: Space.sm) {
                    CheckRow(title: "Without ZapretMac", outcome: result.direct)
                    if let via = result.throughZapret {
                        CheckRow(title: "With ZapretMac", outcome: via)
                    } else {
                        HStack {
                            Text("With ZapretMac").foregroundStyle(.secondary)
                            Spacer()
                            Text("Turn the bypass on to compare").font(.callout).foregroundStyle(.tertiary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, Space.xs)
                // Why the site does not open directly (S-101).
                if model.isDiagnosingCheck {
                    HStack(spacing: Space.sm) {
                        ProgressView().controlSize(.small)
                        Text("Finding out what kind of block it is…").foregroundStyle(.secondary)
                        Spacer()
                    }
                    .font(.callout)
                } else if let kind = model.checkDiagnosis {
                    BlockVerdictLine(kind: kind).tint(Palette.accentText)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(result.verdict(transparent: false))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !(result.throughZapret?.isOK ?? result.direct.isOK) {
                        Button("Find a Strategy…") { model.openFinder() }
                            .tint(Palette.accentText)
                            .help("Try every strategy on this site (Shift-Command-T)")
                    }
                }
            } else {
                Text("Opens the address once directly and once through tpws, so you can see whether the strategy helps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Space.lg)
        .card()
        .gridProbe("check", area: "overview")
    }
}

extension SiteCheck.Result {
    /// What the check says about the site, in one sentence. In Transparent
    /// mode the direct fetch already went through tpws.
    func verdict(transparent: Bool) -> String {
        if transparent {
            return direct.isOK ? String(localized: "ZapretMac opens this site in Transparent mode.")
                               : String(localized: "Still blocked. Try another strategy.")
        }
        guard let via = throughZapret else {
            return direct.isOK ? String(localized: "The site opens without help.") : String(localized: "The site does not open directly.")
        }
        switch (direct.isOK, via.isOK) {
        case (false, true): return String(localized: "ZapretMac opens this site. The strategy works.")
        case (true, true): return String(localized: "The site opens either way.")
        case (false, false): return String(localized: "Still blocked. Try another strategy.")
        case (true, false): return String(localized: "The strategy breaks this site. Add it to Never Touch, or pick another strategy.")
        }
    }
}

private struct CheckRow: View {
    let title: LocalizedStringKey
    let outcome: SiteCheck.Outcome

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            switch outcome {
            case .ok(let status, let ms):
                Label("\(status) · \(ms) ms", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .monospacedDigit()
                    // Green and the checkmark alone say that it worked.
                    .accessibilityLabel(Text(verbatim: "\(String(localized: "works")), \(status) · \(ms) ms"))
            case .failed(let reason):
                Label(reason, systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Recent sites

private struct RecentSitesCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Label("Recent sites", systemImage: "clock.arrow.circlepath")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: Space.sm) {
                ForEach(model.engine.recentHosts, id: \.self) { host in
                    Text(host)
                        .font(.callout)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        .background(.quaternary.opacity(0.6), in: Capsule())
                        .contextMenu { actions(host) }
                        .accessibilityActions { actions(host) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.lg)
        .card()
        .gridProbe("recent", area: "overview")
    }

    @ViewBuilder private func actions(_ host: String) -> some View {
        Button("Add to Sites to Unblock") { model.addDomains(from: host, excluded: false) }
        Button("Add to Never Touch") { model.addDomains(from: host, excluded: true) }
    }
}

// MARK: - Shared

extension View {
    /// A rounded content card on the window background.
    func card() -> some View {
        background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 1))
    }
}

/// Lays children out left to right and wraps to new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            row = max(row, size.height)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
