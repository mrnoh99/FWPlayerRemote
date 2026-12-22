import SwiftUI
import UIKit

/// The Now Playing tab: a large cover on a backdrop tinted by it, the transport, and buttons for
/// lyrics, the file's folder, details and the queue. On a wide screen (iPad) lyrics and the queue
/// open beside the player instead of in a sheet.
struct NowPlayingScreen: View {
    @ObservedObject var session: RemoteSession
    /// Reveals a track's file in the Library tab.
    let onLocate: (RemoteTrack) -> Void

    private enum Panel { case lyrics, queue }
    @State private var panel: Panel? = .queue
    @State private var showingLyrics = false
    @State private var showingDetails = false
    @State private var showingQueue = false
    @State private var lastVolumeSend = Date.distantPast

    /// Commands go nowhere while the link is down; the screen stays but the controls dim.
    private var linked: Bool { session.status == .connected }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > 560, geo.size.height < 430 {
                shortLayout(geo.size)
            } else if geo.size.width > 740, geo.size.width > geo.size.height {
                wideLayout(geo.size)
            } else {
                tallLayout(geo.size)
            }
        }
        .foregroundStyle(.white)
        .sheet(isPresented: $showingLyrics) { LyricsSheet(session: session) }
        .sheet(isPresented: $showingDetails) { TrackDetailsSheet(session: session) }
        .sheet(isPresented: $showingQueue) { queueSheet }
    }

    // MARK: Layouts

    /// iPhone and iPad portrait: everything in one column.
    private func tallLayout(_ size: CGSize) -> some View {
        let compact = size.height < 580
        // The controls under the cover take about this much; the cover gets the rest.
        let art = min(size.width - 56, max(130, size.height - (compact ? 308 : 372)), 460)
        return VStack(spacing: compact ? 8 : 16) {
            Spacer(minLength: 0)
            PlayerCover(image: session.currentArtwork, size: art, isPlaying: session.isPlaying, isLoading: session.isLoading)
            titleRow
            progress
            transport(playSize: compact ? 42 : 52, sideSize: compact ? 26 : 32)
            volume
            if !compact { nextUp }
            actions(beside: false)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// iPad landscape: the player on the left, lyrics or the queue on the right.
    private func wideLayout(_ size: CGSize) -> some View {
        let column = panel == nil ? min(size.width - 96, 540) : min(size.width * 0.42, 500)
        let art = min(column, max(150, size.height - 340))
        return HStack(spacing: 36) {
            VStack(spacing: 14) {
                Spacer(minLength: 0)
                PlayerCover(image: session.currentArtwork, size: art, isPlaying: session.isPlaying, isLoading: session.isLoading)
                titleRow
                progress
                transport(playSize: 50, sideSize: 32)
                volume
                actions(beside: true)
                Spacer(minLength: 0)
            }
            .frame(width: column)

            if let panel {
                Group {
                    switch panel {
                    case .lyrics: LyricsContent(session: session)
                    case .queue: QueuePanel(session: session, onLocate: onLocate)
                    }
                }
                .frame(maxWidth: 640, maxHeight: .infinity)
                .background(Color.black.opacity(0.28))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.25), value: panel)
    }

    /// iPhone landscape: the cover beside the controls, without the volume bar.
    private func shortLayout(_ size: CGSize) -> some View {
        HStack(spacing: 28) {
            PlayerCover(image: session.currentArtwork, size: max(100, min(size.height - 24, size.width * 0.36)),
                        isPlaying: session.isPlaying, isLoading: session.isLoading)
            VStack(spacing: 4) {
                titleRow
                progress
                transport(playSize: 38, sideSize: 26)
                if size.height > 250 { actions(beside: false) }
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Pieces

    private var titleRow: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                titleText
                    .font(.title3.bold())
                    .lineLimit(1)
                if let line = session.currentTrack?.artistLine ?? session.currentTrack?.album {
                    Text(line)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                if let format = session.state?.audioFormat, session.currentTrack != nil {
                    Text(format)
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.16)))
                }
            }
            Spacer(minLength: 0)
            if let track = session.currentTrack {
                if let file = queueTrack(track) {
                    let loved = session.isFavorite(file)
                    Button { Haptics.tap(); session.toggleFavorite(file) } label: {
                        PlayerRoundIcon(systemImage: loved ? "star.fill" : "star", color: loved ? .yellow : .white)
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel(loved ? "Remove from Favorites" : "Add to Favorites")
                }
                Menu {
                    if let file = queueTrack(track) {
                        AddToPlaylistMenu(session: session, track: file)
                    }
                    if track.sourceID != nil {
                        Button { onLocate(track) } label: { Label("Locate File", systemImage: "folder") }
                    }
                    Button { showingDetails = true } label: { Label("Details", systemImage: "info.circle") }
                } label: {
                    PlayerRoundIcon(systemImage: "ellipsis")
                }
                .accessibilityLabel("More")
            }
        }
        .disabled(!linked)
    }

    /// A track's title is shown as is; only the placeholder is translated.
    private var titleText: Text {
        if let track = session.currentTrack { return Text(verbatim: track.title) }
        return Text("Nothing Playing")
    }

    private var progress: some View {
        TimelineView(.animation(minimumInterval: 0.5, paused: !session.isPlaying)) { timeline in
            PositionBar(time: session.interpolatedTime(at: timeline.date),
                        duration: session.effectiveDuration,
                        isEnabled: linked) { session.seek(to: $0) }
        }
    }

    private func transport(playSize: CGFloat, sideSize: CGFloat) -> some View {
        HStack(spacing: 0) {
            Button { Haptics.tap(); session.toggleShuffle() } label: {
                modeIcon("shuffle", isOn: session.isShuffled)
            }
            .accessibilityLabel("Shuffle")
            .accessibilityAddTraits(session.isShuffled ? .isSelected : [])
            Spacer(minLength: 0)
            Button { Haptics.tap(); session.previous() } label: { transportIcon("backward.fill", size: sideSize) }
                .accessibilityLabel("Previous Track")
            Spacer(minLength: 0)
            if session.isLoading {
                // Preparing the track — a spinner you can tap to give up (e.g. the music
                // server can't be reached from this network).
                Button { Haptics.tap(); session.cancelLoading() } label: {
                    ZStack {
                        ProgressView().controlSize(.large).tint(.white)
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                    }
                    .frame(width: 64, height: 60)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Cancel loading")
            } else {
                Button { Haptics.impact(); session.togglePlayPause() } label: {
                    transportIcon(session.isPlaying ? "pause.fill" : "play.fill", size: playSize)
                }
                .accessibilityLabel(session.isPlaying ? "Pause" : "Play")
            }
            Spacer(minLength: 0)
            Button { Haptics.tap(); session.next() } label: { transportIcon("forward.fill", size: sideSize) }
                .accessibilityLabel("Next Track")
            Spacer(minLength: 0)
            Button { Haptics.tap(); session.cycleRepeat() } label: {
                modeIcon(session.repeatMode == 2 ? "repeat.1" : "repeat", isOn: session.repeatMode != 0)
            }
            .accessibilityLabel("Repeat")
            .accessibilityAddTraits(session.repeatMode != 0 ? .isSelected : [])
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!linked)
        .opacity(linked ? 1 : 0.4)
    }

    private func transportIcon(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 64, height: 60)
            .contentShape(Rectangle())
    }

    private func modeIcon(_ name: String, isOn: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white.opacity(isOn ? 1 : 0.5))
            .frame(width: 36, height: 36)
            .background { if isOn { Circle().fill(Color.white.opacity(0.2)) } }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var volume: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
            SlimBar(fraction: session.volume, label: "Volume", isEnabled: linked) { value in
                session.isAdjustingVolume = true
                // Often enough for the sound to follow the finger without flooding the link.
                guard Date().timeIntervalSince(lastVolumeSend) >= 0.06 else { return }
                lastVolumeSend = Date()
                session.setVolume(value)
            } onRelease: { value in
                session.setVolume(value)
                session.isAdjustingVolume = false
            }
            Image(systemName: "speaker.wave.3.fill")
        }
        .font(.footnote)
        .foregroundStyle(.white.opacity(0.5))
        .opacity(linked ? 1 : 0.4)
    }

    /// The track after this one; tap for the queue.
    @ViewBuilder
    private var nextUp: some View {
        if let state = session.state, let index = state.currentIndex, state.queue.indices.contains(index + 1) {
            Button { Haptics.tap(); showingQueue = true } label: {
                HStack(spacing: 6) {
                    Text("Next").fontWeight(.semibold).foregroundStyle(.white.opacity(0.5))
                    Text(verbatim: state.queue[index + 1].title).foregroundStyle(.white.opacity(0.8))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up").foregroundStyle(.white.opacity(0.4))
                }
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(PressScaleStyle())
        }
    }

    /// `beside`: lyrics and queue toggle the panel next to the player instead of opening a sheet.
    private func actions(beside: Bool) -> some View {
        let track = session.currentTrack
        return HStack(spacing: 4) {
            Button {
                Haptics.tap()
                if beside { panel = panel == .lyrics ? nil : .lyrics } else { showingLyrics = true }
            } label: {
                PlayerActionLabel(title: "Lyrics", systemImage: "quote.bubble", isOn: beside && panel == .lyrics)
            }
            .disabled(track == nil)
            Button { Haptics.tap(); if let track { onLocate(track) } } label: {
                PlayerActionLabel(title: "Folder", systemImage: "folder")
            }
            .disabled(track?.sourceID == nil)
            Button { Haptics.tap(); showingDetails = true } label: {
                PlayerActionLabel(title: "Details", systemImage: "info.circle")
            }
            .disabled(track == nil)
            Button {
                Haptics.tap()
                if beside { panel = panel == .queue ? nil : .queue } else { showingQueue = true }
            } label: {
                PlayerActionLabel(title: "Queue", systemImage: "list.bullet", isOn: beside && panel == .queue)
            }
        }
        .buttonStyle(PressScaleStyle())
    }

    private var queueSheet: some View {
        NavigationStack {
            QueueBrowseView(session: session, onLocate: { track in
                showingQueue = false
                onLocate(track)
            })
            .safeAreaInset(edge: .bottom) {
                Button { showingQueue = false } label: {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func queueTrack(_ track: RemoteTrack) -> RemoteQueueTrack? {
        guard let sourceID = track.sourceID, let path = track.path else { return nil }
        return RemoteQueueTrack(sourceID: sourceID, path: path, title: track.title)
    }
}

/// The position bar with elapsed and remaining time. While dragging, the times follow the finger.
struct PositionBar: View {
    let time: TimeInterval
    let duration: TimeInterval
    var isEnabled = true
    let onSeek: (TimeInterval) -> Void

    @State private var dragged: Double?

    var body: some View {
        let known = duration.isFinite && duration > 0
        let shown = dragged.map { $0 * duration } ?? time
        VStack(spacing: 2) {
            SlimBar(fraction: known ? time / duration : 0, label: "Position", isEnabled: isEnabled && known) { value in
                dragged = value
            } onRelease: { value in
                dragged = nil
                Haptics.tap()
                onSeek(value * duration)
            }
            HStack {
                Text(verbatim: Self.text(shown))
                Spacer()
                Text(verbatim: known ? "-" + Self.text(max(0, duration - shown)) : "--:--")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
        }
    }

    static func text(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0 else { return "0:00" }
        let total = Int(time)
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Queue panel

/// The queue beside the player on a wide screen. Tap to jump to a track.
private struct QueuePanel: View {
    @ObservedObject var session: RemoteSession
    let onLocate: (RemoteTrack) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Queue").font(.headline).padding(.horizontal, 20).padding(.vertical, 14)
            if let state = session.state, !state.queue.isEmpty {
                ScrollViewReader { proxy in
                    List {
                        ForEach(Array(state.queue.enumerated()), id: \.offset) { index, track in
                            row(track, at: index, isCurrent: index == state.currentIndex)
                                .id(index)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .onAppear { scroll(proxy, to: state.currentIndex) }
                    .onChange(of: state.currentIndex) { _, new in
                        withAnimation { scroll(proxy, to: new) }
                    }
                }
            } else {
                Text("The queue is empty. Open the Library tab to browse playlists, folders, or SMB shares on the player.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(20)
                Spacer(minLength: 0)
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to index: Int?) {
        if let index { proxy.scrollTo(index, anchor: .center) }
    }

    private func row(_ track: RemoteTrack, at index: Int, isCurrent: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap()
                session.play(index: index)
            } label: {
                HStack(spacing: 10) {
                    Group {
                        if isCurrent {
                            Image(systemName: session.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                        } else {
                            Text(verbatim: "\(index + 1)").foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: track.title)
                            .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                        if let line = track.artistLine {
                            Text(verbatim: line).font(.caption).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                if track.sourceID != nil {
                    Button { onLocate(track) } label: { Label("Locate File", systemImage: "folder") }
                }
                if let sourceID = track.sourceID, let path = track.path {
                    let file = RemoteQueueTrack(sourceID: sourceID, path: path, title: track.title)
                    AddToFavoritesButton(session: session, track: file)
                    AddToPlaylistMenu(session: session, track: file)
                }
                Button(role: .destructive) { session.removeFromQueue(at: index) } label: {
                    Label("Remove from Queue", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 36, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
        .listRowBackground(isCurrent ? Color.white.opacity(0.14) : Color.clear)
        .listRowSeparatorTint(.white.opacity(0.12))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { session.removeFromQueue(at: index) } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }
}

// MARK: - Lyrics

/// The current track's lyrics. Follows the session, so it shows the new track's lyrics (or says
/// there are none) when playback moves on.
private struct LyricsContent: View {
    @ObservedObject var session: RemoteSession

    private var lyrics: String? {
        guard let text = session.currentCatalogInfo?.lyrics,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    var body: some View {
        if let lines = session.currentCatalogInfo?.syncedLyrics, !lines.isEmpty {
            // Follows the player's clock between state updates, like the position bar.
            TimelineView(.animation(minimumInterval: 0.25, paused: !session.isPlaying)) { timeline in
                SyncedLyricsList(lines: lines, time: session.interpolatedTime(at: timeline.date)) { time in
                    Haptics.tap()
                    session.seek(to: time)
                }
            }
            .id(session.currentTrack?.id)
        } else if let lyrics {
            ScrollView {
                Text(verbatim: lyrics)
                    .font(.title3.weight(.medium))
                    .lineSpacing(8)
                    .foregroundStyle(.white.opacity(0.9))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
            }
        } else {
            ContentUnavailableView("No Lyrics", systemImage: "quote.bubble",
                                   description: Text("The player has no lyrics for this track."))
        }
    }
}

private struct LyricsSheet: View {
    @ObservedObject var session: RemoteSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LyricsContent(session: session)
                .navigationTitle(session.currentTrack?.title ?? "")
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

/// Lyrics that follow playback: the line being sung is bright and kept in view, and tapping a
/// line plays from there.
private struct SyncedLyricsList: View {
    let lines: [RemoteLyricLine]
    let time: TimeInterval
    let onSeek: (TimeInterval) -> Void

    var body: some View {
        let current = lines.lineIndex(at: time)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Text(verbatim: line.text.isEmpty ? "♪" : line.text)
                            .font(.title2.bold())
                            .foregroundStyle(.white.opacity(index == current ? 1 : 0.35))
                            .scaleEffect(index == current ? 1 : 0.97, anchor: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { onSeek(line.time) }
                            .id(index)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .animation(.easeOut(duration: 0.25), value: current)
            }
            .scrollIndicators(.hidden)
            .onChange(of: current) { _, new in
                guard let new else { return }
                withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(new, anchor: .center) }
            }
            .onAppear {
                if let current { proxy.scrollTo(current, anchor: .center) }
            }
        }
    }
}

// MARK: - Details

/// Everything known about the current track.
private struct TrackDetailsSheet: View {
    @ObservedObject var session: RemoteSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let track = session.currentTrack
        let info = session.currentCatalogInfo
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        CoverThumbnail(image: session.currentArtwork, size: 84)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: track?.title ?? "").font(.headline)
                            if let line = track?.artistLine {
                                Text(verbatim: line).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    row("Album", info?.albumTitle ?? track?.album)
                    row("Artist", info?.artistName ?? track?.artist)
                    row("Composer", track?.composer)
                    row("Work", track?.work)
                    row("Genre", info?.genre ?? track?.genre)
                    row("Released", info?.releaseDate ?? info?.year ?? track?.year)
                    row("Tracks", info?.trackCount.map { String($0) })
                    row("Label", info?.recordLabel)
                    row("Rating", info?.contentRating)
                    row("Format", session.state?.audioFormat)
                    row("File", track?.path.map { ($0 as NSString).lastPathComponent })
                    row("Copyright", info?.copyright)
                } footer: {
                    if let info {
                        Text("via \(info.source ?? "file tags")")
                    }
                }
                if let notes = info?.editorialNotes, !notes.isEmpty {
                    Section("About") {
                        Text(verbatim: notes).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Details")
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

    @ViewBuilder
    private func row(_ label: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent {
                Text(verbatim: value).multilineTextAlignment(.trailing).textSelection(.enabled)
            } label: {
                Text(label)
            }
            .font(.subheadline)
        }
    }
}

// MARK: - Mini player

/// A small cover, or a note while there is none.
struct CoverThumbnail: View {
    let image: UIImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.18))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// What's playing, above the tab panel while browsing the library. Tap for Now Playing.
struct MiniPlayerBar: View {
    @ObservedObject var session: RemoteSession
    let onOpen: () -> Void

    static let height: CGFloat = 56

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    CoverThumbnail(image: session.currentArtwork, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: session.currentTrack?.title ?? "")
                            .font(.subheadline.weight(.semibold))
                        if let line = session.currentTrack?.artistLine {
                            Text(verbatim: line).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityHint("Now Playing")

            if session.isLoading {
                ProgressView().frame(width: 40, height: 40)
            } else {
                Button { Haptics.impact(); session.togglePlayPause() } label: {
                    Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(session.isPlaying ? "Pause" : "Play")
            }
            Button { Haptics.tap(); session.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.body)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Next Track")
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .bottom) { progress }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
        .frame(maxWidth: 560)
        .disabled(session.status != .connected)
    }

    private var progress: some View {
        TimelineView(.animation(minimumInterval: 1, paused: !session.isPlaying)) { timeline in
            let duration = session.effectiveDuration
            let fraction = duration > 0 ? session.interpolatedTime(at: timeline.date) / duration : 0
            GeometryReader { geo in
                Capsule().fill(Color.primary.opacity(0.7))
                    .frame(width: geo.size.width * CGFloat(min(max(fraction, 0), 1)))
            }
            .frame(height: 2)
        }
        .padding(.horizontal, 16)
        .accessibilityHidden(true)
    }
}
