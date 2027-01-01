import SwiftUI
import ZapretMacKit

extension StrategyWatch.Notice {
    var title: String {
        switch self {
        case .found, .nothingFound, .transparent: String(localized: "Your strategy stopped working")
        case .switched: String(localized: "ZapretMac switched your strategy")
        case .working: String(localized: "Your strategy works")
        case .neverOpened: String(localized: "This strategy did not help")
        case .nothingToWatch: String(localized: "No site to watch yet")
        case .noInternet: String(localized: "No internet connection")
        case .unreachable: String(localized: "No answer")
        }
    }

    /// Every sentence reads right with one site and with two.
    var message: String {
        switch self {
        case .found(let sites, let strategy):
            String(localized: "\(strategy.name) opens \(Self.list(sites)).")
        case .nothingFound(let sites, .dns):
            String(localized: "None of your strategies opens \(Self.list(sites)).") + " " + BlockKind.dns.message
        case .nothingFound(let sites, _):
            String(localized: "None of your strategies opens \(Self.list(sites)). A thorough scan tries many more.")
        case .transparent(let sites):
            String(localized: "ZapretMac could not open \(Self.list(sites)). In Transparent mode it does not look for another strategy by itself.")
        case .switched(let sites, let from, let to):
            String(localized: "\(from.name) stopped opening \(Self.list(sites)), so the bypass now uses \(to.name).")
        case .working(let sites):
            String(localized: "ZapretMac opened \(Self.list(sites)) through the bypass.")
        case .neverOpened(let sites):
            String(localized: "ZapretMac could not open \(Self.list(sites)) through the bypass. It watches a site only after it has opened once.")
        case .nothingToWatch:
            String(localized: "Check a site that opens through the bypass, or add one in Settings > General.")
        case .noInternet:
            String(localized: "ZapretMac could not check your strategy. Try again when you are online.")
        case .unreachable(let sites):
            String(localized: "ZapretMac got no answer from \(Self.list(sites)). The site may be down or its address blocked, and another strategy would not change that.")
        }
    }

    var symbol: String {
        switch self {
        case .found, .nothingFound, .transparent: "exclamationmark.triangle.fill"
        case .switched: "arrow.triangle.2.circlepath"
        case .working: "checkmark.circle.fill"
        case .neverOpened, .nothingToWatch, .unreachable: "info.circle"
        case .noInternet: "wifi.slash"
        }
    }

    var color: AnyShapeStyle {
        switch self {
        case .found, .nothingFound, .transparent: AnyShapeStyle(.orange)
        case .working: AnyShapeStyle(.green)
        default: AnyShapeStyle(Palette.accentText)
        }
    }

    private static func list(_ sites: [String]) -> String { sites.formatted(.list(type: .and)) }
}

/// What the strategy watch found, as a card on Overview.
struct StrategyBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.strategyWatch.isAnswering {
            HStack(spacing: Space.md) {
                ProgressView().controlSize(.small).frame(width: Space.xxl)
                Text("Checking your strategy…")
                Spacer(minLength: 0)
            }
            .padding(Space.lg)
            .card()
            .gridProbe("watch", area: "overview")
        } else if let notice = model.strategyWatch.notice {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                NoticeIcon(notice: notice, width: Space.xxl)
                VStack(alignment: .leading, spacing: Space.md) {
                    NoticeText(notice: notice)
                    HStack(spacing: Space.sm) {
                        if case .nothingFound(_, .dns) = notice { EncryptedDNSButton(model: model).tint(Palette.accentText) }
                        NoticeButtons(notice: notice)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(Space.lg)
            .card()
            .gridProbe("watch", area: "overview")
        }
    }
}

/// The same in the menu bar panel: only problems, not answers.
struct StrategyPanelRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let notice = model.strategyWatch.machine.problem {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                NoticeIcon(notice: notice)
                VStack(alignment: .leading, spacing: Space.sm) {
                    NoticeText(notice: notice)
                    HStack(spacing: Space.sm) {
                        NoticeButtons(notice: notice) {
                            openWindow(id: "main")
                            MenuBarMode.windowOpened()
                        }
                    }
                    .controlSize(.small)
                }
                Spacer(minLength: 0)
            }
            .padding(Space.md)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.bottom, Space.md)
        }
    }
}

