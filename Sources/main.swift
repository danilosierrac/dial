// Dial — a small menu bar player for NTS Radio.
// Unofficial. Uses NTS's public API and stream endpoints.

import SwiftUI
import AppKit
import AVFoundation
import MediaPlayer
import ServiceManagement

// MARK: - API models

struct LiveResponse: Decodable { let results: [Channel] }

struct Channel: Decodable {
    let channel_name: String
    let now: Broadcast
    let next: Broadcast?
}

struct Broadcast: Decodable {
    let broadcast_title: String
    let start_timestamp: String
    let end_timestamp: String
    let embeds: Embeds?

    var title: String { (embeds?.details?.name ?? broadcast_title).htmlDecoded.trimmed }
    var start: Date? { ISO8601DateFormatter().date(from: start_timestamp) }
    var end: Date? { ISO8601DateFormatter().date(from: end_timestamp) }
    var details: Details? { embeds?.details }
}

struct Embeds: Decodable { let details: Details? }

struct Details: Decodable {
    let name: String?
    let description: String?
    let location_long: String?
    let genres: [Tag]?
    let media: Media?
}

struct Tag: Decodable { let value: String }

struct Media: Decodable {
    let picture_medium_large: String?
    let picture_medium: String?
    let picture_small: String?
}

struct MixtapesResponse: Decodable { let results: [Mixtape] }

struct Mixtape: Decodable, Identifiable {
    let mixtape_alias: String
    let title: String
    let subtitle: String?
    let description: String?
    let audio_stream_endpoint: String
    let media: Media?
    var id: String { mixtape_alias }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// NTS titles arrive with HTML entities (&amp;, &#039;). Decode the common ones.
    var htmlDecoded: String {
        guard contains("&") else { return self }
        var s = self
        let named = ["&amp;": "&", "&quot;": "\"", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        for (k, v) in named { s = s.replacingOccurrences(of: k, with: v) }
        while let r = s.range(of: "&#[0-9]+;", options: .regularExpression) {
            let num = s[r].dropFirst(2).dropLast()
            let ch = UInt32(num).flatMap(Unicode.Scalar.init).map(String.init) ?? ""
            s.replaceSubrange(r, with: ch)
        }
        return s
    }
}

// MARK: - Radio

enum Source: Equatable {
    case live(Int)          // 1 or 2
    case mixtape(String)    // alias
}

@MainActor
final class Radio: ObservableObject {
    static let shared = Radio()
    @Published var channels: [Channel] = []
    @Published var mixtapes: [Mixtape] = []
    @Published var playing: Source?
    @Published var isBuffering = false
    @Published var loadError = false
    @Published var volume: Float {
        didSet {
            player.volume = volume
            UserDefaults.standard.set(volume, forKey: "volume")
        }
    }

    private let player = AVPlayer()
    private var statusObservation: NSKeyValueObservation?
    private var refreshTimer: Timer?
    private var artworkURL: String?

    init() {
        let saved = UserDefaults.standard.object(forKey: "volume") as? Float
        volume = saved ?? 0.8
        player.volume = volume
        player.automaticallyWaitsToMinimizeStalling = true

        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let waiting = p.timeControlStatus == .waitingToPlayAtSpecifiedRate
            if CommandLine.arguments.contains("--preview") { FileHandle.standardError.write("status \(p.timeControlStatus.rawValue)\n".data(using: .utf8)!) }
            Task { @MainActor in self?.isBuffering = waiting }
        }

