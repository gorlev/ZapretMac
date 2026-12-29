import AppKit
import SwiftUI
import ZapretMacKit

/// Shows the exact text of a problem report, to copy or save. Nothing is sent by itself.
struct ProblemReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Problem Report").font(.title2.weight(.semibold))
                Text("Site names, IP addresses, Wi-Fi names, and your name are taken out. Nothing is sent by itself: read the text, then copy or save it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.lg)
            Divider()
            ScrollView {
                if let text {
                    Text(verbatim: text)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Space.lg)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(Space.lg)
                }
            }
            .fitsContent(max: 440)
            .background(.background)
            Divider()
            HStack {
                Button(copied ? String(localized: "Copied") : String(localized: "Copy"),
                       systemImage: copied ? "checkmark" : "document.on.document") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text ?? "", forType: .string)
                    copied = true
                }
                .disabled(text == nil)
                Button("Save…", systemImage: "square.and.arrow.down") { model.saveReport(text ?? "") }
                    .disabled(text == nil)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(Space.lg)
        }
        .frame(width: 640)
        .noInitialFocus()
        .task { text = await ProblemReport.current(model).makeText() }
        .onExitCommand { dismiss() }
    }
}
