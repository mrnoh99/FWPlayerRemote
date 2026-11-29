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
    /// Whether the now-playing details section is expanded.
    @State private var detailsExpanded = false
    @State private var showingLyrics = false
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
            .padding(.bottom, Self.floatingPanelInset)
            .overlay(alignment: .bottom) {
                floatingPanelBar
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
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

    @ViewBuilder
    private var nowPlayingScreen: some View {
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
            nowPlayingTab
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

            if session.status != .connected {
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

    /// Rebuilds a queueable track from a queue entry, if it carries its origin.
    private func queueTrack(from track: RemoteTrack) -> RemoteQueueTrack? {
        guard let sourceID = track.sourceID, let path = track.path else { return nil }
        return RemoteQueueTrack(sourceID: sourceID, path: path, title: track.title)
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

    private var nowPlayingTab: some View {
        VStack(spacing: 8) {
            nowPlaying
            nowPlayingDetails
            queue
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            progressBar
            transportControls
            volumeControl
        }
        .padding()
        .sheet(isPresented: $showingLyrics) {
            LyricsSheet(session: session)
        }
    }

    private var currentLyrics: String? {
        guard let lyrics = session.currentCatalogInfo?.lyrics,
              !lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return lyrics
    }

    /// Dimmed until the player has sent lyrics for the current track (they arrive
    /// a moment after it starts, with the other details).
    private var lyricsButton: some View {
        Button {
            Haptics.tap()
            showingLyrics = true
        } label: {
            Image(systemName: "quote.bubble")
                .font(.title3)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(currentLyrics == nil)
        .accessibilityLabel(currentLyrics == nil ? "No lyrics for this track" : "Lyrics")
    }

    private var volumeControl: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { session.volume },
                    set: { session.setVolume($0) }
                ),
                in: 0...1,
                step: 0.02,
                onEditingChanged: { editing in session.isAdjustingVolume = editing }
            )
            .tint(.accentColor)
            Image(systemName: "speaker.wave.3.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Details (expand/collapse)

    @ViewBuilder
    private var nowPlayingDetails: some View {
        let info = session.currentCatalogInfo
        let hasFields = info.map(Self.hasDetails) ?? false
        if session.currentArtwork != nil || hasFields {
            DisclosureGroup(isExpanded: $detailsExpanded) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let cover = session.currentArtwork {
                            Image(uiImage: cover)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity)
                                .frame(maxHeight: 200)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        if let info {
                            detailRow("Album", info.albumTitle)
                            detailRow("Artist", info.artistName)
                            detailRow("Genre", info.genre)
                            detailRow("Released", info.releaseDate ?? info.year)
                            detailRow("Tracks", info.trackCount.map { String($0) })
                            detailRow("Label", info.recordLabel)
                            detailRow("Rating", info.contentRating)
                            detailRow("Copyright", info.copyright)
                            detailParagraph("About", info.editorialNotes)
                            detailParagraph("Lyrics", info.lyrics)

                            Label("via \(info.source ?? "file tags")",
                                  systemImage: (info.source ?? "file tags") == "file tags" ? "doc.text" : "music.note")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                }
                .frame(maxHeight: 320)
            } label: {
                Label("Details", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(.secondary)
            .onChange(of: detailsExpanded) { _, _ in Haptics.selection() }
        }
    }

    private static func hasDetails(_ info: RemoteCatalogInfo) -> Bool {
        info.albumTitle != nil || info.artistName != nil || info.genre != nil
            || info.releaseDate != nil || info.year != nil || info.trackCount != nil
            || info.recordLabel != nil || info.contentRating != nil
            || info.editorialNotes != nil || info.copyright != nil || info.lyrics != nil
    }

    @ViewBuilder
    private func detailRow(_ label: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 78, alignment: .leading)
                Text(value)
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func detailParagraph(_ label: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
            Text("Enter the 4-digit PIN shown on \(session.playerName) under Remote. You only need to do this once.")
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

    // MARK: - Connected content

    private var nowPlaying: some View {
        VStack(spacing: 4) {
            Text(session.currentTrack?.title ?? "Nothing Playing")
                .font(.title3.weight(.semibold))
                .lineLimit(1)

            if let format = session.state?.audioFormat {
                Label(format, systemImage: "waveform")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.tint)
            }

            Text(session.currentTrack?.artistLine ?? " ")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if let albumYear = nowPlayingAlbumYear {
                Text(albumYear)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        // Keeps centred text clear of the lyrics button.
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) {
            if session.currentTrack != nil { lyricsButton }
        }
        .padding(.bottom, 4)
    }

    /// Album title, release year, and genre of the current track, shown small
    /// below the title when known (year/genre may come from the Apple Music
    /// Catalog on the player side).
    private var nowPlayingAlbumYear: String? {
        let parts = [session.currentTrack?.album, session.currentTrack?.year, session.currentTrack?.genre]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var progressBar: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !session.isPlaying)) { timeline in
            let duration = max(session.effectiveDuration, 0.1)
            let current = session.interpolatedTime(at: timeline.date)
            let progress = min(max(0, current / duration), 1)

            VStack(spacing: 4) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)

                HStack {
                    Text(Self.timeString(current))
                    Spacer()
                    Text(Self.timeString(session.effectiveDuration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private var transportControls: some View {
        HStack(spacing: 28) {
            Button { Haptics.tap(); session.toggleShuffle() } label: {
                Image(systemName: "shuffle")
                    .font(.title3)
                    .foregroundStyle(session.isShuffled ? Color.accentColor : Color.secondary)
            }
            Button { Haptics.tap(); session.previous() } label: {
                Image(systemName: "backward.fill").font(.title)
            }
            if session.isLoading {
                // Preparing the track — a spinner you can tap to give up (e.g. the music
                // server can't be reached from this network).
                Button { Haptics.tap(); session.cancelLoading() } label: {
                    ZStack {
                        ProgressView().controlSize(.large)
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                    }
                    .frame(width: 64, height: 64)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel loading")
            } else {
                Button { Haptics.impact(); session.togglePlayPause() } label: {
                    Image(systemName: session.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 64))
                }
            }
            Button { Haptics.tap(); session.next() } label: {
                Image(systemName: "forward.fill").font(.title)
            }
            Button { Haptics.tap(); session.cycleRepeat() } label: {
                Image(systemName: session.repeatMode == 2 ? "repeat.1" : "repeat")
                    .font(.title3)
                    .foregroundStyle(session.repeatMode == 0 ? Color.secondary : Color.accentColor)
            }
        }
        .tint(.primary)
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Queue").font(.headline)
            if let state = session.state, !state.queue.isEmpty {
                List {
                    ForEach(Array(state.queue.enumerated()), id: \.offset) { index, track in
                        HStack(spacing: 6) {
                            if let qt = queueTrack(from: track) {
                                FavoriteStarButton(session: session, track: qt)
                            }
                            Button {
                                Haptics.tap()
                                session.play(index: index)
                            } label: {
                                HStack(spacing: 6) {
                                    Group {
                                        if index == state.currentIndex {
                                            Image(systemName: session.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                                                .foregroundStyle(.tint)
                                        } else {
                                            Text("\(index + 1)")
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .font(.caption)
                                    .frame(width: 20, alignment: .center)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(track.title)
                                            .font(.subheadline)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        if let line = track.artistLine {
                                            Text(line)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .contentShape(Rectangle())
                            }
                            .tint(.primary)

                            Menu {
                                if track.sourceID != nil {
                                    Button {
                                        locate(track)
                                    } label: {
                                        Label("Locate File", systemImage: "folder")
                                    }
                                }
                                if let queueTrack = queueTrack(from: track) {
                                    AddToFavoritesButton(session: session, track: queueTrack)
                                    AddToPlaylistMenu(session: session, track: queueTrack)
                                }
                                Button(role: .destructive) {
                                    session.removeFromQueue(at: index)
                                } label: {
                                    Label("Remove from Queue", systemImage: "trash")
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(index == state.currentIndex
                                           ? Color.accentColor.opacity(0.15) : nil)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                session.removeFromQueue(at: index)
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            } else {
                Text("The queue is empty. Open the Library tab to browse playlists, folders, or SMB shares on the player.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    static func timeString(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0 else { return "0:00" }
        let total = Int(time)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}


/// The current track's lyrics in a sheet. Follows the session, so it shows the new
/// track's lyrics (or says there are none) if playback moves on while it's open.
private struct LyricsSheet: View {
    @ObservedObject var session: RemoteSession
    @Environment(\.dismiss) private var dismiss

    private var lyrics: String? {
        guard let text = session.currentCatalogInfo?.lyrics,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    var body: some View {
        NavigationStack {
            Group {
                if let lines = session.currentCatalogInfo?.syncedLyrics, !lines.isEmpty {
                    // Follows the player's clock between state updates, like the progress bar.
                    TimelineView(.animation(minimumInterval: 0.25, paused: !session.isPlaying)) { timeline in
                        SyncedLyricsList(lines: lines, time: session.interpolatedTime(at: timeline.date)) { time in
                            Haptics.tap()
                            session.seek(to: time)
                        }
                    }
                } else if let lyrics {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let artist = session.currentTrack?.artistLine {
                                Text(artist)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Text(lyrics)
                                .font(.body)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                } else {
                    ContentUnavailableView("No Lyrics", systemImage: "quote.bubble",
                                           description: Text("The player has no lyrics for this track."))
                }
            }
            .navigationTitle(session.currentTrack?.title ?? "Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Lyrics that follow playback: the line being sung is highlighted and kept in view,
/// and tapping a line plays from there.
private struct SyncedLyricsList: View {
    let lines: [RemoteLyricLine]
    let time: TimeInterval
    let onSeek: (TimeInterval) -> Void

    var body: some View {
        let current = lines.lineIndex(at: time)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(index == current ? .title3.weight(.semibold) : .title3)
                            .foregroundStyle(index == current ? Color.primary : Color.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { onSeek(line.time) }
                            .id(index)
                    }
                }
                .padding()
            }
            .onChange(of: current) { _, new in
                guard let new else { return }
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(new, anchor: .center) }
            }
            .onAppear {
                if let current { proxy.scrollTo(current, anchor: .center) }
            }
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