        setupRemoteCommands()
        Task { await refreshAll() }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { await self?.refreshLive() }
        }
    }

    // Network

    func refreshAll() async {
        async let a: () = refreshLive()
        async let b: () = refreshMixtapes()
        _ = await (a, b)
    }

    func refreshLive() async {
        do {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "https://www.nts.live/api/v2/live")!)
            let decoded = try JSONDecoder().decode(LiveResponse.self, from: data)
            channels = decoded.results
            loadError = false
            updateNowPlaying()
        } catch {
            loadError = channels.isEmpty
        }
    }

    func refreshMixtapes() async {
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "https://www.nts.live/api/v2/mixtapes")!),
              let decoded = try? JSONDecoder().decode(MixtapesResponse.self, from: data) else { return }
        mixtapes = decoded.results
    }

    // Playback

    func streamURL(for source: Source) -> URL? {
        switch source {
        case .live(let n):
            return URL(string: n == 1 ? "https://stream-relay-geo.ntslive.net/stream"
                                      : "https://stream-relay-geo.ntslive.net/stream2")
        case .mixtape(let alias):
            return mixtapes.first { $0.mixtape_alias == alias }.flatMap { URL(string: $0.audio_stream_endpoint) }
        }
    }

    func toggle(_ source: Source) {
        if playing == source { stop() } else { play(source) }
    }

    func play(_ source: Source) {
        guard let url = streamURL(for: source) else { return }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        player.play()
        playing = source
        focus = source
        updateNowPlaying()
    }

    /// Radio is live: "pause" drops the stream so resuming lands on the live edge.
    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        playing = nil
        isBuffering = false
        updateNowPlaying()
    }

    @Published var focus: Source = .live(1)

    func togglePlayPause() {
        if playing != nil { stop() } else { play(focus) }
    }

    // Display helpers

    func channel(_ n: Int) -> Channel? {
        channels.first { $0.channel_name == String(n) }
    }

    var nowPlayingTitle: String? {
        switch playing {
        case .live(let n): return channel(n)?.now.title
        case .mixtape(let a): return mixtapes.first { $0.mixtape_alias == a }?.title
        case nil: return nil
        }
    }

    // System Now Playing + media keys

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }; return .success
        }
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.playing == nil { self?.togglePlayPause() } }; return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.stop() }; return .success
        }
        c.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.stop() }; return .success
        }
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let playing else {
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [MPNowPlayingInfoPropertyIsLiveStream: true]
        var art: String?
        switch playing {
        case .live(let n):
            info[MPMediaItemPropertyTitle] = channel(n)?.now.title ?? "NTS \(n)"
            info[MPMediaItemPropertyArtist] = "NTS \(n) — Live"
            art = channel(n)?.now.details?.media?.picture_medium
        case .mixtape(let a):
            let m = mixtapes.first { $0.mixtape_alias == a }
            info[MPMediaItemPropertyTitle] = m?.title ?? "Mixtape"
            info[MPMediaItemPropertyArtist] = "NTS Infinite Mixtapes"
            art = m?.media?.picture_medium
        }
        if let existing = center.nowPlayingInfo?[MPMediaItemPropertyArtwork], art == artworkURL {
            info[MPMediaItemPropertyArtwork] = existing
        }
        center.nowPlayingInfo = info
        center.playbackState = .playing

        if let art, art != artworkURL, let url = URL(string: art) {
            artworkURL = art
            Task {
                guard let (data, _) = try? await URLSession.shared.data(from: url),
                      let image = NSImage(data: data) else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                var updated = center.nowPlayingInfo ?? [:]
                updated[MPMediaItemPropertyArtwork] = artwork
                center.nowPlayingInfo = updated
            }
        }
    }
}

// MARK: - Look

/// Two quiet palettes; the panel follows the Mac's appearance.
struct Palette {
    let bg, row, rowHover, rowOn, text, dim, faint: Color

    static let dark = Palette(
        bg: Color(white: 0.07), row: Color(white: 0.115), rowHover: Color(white: 0.145), rowOn: Color(white: 0.17),
        text: Color(white: 0.93), dim: Color(white: 0.52), faint: Color(white: 0.34))
    static let light = Palette(
        bg: Color(white: 0.95), row: .white, rowHover: Color(white: 0.975), rowOn: .white,
        text: Color(white: 0.07), dim: Color(white: 0.50), faint: Color(white: 0.72))
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.dark }
extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// Three tiny bars. The only moving thing in the app.
struct Bars: View {
    var active: Bool
    var color: Color
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 10, paused: !active)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<3, id: \.self) { i in
                    let h = active ? 0.3 + 0.7 * abs(sin(t * (2.4 + Double(i) * 0.8) + Double(i) * 1.3)) : 0.3
                    Rectangle().fill(color).frame(width: 2, height: 9 * h)
                }
            }
            .frame(width: 9, height: 9, alignment: .bottom)
        }
    }
}

// MARK: - Row

struct Row<Trailing: View>: View {
    @Environment(\.palette) private var p
    let title: String
    let subtitle: String
    var on = false
    var progress: Double? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder var trailing: () -> Trailing
    @State private var hover = false

