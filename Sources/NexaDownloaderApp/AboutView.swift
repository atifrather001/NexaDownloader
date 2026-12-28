import AppKit
import SwiftUI

/// The About screen, in the style of NexaSecure's other apps.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private static let repository = URL(string: "https://github.com/\(Updater.repository)")!
    private static let background = Color(red: 0.055, green: 0.071, blue: 0.106)
    private static let accent = Color(red: 1.0, green: 0.62, blue: 0.16)

    var body: some View {
        VStack(spacing: 0) {
            logo("AboutLogo", "png", label: "NexaDownloader logo")
                .frame(width: 128, height: 128)

            Text("NexaDownloader")
                .font(.system(size: 24, weight: .semibold))
                .padding(.top, 10)
            Text("Version \(Updater.currentVersion)")
                .foregroundStyle(.secondary)
                .padding(.top, 2)

            UpdateControl()
                .padding(.top, 12)

            Text("An App by NexaSecure Cloud and AI")
                .fontWeight(.medium)
                .foregroundStyle(Self.accent)
                .padding(.top, 8)
            Text("A download manager for Intel and Apple silicon Macs. Fast multi-connection downloads, pause and resume, and a Nexa button in your browser for videos and files.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            HStack(spacing: 8) {
                linkButton("GitHub", icon: "globe", url: Self.repository)
                linkButton("Report issue", icon: "ladybug", url: Self.repository.appendingPathComponent("issues"))
                linkButton("License", icon: "doc.text", url: Self.repository.appendingPathComponent("blob/main/LICENSE"))
            }
            .padding(.top, 16)

            HStack {
                Text(versionInfo)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(versionInfo, forType: .string)
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.plain)
                .help("Copy version info")
                .accessibilityLabel("Copy version info")
            }
            .padding(10)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            .padding(.top, 12)

            // Dark lettering on white, so it keeps its own light panel here.
            logo("CompanyLogo", "png", label: "NexaSecure AI logo")
                .frame(width: 194, height: 91)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.top, 16)
            Text("© 2026 NexaSecure Cloud and AI Inc.\nFree and open source under the MIT License.\nNot affiliated with Internet Download Manager.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 10)

            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .background(Self.background)
        .environment(\.colorScheme, .dark)
    }

    private var versionInfo: String {
        #if arch(arm64)
        let processor = "Apple silicon"
        #else
        let processor = "Intel"
        #endif
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "NexaDownloader \(Updater.currentVersion) (\(processor))\n"
            + "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }

    private func linkButton(_ title: String, icon: String, url: URL) -> some View {
        Button { NSWorkspace.shared.open(url) } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func logo(_ name: String, _ type: String, label: String) -> some View {
        if let url = Bundle.main.url(forResource: name, withExtension: type), let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .accessibilityLabel(label)
        }
    }
}
