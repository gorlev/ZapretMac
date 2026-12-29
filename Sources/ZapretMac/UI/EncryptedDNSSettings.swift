import SwiftUI
import ZapretMacKit

/// Settings > Advanced: choose a DNS provider, set its profile up, and see
/// whether this Mac's lookups are encrypted.
struct EncryptedDNSSettings: View {
    @Environment(AppModel.self) private var model
    @State private var status = EncryptedDNSStatus.unknown
    @State private var checks = 0

    var body: some View {
        @Bindable var model = model
        @Bindable var prefs = model.prefs
        Section {
            Picker("DNS provider", selection: $prefs.dnsProvider) {
                ForEach(DNSProvider.allCases) { Text(verbatim: $0.name).tag($0) }
            }
            .tint(Palette.accentText)
            if status != .unknown {
                LabeledContent("DNS lookups") {
                    Label(status == .encrypted ? String(localized: "Encrypted") : String(localized: "Not encrypted"),
                          systemImage: status == .encrypted ? "lock.fill" : "lock.open")
                        .foregroundStyle(status == .encrypted ? AnyShapeStyle(Palette.accentText) : AnyShapeStyle(.secondary))
                }
                .help("How macOS made this app's last test lookup. Browsers can have a DNS setting of their own.")
            }
            HStack {
                Button("Set Up…") { model.showDNSSetup = true }
                Button("Open Device Management…") { EncryptedDNSSetup.openDeviceManagement() }
                    .help("Remove the profile there to go back to your network's DNS")
            }
        } header: {
            Text("Encrypted DNS")
        } footer: {
            Text("Keeps your internet provider from changing DNS answers. It changes DNS for the whole Mac and stays on when ZapretMac is off or deleted. To undo it, remove the profile in Device Management.")
                .foregroundStyle(.secondary)
        }
        .sheet(isPresented: $model.showDNSSetup) {
            EncryptedDNSSheet(provider: prefs.dnsProvider)
                .themed()
        }
        .task(id: checks) {
            let new = await EncryptedDNSSetup.status()
            guard !Task.isCancelled else { return }
            status = new
            EncryptedDNSSetup.lastStatus = new
        }
        // The person comes back from System Settings: look again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in checks += 1 }
    }
}

/// What happens next, before macOS gets the profile.
struct EncryptedDNSSheet: View {
    let provider: DNSProvider
    @Environment(\.dismiss) private var dismiss
    @State private var answers: Bool?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Set Up Encrypted DNS").font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("ZapretMac makes a configuration profile for \(provider.name). You review and install it in System Settings.")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: Space.sm) {
                step(1, Text("Click Open Profile. System Settings opens at General > Device Management."))
                step(2, Text("In the list, double-click “\(String(localized: "Encrypted DNS (\(provider.name))"))”."))
                step(3, Text("Click Install and enter your Mac's password if asked."))
            }
            VStack(alignment: .leading, spacing: Space.sm) {
                note("info.circle", Text("macOS calls the profile unverified because it is not signed. It contains only the DNS setting."))
                note("desktopcomputer", Text("This changes DNS for the whole Mac and stays on when ZapretMac is off or deleted. \(provider.name) then sees the names of the sites you visit."))
                note("arrow.uturn.backward", Text("If sites stop opening on some network, remove the profile in Device Management."))
            }
            .foregroundStyle(.secondary)
            if answers == false {
                warning(Text("\(provider.name) does not answer on this network. With this profile, sites may not open. Try another provider."))
            }
            if let failure { warning(Text(verbatim: failure)) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Open Profile", action: open)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Space.xl)
        .frame(width: 440)
        .noInitialFocus()
        .task {
            let result = await EncryptedDNSSetup.answers(provider)
            if !Task.isCancelled { answers = result }
        }
    }

    private func step(_ number: Int, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text(verbatim: "\(number).").monospacedDigit().frame(width: 20, alignment: .trailing)
            text
        }
        .accessibilityElement(children: .combine)
    }

    private func note(_ symbol: String, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: symbol).frame(width: 20).accessibilityHidden(true)
            text
        }
        .font(.callout)
    }

    private func warning(_ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).frame(width: 20)
                .accessibilityHidden(true)
            text
        }
        .font(.callout)
    }

    private func open() {
        Task {
            do {
                try await EncryptedDNSSetup.openProfile(for: provider)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// Opens Settings > Advanced, where encrypted DNS is set up. Used in the
/// Bypass menu and next to a DNS block.
struct EncryptedDNSButton: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Set Up Encrypted DNS…") {
            model.settingsTab = .advanced
            openSettings()
        }
    }
}