private struct NoticeIcon: View {
    let notice: StrategyWatch.Notice
    /// Lines the text up with the rows below it.
    var width: CGFloat = Space.xl

    var body: some View {
        Image(systemName: notice.symbol)
            .foregroundStyle(notice.color)
            .frame(width: width)
            .accessibilityHidden(true)
    }
}

private struct NoticeText: View {
    let notice: StrategyWatch.Notice

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(notice.title).font(.body.weight(.medium))
            Text(notice.message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct NoticeButtons: View {
    let notice: StrategyWatch.Notice
    /// Runs first when the next step is in the window.
    var openWindow: () -> Void = {}
    @Environment(AppModel.self) private var model

    var body: some View {
        let watch = model.strategyWatch
        switch notice {
        case .found(_, let strategy):
            Button("Switch") { watch.use(strategy) }
                .buttonStyle(.borderedProminent)
                .help(String(localized: "Use \(strategy.name) from now on"))
        case .nothingFound(let sites, _):
            finderButton(Text("Thorough Scan…"), sites: sites, depth: .thorough)
        case .transparent(let sites), .neverOpened(let sites):
            finderButton(Text("Find a Strategy…"), sites: sites, depth: .quick)
        case .switched(_, let from, _):
            Button("Go Back") { watch.goBack() }
                .help(String(localized: "Use \(from.name) again"))
                .tint(Palette.accentText)
        case .working, .nothingToWatch, .noInternet, .unreachable:
            EmptyView()
        }
        Button("Dismiss") { watch.dismiss() }
            .tint(Palette.accentText)
    }

    private func finderButton(_ title: Text, sites: [String], depth: ScanDepth) -> some View {
        Button {
            openWindow()
            model.openFinder(for: sites, depth: depth)
        } label: {
            title
        }
        .tint(Palette.accentText)
        .disabled(model.hasSheet)
    }
}

/// Settings > General: the watch, the automatic switch, and the sites.
struct StrategyWatchSettings: View {
    @Environment(AppModel.self) private var model
    @State private var sites = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        @Bindable var prefs = model.prefs
        let watch = model.strategyWatch
        Section {
            Toggle("Watch whether my strategy still works", isOn: $prefs.watchStrategy)
            Toggle("Switch to a working strategy automatically", isOn: $prefs.switchAutomatically)
                .disabled(!prefs.watchStrategy)
            LabeledContent("Sites to watch") {
                TextField("Sites to watch", text: $sites, prompt: Text("The sites you check"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($isTyping)
                    .onSubmit(apply)
                    .onChange(of: isTyping) { if !isTyping { apply() } }
                    .help("One or two addresses, separated by a space. Leave it empty to watch the sites you check.")
            }
            LabeledContent {
                if watch.isAnswering {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Check Now") { watch.checkNow() }
                        .disabled(!watch.canCheckNow)
                        .help("Check whether your strategy still works (Shift-Command-K)")
                }
            } label: {
                Text(watch.watched.isEmpty ? String(localized: "No site to watch yet")
                                           : String(localized: "Watching \(watch.watched.formatted(.list(type: .and)))"))
                if let answer = watch.notice {
                    Text(answer.message)
                } else if watch.watched.isEmpty {
                    Text("A site is watched after it has opened through the bypass once.")
                }
            }
        } header: {
            Text("Strategy")
        } footer: {
            Text("While the bypass is on, ZapretMac opens these sites in the background about every 30 minutes. When one stops opening, it tries your other strategies and tells you which one works.")
                .foregroundStyle(.secondary)
        }
        .onAppear {
            sites = prefs.watchSites
            watch.refreshSites()
        }
    }

    /// Keeps at most two addresses, and opens new ones once to start watching them.
    private func apply() {
        let hosts = SiteCheck.urls(from: sites).prefix(StrategyWatch.maxSites).map {
            $0.scheme == "https" && $0.path().count < 2 ? $0.host ?? $0.absoluteString : $0.absoluteString
        }
        sites = hosts.joined(separator: " ")
        guard sites != model.prefs.watchSites else { return }
        model.prefs.watchSites = sites
        model.strategyWatch.refreshSites()
        if !hosts.isEmpty, model.strategyWatch.canCheckNow { model.strategyWatch.checkNow() }
    }
}
