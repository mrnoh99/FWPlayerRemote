import SwiftUI

/// Landing screen: lists the FWPlayer instances discovered on the local network
/// (a Mac, an iPad, or an iPhone running FWPlayer) and lets the user pick one to
/// control.
struct DeviceListView: View {
    @EnvironmentObject private var browser: RemoteBrowser
    @EnvironmentObject private var sessionStore: RemoteSessionStore

    var body: some View {
        NavigationStack {
            Group {
                if browser.players.isEmpty {
                    emptyState
                } else {
                    deviceList
                }
            }
            .navigationTitle("FWPlayer Remote")
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 1) {
                    Text("Developed by JaiSung NOH MD 2026")
                    Text(Self.versionString)
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 6)
            }
        }
    }

    /// App marketing version and build number, e.g. "Version 1.0 (1)".
    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(version) (\(build))"
    }

    private var deviceList: some View {
        List(browser.players) { player in
            NavigationLink {
                RemoteControlView(session: sessionStore.session(for: player))
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "hifispeaker.2.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Color.accentColor.gradient,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.name).font(.headline).lineLimit(1)
                        Text("Tap to control")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Looking for FWPlayer…", systemImage: "wifi")
        } description: {
            Text("Make sure FWPlayer is open on your Mac, iPad, or iPhone and connected to the same Wi‑Fi network.")
        } actions: {
            if browser.isBrowsing {
                ProgressView()
            }
        }
    }
}