    var body: some View {
        let content = HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .foregroundStyle(p.dim)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            trailing()
                .foregroundStyle(on ? p.text : p.dim)
                .padding(.top, 1)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(on ? p.rowOn : (hover && action != nil ? p.rowHover : p.row))
        .overlay(alignment: .bottomLeading) {
            if let progress {
                GeometryReader { g in
                    Rectangle().fill(on ? p.text : p.faint)
                        .frame(width: g.size.width * progress, height: 1)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hover = $0 }

        if let action {
            Button(action: action) { content }.buttonStyle(.plain)
        } else {
            content
        }
    }
}

// MARK: - Panel

struct Panel: View {
    @EnvironmentObject var radio: Radio
    @Environment(\.colorScheme) private var scheme
    @AppStorage("mixtapesOpen") private var mixtapesOpen = false
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    private var p: Palette { scheme == .dark ? .dark : .light }

    var body: some View {
        VStack(spacing: 4) {
            ForEach([1, 2], id: \.self) { n in liveRow(n) }

            Spacer().frame(height: 10)

            Row(title: "Infinite Mixtapes",
                subtitle: "",
                action: { withAnimation(.easeOut(duration: 0.2)) { mixtapesOpen.toggle() } }) {
                Image(systemName: mixtapesOpen ? "minus" : "plus")
                    .font(.system(size: 11, weight: .light))
            }

            if mixtapesOpen {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(radio.mixtapes) { mixRow($0) }
                    }
                }
                .frame(height: min(CGFloat(radio.mixtapes.count) * 51, 306))
                .transition(.opacity)
            }

            if radio.loadError {
                Text("Can't reach NTS right now")
                    .font(.system(size: 11))
                    .foregroundStyle(p.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
            }
        }
        .padding(10)
        .frame(width: 300)
        .background(p.bg)
        .contentShape(Rectangle())
        .contextMenu { menuItems }          // right-click anywhere on the panel
        .background { shortcuts }           // ⌘R refresh, ⌘Q quit
        .environment(\.palette, p)
        .task { await radio.refreshLive() }
    }

    private func liveRow(_ n: Int) -> some View {
        let c = radio.channel(n)
        let on = radio.playing == .live(n)
        var sub: [String] = []
        if let loc = c?.now.details?.location_long, !loc.isEmpty { sub.append(loc) }
        if let s = c?.now.start, let e = c?.now.end {
            sub.append("\(s.formatted(date: .omitted, time: .shortened))–\(e.formatted(date: .omitted, time: .shortened))")
        }
        return TimelineView(.periodic(from: .now, by: 30)) { ctx in
            Row(title: c?.now.title ?? "Channel \(n)",
                subtitle: sub.isEmpty ? "Live" : sub.joined(separator: ", "),
                on: on,
                progress: progress(c?.now, at: ctx.date),
                action: { radio.toggle(.live(n)) }) {
                if on { Bars(active: !radio.isBuffering, color: p.text) }
                else { Text("\(n)").monospacedDigit() }
            }
            .help(c?.next.map { "Next: \($0.title)" } ?? "")
        }
    }

    private func mixRow(_ m: Mixtape) -> some View {
        let on = radio.playing == .mixtape(m.mixtape_alias)
        return Row(title: m.title,
                   subtitle: (m.subtitle ?? "").htmlDecoded.trimmed,
                   on: on,
                   action: { radio.toggle(.mixtape(m.mixtape_alias)) }) {
            if on { Bars(active: !radio.isBuffering, color: p.text) }
            else { Text("∞") }
        }
    }

    private func progress(_ b: Broadcast?, at now: Date) -> Double? {
        guard let s = b?.start, let e = b?.end, e > s else { return nil }
        return min(max(now.timeIntervalSince(s) / e.timeIntervalSince(s), 0), 1)
    }

    /// What used to live behind the header's "⋯" button.
    @ViewBuilder private var menuItems: some View {
        Button("Open nts.live") { NSWorkspace.shared.open(URL(string: "https://www.nts.live")!) }
        Button("Refresh") { Task { await radio.refreshAll() } }
        Divider()
        Toggle("Open at Login", isOn: Binding(
            get: { openAtLogin },
            set: { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {}
                openAtLogin = SMAppService.mainApp.status == .enabled
            }))
        Divider()
        Button("Quit Dial") { NSApp.terminate(nil) }
    }

    /// Invisible buttons that carry keyboard shortcuts while the panel is open.
    private var shortcuts: some View {
        ZStack {
            Button("") { Task { await radio.refreshAll() } }.keyboardShortcut("r")
            Button("") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

// MARK: - App

/// Menu bar icon: the logo file bundled as Resources/nts-logo.svg, drawn as a template
/// so it tints with the menu bar. Falls back to "NTS" in system type if the file is absent.
let menuBarIcon: NSImage = {
    if let url = Bundle.main.url(forResource: "nts-logo", withExtension: "svg"),
       let svg = NSImage(contentsOf: url) {
        svg.size = NSSize(width: 16, height: 16)
        svg.isTemplate = true
        return svg
    }
    let font = NSFont.systemFont(ofSize: 13, weight: .black)
    let str = NSAttributedString(string: "NTS", attributes: [.font: font, .foregroundColor: NSColor.black, .kern: 0.3])
    let size = str.size()
    let img = NSImage(size: NSSize(width: ceil(size.width), height: 16), flipped: false) { rect in
        str.draw(at: NSPoint(x: 0, y: (rect.height - size.height) / 2))
        return true
    }
    img.isTemplate = true
    return img
}()

/// `Dial --preview [--play 1|2]` opens the panel as a normal window (for screenshots/testing).
final class PreviewDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    func applicationDidFinishLaunching(_ note: Notification) {
        let args = CommandLine.arguments
        guard args.contains("--preview") else { return }
        MainActor.assumeIsolated {
            NSApp.setActivationPolicy(.regular)
            let radio = Radio.shared
            let host = NSHostingView(rootView: Panel().environmentObject(radio))
            let w = NSWindow(contentRect: .init(x: 200, y: 200, width: 300, height: 560),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Dial preview"
            w.contentView = host
            w.makeKeyAndOrderFront(nil)
            window = w
            if let i = args.firstIndex(of: "--play"), i + 1 < args.count, let n = Int(args[i + 1]) {
                Task { try? await Task.sleep(for: .seconds(2)); radio.play(.live(n)) }
            }
        }
    }
}

@main
struct DialApp: App {
    @NSApplicationDelegateAdaptor(PreviewDelegate.self) var delegate
    @StateObject private var radio = Radio.shared

    var body: some Scene {
        MenuBarExtra {
            Panel().environmentObject(radio)
        } label: {
            Image(nsImage: menuBarIcon)
        }
        .menuBarExtraStyle(.window)
    }
}
