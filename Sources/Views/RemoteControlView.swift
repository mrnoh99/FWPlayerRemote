import SwiftUI
import SACD30nKit

/// The remote control surface for a single FWPlayer: now-playing info, transport
/// buttons, and the live queue. Sends commands over the network and reflects the
/// state pushed back by the player.
struct RemoteControlView: View {
    @StateObject private var session: RemoteSession
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab = 0
    /// The Library tab's navigation stack, owned here so "Locate File" can drive
    /// it from the queue or a playlist.
    @State private var libraryPath: [LibraryRoute] = []
    /// The file a "Locate File" action is revealing (highlighted in its folder).
    @State private var locateFilePath: String?
    /// The colour of the current cover, behind Now Playing.
    @State private var coverColor = ArtworkTheme.fallback
    /// Text typed into the new/rename playlist alert.
    @State private var playlistPromptName = ""

    init(session: RemoteSession) {
        _session = StateObject(wrappedValue: session)
    }

    /// Bottom space reserved for the floating panel (content + home indicator).
    private static let floatingPanelInset: CGFloat = 76

    var body: some View {
        remoteMainContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, Self.floatingPanelInset + (showsMiniPlayer ? MiniPlayerBar.height + 8 : 0))
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    if showsMiniPlayer {
                        MiniPlayerBar(session: session) {
                            Haptics.selection()
                            selectedTab = 0
                        }
                    }
                    floatingPanelBar
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            .background {
                if selectedTab == 0, showsPlayer { PlayerBackdrop(color: coverColor) }
            }
            // A new cover recolours the backdrop; until it arrives the last colour stays.
            .task(id: session.currentArtwork.map { ObjectIdentifier($0) }) {
                guard let cover = session.currentArtwork,
                      let color = await ArtworkTheme.color(of: cover) else { return }
                coverColor = color
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                ConnectionBanner(session: session)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let note = session.protocolNote {
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.bar)
                }
            }
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(selectedTab == 1 && !libraryPath.isEmpty)
            .toolbar {
                if selectedTab == 1, !libraryPath.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: goToLibraryHome) {
                            Image(systemName: "chevron.left")
                        }
                    }
                }
            }
            .onAppear { session.connectIfNeeded() }
            .alert(playlistPromptTitle,
                   isPresented: Binding(
                       get: { session.playlistPrompt != nil },
                       set: { if !$0 { session.playlistPrompt = nil } }
                   )) {
                // Captured now so the buttons still know the prompt after the
                // alert dismisses and clears it.
                let prompt = session.playlistPrompt
                TextField("Playlist name", text: $playlistPromptName)
                Button("Cancel", role: .cancel) {}
                Button(playlistPromptActionTitle) {
                    let name = playlistPromptName.trimmingCharacters(in: .whitespacesAndNewlines)
                    switch prompt {
                    case .create(let tracks):
                        session.createPlaylist(name: name, tracks: tracks)
                    case .rename(let id, _):
                        if !name.isEmpty { session.renamePlaylist(id, to: name) }
                    case nil:
                        break
                    }
                }
            }
            .onChange(of: session.playlistPrompt) { _, prompt in
                switch prompt {
                case .rename(_, let current): playlistPromptName = current
                default: playlistPromptName = ""
                }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: session.appDidBecomeActive()
                case .background: session.appDidEnterBackground()
                default: break
                }
            }
            .onChange(of: session.status) { _, new in
                if new == .connected { pin = "" }
            }
            .onChange(of: libraryPath) { _, _ in
                clearLocateFocusIfNeeded()
                recordCurrentSourcePath()
            }
    }

    /// Remembers the folder we're currently in for this source, so re-opening the
    /// source from the Library home returns to where we left (not the deepest
    /// folder ever visited). Held on the session so it survives view recreation.
    private func recordCurrentSourcePath() {
        guard case .folder(let folder)? = libraryPath.last else { return }
        session.lastSourcePath[folder.sourceID] = folder.path
    }

    private var screenTitle: String {
        if selectedTab == 2 { return "SACD 30n" }
        guard selectedTab == 1 else { return session.playerName }
        guard let route = libraryPath.last else { return "Library" }
        return route.screenTitle
    }

    private var floatingPanelBar: some View {
        FloatingRemotePanel(selectedTab: $selectedTab)
            .frame(maxWidth: .infinity)
            // Keep the panel fixed — don't slide with library navigation pushes.
            .transaction { transaction in
                transaction.animation = nil
            }
    }

    private var remoteMainContent: some View {
        ZStack {
            nowPlayingScreen
                .opacity(selectedTab == 0 ? 1 : 0)
                .allowsHitTesting(selectedTab == 0)
                .accessibilityHidden(selectedTab != 0)

            libraryScreen
                .opacity(selectedTab == 1 ? 1 : 0)
                .allowsHitTesting(selectedTab == 1)
                .accessibilityHidden(selectedTab != 1)

            // Marantz SACD 30n remote (github.com/mrnoh99/SACD30N, SACD30nKit).
            // On iPad keep the remote clear of the title bar above and the floating panel below.
            SACD30nRemoteView(wideInsets: EdgeInsets(top: 56, leading: 0, bottom: 64, trailing: 0))
                .opacity(selectedTab == 2 ? 1 : 0)
                .allowsHitTesting(selectedTab == 2)
                .accessibilityHidden(selectedTab != 2)
        }
        .clipped()
        // Opening Now Playing here opens it on the player too.
        .onChange(of: selectedTab) { _, tab in
            if tab == 0 { session.showNowPlaying() }
        }
    }

    /// The player stays on screen through a reconnect (the banner says what's going on), so a
    /// short dropout doesn't blank it.
    private var showsPlayer: Bool {
        guard !session.needsPINEntry else { return false }
        return session.status == .connected || session.state != nil
    }

    /// While browsing, what's playing sits above the tab panel.
    private var showsMiniPlayer: Bool {
        selectedTab == 1 && showsPlayer && session.currentTrack != nil
    }

    @ViewBuilder
    private var nowPlayingScreen: some View {
        if showsPlayer {
            NowPlayingScreen(session: session, onLocate: { locate($0) })
        } else {
            connectionScreen
        }
    }

    @ViewBuilder
    private var connectionScreen: some View {
        switch session.status {
        case .connecting, .authenticating:
            ProgressView(session.hasSavedPIN ? "Reconnecting…" : "Connecting…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .awaitingPIN where session.needsPINEntry:
            pinEntry
        case .awaitingPIN:
            ProgressView("Connecting…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            failure(message)
        case .connected:
            EmptyView()
        case .disconnected:
            ProgressView(session.hasSavedPIN ? "Reconnecting…" : "Disconnected")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { session.connectIfNeeded() }
        }
    }

    @ViewBuilder
    private var libraryScreen: some View {
        ZStack {
            libraryNavigationStack

            if session.status != .connected, session.library == nil {
                ContentUnavailableView {
                    Label("Not Connected", systemImage: "wifi")
                } description: {
                    Text("Connect to \(session.playerName) to browse its library.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
            }
        }
    }

    /// Library browser driven by `libraryPath` (no NavigationStack push — keeps the
    /// floating panel fixed while browsing folders and playlists).
    private var libraryNavigationStack: some View {
        Group {
            if let route = libraryPath.last {
                libraryDestination(for: route)
            } else {
                LibraryView(session: session, onOpen: openLibraryRoute)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(nil, value: libraryPath.count)
    }

    private var playlistPromptTitle: String {
        if case .rename = session.playlistPrompt { return "Rename Playlist" }
        return "New Playlist"
    }

    private var playlistPromptActionTitle: String {
        if case .rename = session.playlistPrompt { return "Rename" }
        return "Create"
    }

    private func openLibraryRoute(_ route: LibraryRoute) {
        // Opening a source from the Library home: jump to the folder we last
        // browsed in it, rather than its root.
        if libraryPath.isEmpty, case .folder(let folder) = route, folder.path.isEmpty,
           let saved = session.lastSourcePath[folder.sourceID], !saved.isEmpty {
            libraryPath = folderRouteChain(sourceID: folder.sourceID, folderPath: saved)
            return
        }
        libraryPath.append(route)
    }

    private func popLibrary() {
        guard !libraryPath.isEmpty else { return }
        libraryPath.removeLast()
    }

    /// Returns all the way to the Library home (source/playlist list). The
    /// in-list "‹ parent" row handles one level up; the top arrow exits the
    /// whole browse.
    private func goToLibraryHome() {
        libraryPath.removeAll()
        locateFilePath = nil
    }

    @ViewBuilder
    private func libraryDestination(for route: LibraryRoute) -> some View {
        switch route {
        case .queue:
            QueueBrowseView(session: session, onLocate: { locate($0) })
        case .history:
            HistoryBrowseView(session: session, onLocate: { locate($0) })
        case .folder(let folder):
            FolderBrowseView(
                session: session,
                sourceID: folder.sourceID,
                path: folder.path,
                title: folder.title,
                onOpenFolder: { openLibraryRoute(.folder($0)) },
                onGoBack: popLibrary,
                focusFilePath: locateFilePath
            )
        case .playlist(let playlist):
            PlaylistBrowseView(
                session: session,
                playlist: playlist,
                onLocate: { locate($0) }
            )
            .id(playlist.id)   // each playlist starts out of Edit mode
        }
    }

    // MARK: - Locate File

    /// Switches to the Library tab and opens the folder containing `track`,
    /// scrolling to (and highlighting) the file.
    private func locate(sourceID: String, path: String) {
        libraryPath = folderRoutes(sourceID: sourceID, path: path)
        locateFilePath = path
        selectedTab = 1
    }

    private func locate(_ track: RemoteTrack) {
        guard let sourceID = track.sourceID, let path = track.path else { return }
        locate(sourceID: sourceID, path: path)
    }

    private func locate(_ track: RemoteQueueTrack) {
        locate(sourceID: track.sourceID, path: track.path)
    }

    /// Drops the "Locate File" highlight once the user leaves the target folder.
    private func clearLocateFocusIfNeeded() {
        guard let focusedPath = locateFilePath else { return }
        let targetFolder = (focusedPath as NSString).deletingLastPathComponent
        let visibleFolderPaths = libraryPath.compactMap { route -> String? in
            guard case .folder(let folder) = route else { return nil }
            return folder.path
        }
        if !visibleFolderPaths.contains(targetFolder) {
            locateFilePath = nil
        }
    }

    /// Builds the navigation chain down to the folder that holds `path` (a file),
    /// starting at the source root so the back button walks back up naturally.
    private func folderRoutes(sourceID: String, path: String) -> [LibraryRoute] {
        folderRouteChain(sourceID: sourceID, folderPath: (path as NSString).deletingLastPathComponent)
    }

    /// Builds the navigation chain down to and INCLUDING `folderPath` (a folder),
    /// starting at the source root. Used to restore a source's last folder.
    private func folderRouteChain(sourceID: String, folderPath: String) -> [LibraryRoute] {
        let sourceName = session.library?.sources.first { $0.id == sourceID }?.displayName ?? "Source"
        var routes: [LibraryRoute] = [.folder(RemoteFolderRoute(sourceID: sourceID, path: "", title: sourceName))]
        guard !folderPath.isEmpty else { return routes }
        var accumulated = ""
        for component in folderPath.split(separator: "/").map(String.init) {
            accumulated = accumulated.isEmpty ? component : accumulated + "/" + component
            routes.append(.folder(RemoteFolderRoute(sourceID: sourceID, path: accumulated, title: component)))
        }
        return routes
    }

    // MARK: - PIN pairing

    @State private var pin = ""
    private static let pinLength = 4
    @FocusState private var pinFocused: Bool

    private var pinEntry: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.rectangle")
                .font(.system(size: 48))
                .foregroundStyle(.tint)

            Text("Enter PIN")
                .font(.title2.weight(.semibold))
            Text("Enter the 4-digit PIN shown on \(session.playerName) in Settings under Remote. You only need to do this once.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            TextField("0000", text: $pin)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .multilineTextAlignment(.center)
                .font(.title.monospacedDigit())
                .focused($pinFocused)
                .onChange(of: pin) { _, new in
                    let digits = new.filter(\.isNumber)
                    pin = String(digits.prefix(Self.pinLength))
                }

            if let authError = session.authError {
                Text(authError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                session.authenticate(with: pin)
            } label: {
                if session.status == .authenticating {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text("Connect")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(pin.count != Self.pinLength || session.status == .authenticating)
        }
        .padding(.horizontal, 32)
        .onAppear { pinFocused = true }
    }

    private func failure(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Can't Connect", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") {
                session.reconnect()
            }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// A thin bar under the navigation title while the link to the player is down, so every tab
/// (not just Now Playing) shows that the screen may be out of date and can retry.
private struct ConnectionBanner: View {
    @ObservedObject var session: RemoteSession

    var body: some View {
        if let text = message {
            HStack(spacing: 8) {
                if isRetrying {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "wifi.slash")
                }
                Text(text).font(.caption)
                Spacer()
                if !isRetrying {
                    Button("Reconnect") { session.reconnect() }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    private var isRetrying: Bool {
        switch session.status {
        case .connecting, .authenticating, .awaitingPIN: return true
        case .disconnected: return session.hasSavedPIN
        case .connected, .failed: return false
        }
    }

    private var message: LocalizedStringKey? {
        switch session.status {
        case .connected: return nil
        case .awaitingPIN where session.needsPINEntry: return nil   // the PIN screen says it
        case .connecting, .authenticating, .awaitingPIN:
            return session.hasSavedPIN ? "Reconnecting to \(session.playerName)…" : "Connecting to \(session.playerName)…"
        case .disconnected:
            return session.hasSavedPIN ? "Reconnecting to \(session.playerName)…" : "Not connected to \(session.playerName)"
        case .failed:
            return "Can't reach \(session.playerName)"
        }
    }
}
