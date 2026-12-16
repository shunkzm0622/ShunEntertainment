import SwiftUI
import UIKit
import AVKit
import KSPlayer
import WebKit


private enum ShunTheme {
    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xff) / 255,
                           green: CGFloat((hex >> 8) & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }

    static let ink = adaptive(light: 0x13254a, dark: 0xedf3ff)
    static let blue = adaptive(light: 0x1554eb, dark: 0x9bc4ff)
    static let muted = adaptive(light: 0x526884, dark: 0xafc0dc)
    static let soft = adaptive(light: 0xe5efff, dark: 0x233957)
    static let glass = adaptive(light: 0xffffff, dark: 0x172339)
    static let outline = adaptive(light: 0xffffff, dark: 0x354964)
    static let canvas = adaptive(light: 0xeef6ff, dark: 0x091224)
    static let blueGlow = adaptive(light: 0xd0e3ff, dark: 0x1e385f)
    static let purpleGlow = adaptive(light: 0xebdfff, dark: 0x30294c)
    static let warmGlow = adaptive(light: 0xffe2ce, dark: 0x382b39)
    static let primary = LinearGradient(colors: [Color(red: 0.22, green: 0.55, blue: 1), Color(red: 0.08, green: 0.33, blue: 0.92)], startPoint: .topLeading, endPoint: .bottomTrailing)

    static var background: some View {
        ZStack {
            canvas
            RadialGradient(colors: [blueGlow, .clear], center: .topTrailing, startRadius: 0, endRadius: 430)
            RadialGradient(colors: [purpleGlow, .clear], center: .leading, startRadius: 0, endRadius: 430)
            RadialGradient(colors: [warmGlow, .clear], center: .bottomTrailing, startRadius: 0, endRadius: 360)
        }.ignoresSafeArea()
    }
}

struct Station: Decodable, Identifiable {
    struct Server: Decodable { let name: String; let url: String }
    let id: String
    let name: String
    let group: String
    let logo: String?
    let servers: [Server]
}

@main
struct ShunNativeApp: App {
    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }
    var body: some Scene { WindowGroup { Television() } }
}

@MainActor
final class Playback: NSObject, ObservableObject, KSPlayerLayerDelegate {
    @Published var layer: KSPlayerLayer?
    @Published var status = ""
    @Published var station: Station?
    @Published var server = 0
    func tune(_ channel: Station, index: Int = 0) {
        guard channel.servers.indices.contains(index),
              let url = URL(string: channel.servers[index].url) else { return }
        layer?.delegate = nil
        layer?.stop()
        station = channel
        server = index
        status = "Đang kết nối…"
        KSOptions.firstPlayerType = url.pathExtension.lowercased() == "mpd" ? KSMEPlayer.self : KSAVPlayer.self
        KSOptions.secondPlayerType = KSMEPlayer.self
        layer = KSPlayerLayer(url: url, isAutoPlay: true, options: KSOptions(), delegate: self)
    }
    func player(layer: KSPlayerLayer, state: KSPlayerState) {
        guard layer === self.layer else { return }
        if state == .bufferFinished { status = "" }
        if state == .buffering { status = "Đang tải…" }
    }
    func player(layer: KSPlayerLayer, finish error: Error?) {
        guard layer === self.layer else { return }
        status = error?.localizedDescription ?? "Đã kết thúc"
    }
    func player(layer: KSPlayerLayer, currentTime: TimeInterval, totalTime: TimeInterval) {}
    func player(layer: KSPlayerLayer, bufferedCount: Int, consumeTime: TimeInterval) {}
}

struct VideoSurface: UIViewRepresentable {
    let layer: KSPlayerLayer
    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        if let video = layer.player.view {
            host.addSubview(video)
            video.frame = host.bounds
            video.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        return host
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct TrafficCamera: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.load(URLRequest(url: URL(string: "https://shunkzm0622.github.io/Traffic.Camera.HCM/")!))
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct Television: View {
    @Environment(\.openURL) private var openExternalURL

    @ViewBuilder private var auraAction: some View {
        if let station = playback.station,
           station.name.trimmingCharacters(in: .whitespacesAndNewlines)
              .range(of: #"(?i)^(HBO|AXN|Cinemax)(?: Asia(?: Vietnam)?)?(?: \(720p\)| HD)?$"#, options: .regularExpression) != nil,
           let url = URL(string: "https://auraflix.vip/tv-flix") {
            Button {
                playback.layer?.pause()
                openExternalURL(url)
            } label: {
                Label("Mở AuraFlix", systemImage: "arrow.up.right.square")
            }
        }
    }

    @AppStorage("shunEntertainment.appearance.v1") private var darkMode = false
    @StateObject private var playback = Playback()
    @State private var catalog: [Station] = []
    @State private var query = ""
    @State private var group = ""
    @State private var camera = false
    @State private var message = ""
    @State private var latestIPA: URL?
    @State private var latestBuild = 0
    @State private var checking = false
    @State private var showUpdate = false
    private struct NativeRelease: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }
    @MainActor private func checkUpdate(manual: Bool) async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let installed = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
            var page = 1
            var best = installed
            var download: URL?
            while true {
                let url = URL(string: "https://api.github.com/repos/shunkzm0622/ShunEntertainment/releases?per_page=100&page=\(page)")!
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let releases = try JSONDecoder().decode([NativeRelease].self, from: data)
                for release in releases where !release.draft && !release.prerelease && release.tag_name.hasPrefix("ios-native-") {
                    guard let build = Int(release.tag_name.dropFirst("ios-native-".count)), build > best,
                          let asset = release.assets.first(where: { $0.name == "ShunNative-unsigned.ipa" }) else { continue }
                    best = build
                    download = asset.browser_download_url
                }
                if releases.count < 100 { break }
                page += 1
            }
            latestIPA = download
            latestBuild = best
            if manual {
                if download != nil { showUpdate = true }
                else { message = "Bạn đang dùng Shun Native Build \(installed), phiên bản mới nhất." }
            }
        } catch {
            if manual { message = "Chưa kiểm tra được bản mới. \(error.localizedDescription)" }
        }
    }
    @State private var onlyFavorites = false
    @AppStorage("nativeFavorites") private var favoriteData = Data()
    private var favorites: Set<String> { (try? JSONDecoder().decode(Set<String>.self, from: favoriteData)) ?? [] }
    @State private var matches: [Station] = []
    private let footballGroup = "Bóng đá trực tiếp"
    private var displayedCatalog: [Station] {
        if group == footballGroup { return matches }
        let existing = Set(catalog.flatMap { $0.servers.map(\.url) })
        return catalog + matches.filter { !existing.contains($0.servers[0].url) }
    }

    private func updateFootballSchedule() async {
        struct Feeds: Decodable { let football: URL }
        func download(_ url: URL) async throws -> Data {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
        while !Task.isCancelled {
            do {
                let config = URL(string: "https://raw.githubusercontent.com/shunkzm0622/Streamhub/main/feeds.json")!
                let data = try await download(config)
                let feed = try JSONDecoder().decode(Feeds.self, from: data).football
                let playlist = String(decoding: try await download(feed), as: UTF8.self)
                var lines = playlist.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                guard lines.first?.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}")) == "#EXTM3U" else { throw URLError(.cannotParseResponse) }
                lines.removeFirst()
                var items: [Station] = [], seen = Set<String>()
                var title: String?
                var hasURL = false
                for line in lines {
                    if line.hasPrefix("#EXTINF:") {
                        var quoted = false
                        let comma = line.firstIndex { char in
                            if char == "\"" { quoted.toggle() }
                            return char == "," && !quoted
                        }
                        title = comma.map { String(line[line.index(after: $0)...]).trimmingCharacters(in: .whitespaces) }
                    } else if !line.hasPrefix("#") {
                        defer { title = nil }
                        guard let url = URL(string: line, relativeTo: feed)?.absoluteURL,
                              ["http","https"].contains(url.scheme?.lowercased() ?? "") else { continue }
                        hasURL = true
                        guard let name = title, name.contains("⚽"), seen.insert(url.absoluteString).inserted else { continue }
                        items.append(Station(id: "thtt:" + url.absoluteString, name: name, group: footballGroup, logo: nil,
                                             servers: [.init(name: "THTT", url: url.absoluteString)]))
                    }
                }
                guard hasURL || !lines.contains(where: { $0.hasPrefix("#EXTINF:") }) else { throw URLError(.cannotParseResponse) }
                if !Task.isCancelled { matches = items }
            } catch { if Task.isCancelled { return } }
            do { try await Task.sleep(nanoseconds: 300_000_000_000) } catch { return }
        }
    }

    private var visible: [Station] {
        let saved = favorites
        return displayedCatalog.filter { (group.isEmpty || $0.group == group) && (!onlyFavorites || saved.contains($0.id)) && (query.isEmpty || $0.name.localizedStandardContains(query) || $0.group.localizedStandardContains(query)) }
    }
    private func decode(_ data: Data) throws -> [Station] {
        let rows = try JSONDecoder().decode([Station].self, from: data).filter { !$0.servers.isEmpty }
        guard !rows.isEmpty else { throw URLError(.cannotParseResponse) }
        return rows
    }
    private var cache: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("stations.json") }
    @State private var fullscreen = false
    @State private var style = ChannelStyle()
    @AppStorage("nativeChannelStyle.v1") private var cachedStyle = Data()
    @MainActor private func refreshStyle(manual: Bool) async {
        do {
            let url = URL(string:"https://raw.githubusercontent.com/shunkzm0622/Streamhub/ios-native-swiftui/native-ui.json")!
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url:url, cachePolicy:.reloadIgnoringLocalCacheData, timeoutInterval:12))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let updated = try ChannelStyle.read(data)
            cachedStyle = data
            style = updated
            if manual { message = "Đã áp dụng cấu hình giao diện." }
        } catch { if manual { message = "Chưa cập nhật được giao diện. " + error.localizedDescription } }
    }
    private func selectLibrary(group newGroup: String = "", favorites newFavorites: Bool = false) {
        if group != newGroup || onlyFavorites != newFavorites { query = "" }
        group = newGroup
        onlyFavorites = newFavorites
    }

    private func navPill(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
            }.frame(maxWidth: .infinity).frame(height: 53)
             .foregroundStyle(selected ? Color.white : ShunTheme.muted)
             .background {
                if selected { Capsule().fill(ShunTheme.primary) }
                else { Capsule().fill(Color.clear) }
             }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var bottomNavigation: some View {
        HStack(spacing: 4) {
            navPill("TV", icon: "tv", selected: group != footballGroup && !onlyFavorites) { selectLibrary() }
            navPill("Bóng đá", icon: "soccerball", selected: group == footballGroup && !onlyFavorites) { selectLibrary(group: footballGroup) }
            navPill("Yêu thích", icon: "heart", selected: onlyFavorites) { selectLibrary(favorites: true) }
            navPill("Camera", icon: "video", selected: false) { camera = true }
        }.padding(5).background(ShunTheme.glass.opacity(0.94), in: Capsule())
          .overlay(Capsule().strokeBorder(ShunTheme.outline, lineWidth: 1))
          .shadow(color: ShunTheme.blue.opacity(0.09), radius: 12, y: 5)
          .padding(.horizontal, 16).padding(.top, 5).padding(.bottom, 5)
    }

    private func appearanceButton(dark: Bool, icon: String, title: String) -> some View {
        Button {
            darkMode = dark
        } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(darkMode == dark ? Color.white : ShunTheme.muted)
                .frame(width: 38, height: 38)
                .background {
                    if darkMode == dark { Capsule().fill(ShunTheme.primary) }
                }
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
         .accessibilityLabel(title)
         .accessibilityAddTraits(darkMode == dark ? .isSelected : [])
    }

    private var appearanceSelector: some View {
        HStack(spacing: 2) {
            appearanceButton(dark: false, icon: "sun.max", title: "Chế độ sáng")
            appearanceButton(dark: true, icon: "moon", title: "Chế độ tối")
        }.padding(4).background(ShunTheme.glass.opacity(0.94), in: Capsule())
            .overlay(Capsule().strokeBorder(ShunTheme.outline, lineWidth: 1))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Chế độ giao diện")
    }

    private var brandHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "play.fill").font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white).frame(width: 42, height: 42)
                .background(ShunTheme.primary, in: RoundedRectangle(cornerRadius: 14))
                .shadow(color: ShunTheme.blue.opacity(0.22), radius: 8, y: 4)
            VStack(alignment: .leading, spacing: 3) {
                Text("Shun Entertainment").font(.title3.weight(.heavy)).foregroundStyle(ShunTheme.ink).lineLimit(1).minimumScaleFactor(0.72)
                Text("TV · Bóng đá · Camera").font(.caption).foregroundStyle(ShunTheme.muted)
            }
            Spacer(minLength: 0)
            appearanceSelector
        }.padding(.horizontal, 16).padding(.vertical, 8)
    }

    @ViewBuilder private var browser: some View {
            HStack(spacing:8) {
                Text(playback.station?.name ?? "Danh sách kênh").font(.headline).lineLimit(1)
                Spacer(minLength:0)
                if let current = playback.station, current.servers.count > 1 {
                    Menu {
                        ForEach(current.servers.indices, id:\.self) { i in
                            Button { playback.tune(current,index:i) } label: {
                                if i == playback.server { Label(current.servers[i].name, systemImage:"checkmark") }
                                else { Text(current.servers[i].name) }
                            }
                        }
                    } label: { Text("Server ▾").font(.subheadline).padding(.horizontal,8).frame(height:44).controlChip() }
                }
                Button { playback.layer?.isPipActive = true } label: { Label("PiP",systemImage:"pip.enter").font(.subheadline).padding(.horizontal,8).frame(height:44).controlChip() }.disabled(playback.layer == nil)
                Menu {
                    auraAction
                    Toggle("Chỉ hiện yêu thích", isOn: $onlyFavorites)
                    Button("Traffic Camera") { camera = true }
                    Button("Về phiên bản trước") {
                        Task { @MainActor in
                            guard !checking else { return }
                            checking = true
                            defer { checking = false }
                            message = "Đang tìm bản IPA trước…"
                            do {
                                guard let url = try await previousIPARelease() else {
                                    message = "Chưa có bản IPA trước cho ứng dụng này."
                                    return
                                }
                                message = "Tải IPA từ GitHub, ký và cài lại để về bản trước."
                                openExternalURL(url)
                            } catch { message = "Không tìm được IPA. " + error.localizedDescription }
                        }
                    }.disabled(checking)
                    Button(latestIPA == nil ? "Kiểm tra cập nhật ứng dụng" : "Tải Build \(latestBuild)") {
                        if latestIPA != nil { showUpdate = true } else { Task { await checkUpdate(manual: true) } }
                    }.disabled(checking)
                    Button("Cập nhật giao diện") { Task { await refreshStyle(manual: true) } }
                    Button("Cập nhật danh sách") { Task { await refresh() } }
                } label: { Image(systemName:latestIPA == nil ? "ellipsis.circle" : "arrow.down.circle.fill").frame(width:38,height:44).controlChip() }
            }.padding(8).foregroundStyle(ShunTheme.ink).shunGlass(radius: 18).padding(.horizontal, 12).padding(.top, 8)
            HStack {
                Image(systemName:"magnifyingglass")
                TextField("Tìm tên kênh, nhóm…",text:$query)
                Menu {
                    Button("Tất cả danh mục") { group = "" }
                    ForEach(Set(catalog.map(\.group)).union([footballGroup]).sorted(),id:\.self) { item in Button(item) { group = item } }
                } label: { Label(group.isEmpty ? "Danh mục" : group,systemImage:"line.3.horizontal.decrease.circle").lineLimit(1) }
                Button { Task { await refresh() } } label: { Image(systemName:"arrow.clockwise").frame(width:36,height:44).controlChip() }.accessibilityLabel("Tải lại danh sách")
            }.padding(8).foregroundStyle(ShunTheme.ink).shunGlass(radius: 18).padding(.horizontal, 12).padding(.vertical, 6)
            let saved = favorites
            ScrollView {
                if visible.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: onlyFavorites ? "heart" : "tv").font(.title2).foregroundStyle(ShunTheme.blue)
                        Text(onlyFavorites ? "Chưa có kênh yêu thích" : "Không tìm thấy kênh").font(.subheadline.weight(.semibold))
                    }.foregroundStyle(ShunTheme.muted).frame(maxWidth: .infinity).padding(24).shunGlass(radius: 20).padding(12)
                }
                LazyVGrid(columns: (group == footballGroup || style.layout == "list") ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: CGFloat(style.thumbnailWidth)), spacing: 12)], spacing: 12) {
                    ForEach(visible) { station in
                        if group == footballGroup {
                            MatchTile(station: station, favorite: saved.contains(station.id),
                                      playing: playback.station?.id == station.id,
                                      play: { playback.tune(station) },
                                      toggleFavorite: { toggleSavedStation(station) })
                        } else {
                            StationTile(style: style, station: station, favorite: saved.contains(station.id),
                                        playing: playback.station?.id == station.id,
                                        play: { playback.tune(station) },
                                        toggleFavorite: { toggleSavedStation(station) })
                        }
                    }
                }.padding(12)
            }

    }
    private func toggleSavedStation(_ station: Station) {
        var updated = favorites
        if !updated.insert(station.id).inserted { updated.remove(station.id) }
        if let data = try? JSONEncoder().encode(updated) { favoriteData = data }
    }
    private func refresh() async {
        do {
            let url = URL(string:"https://raw.githubusercontent.com/shunkzm0622/Streamhub/main/iptv_channels_grouped.json")!
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let updated = try decode(data)
            try data.write(to: cache, options: .atomic)
            catalog = updated
            message = "Đã cập nhật \(updated.count) kênh."
        } catch { message = error.localizedDescription }
    }
    var body: some View {
        GeometryReader { geometry in
          let landscape = geometry.size.width > geometry.size.height
          VStack(spacing: 0) {
            if !fullscreen { brandHeader }
            ZStack {
                Color.black
                if playback.station == nil {
                    LinearGradient(colors: [Color(red: 0.14, green: 0.27, blue: 0.45), Color(red: 0.035, green: 0.075, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                if let layer = playback.layer { VideoSurface(layer: layer).id(ObjectIdentifier(layer)) }
                if !playback.status.isEmpty || playback.station == nil {
                    VStack(spacing: 10) {
                        if playback.station == nil {
                            Image(systemName: "play.fill").font(.title2.weight(.semibold))
                                .frame(width: 58, height: 58)
                                .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 18))
                        }
                        Text(playback.station == nil ? "Chọn kênh để xem" : playback.status).font(.subheadline.weight(.semibold))
                    }.foregroundStyle(.white).padding(12).allowsHitTesting(false)
                }
            }.frame(maxWidth:.infinity).frame(height: fullscreen ? geometry.size.height : min(max(0, geometry.size.width - 24) * 9/16, geometry.size.height * 0.48))
            .overlay(alignment:.topTrailing) {
                if playback.station != nil {
                    Button { fullscreen.toggle() } label: {
                        Image(systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").frame(width:44,height:44).background(.black.opacity(0.65), in: Circle())
                    }.foregroundStyle(.white).accessibilityLabel(fullscreen ? "Thoát toàn màn hình" : "Toàn màn hình").padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: fullscreen ? 0 : 23))
            .padding(.horizontal, fullscreen ? 0 : 12)
            if !fullscreen {
                browser
                bottomNavigation
            }
          }.onChange(of: landscape) { fullscreen = $0 && playback.station != nil }
           .onChange(of: playback.station?.id) { _ in if landscape { fullscreen = playback.station != nil } }

        }.statusBarHidden(fullscreen).background {
            if fullscreen { Color.black.ignoresSafeArea() }
            else { ShunTheme.background }
        }.foregroundStyle(ShunTheme.ink).tint(ShunTheme.blue).preferredColorScheme(darkMode ? .dark : .light).sheet(isPresented:$camera) {
            NavigationStack { TrafficCamera().navigationTitle("Traffic Camera").navigationBarTitleDisplayMode(.inline).toolbar { Button("Đóng") { camera = false } } }
        }.task { await updateFootballSchedule() }.task {
            do {
                if let data = try? Data(contentsOf: cache), let rows = try? decode(data) { catalog = rows }
                else if let url = Bundle.main.url(forResource:"stations",withExtension:"json",subdirectory:"Web") { catalog = try decode(Data(contentsOf:url)) }
            } catch { message = error.localizedDescription }
            if let stored = try? ChannelStyle.read(cachedStyle) { style = stored }
            await refreshStyle(manual: false)
            await checkUpdate(manual: false)
        }.confirmationDialog("Shun Native Build \(latestBuild)", isPresented:$showUpdate, titleVisibility:.visible) {
            if let url = latestIPA { Link("Tải IPA từ GitHub", destination:url) }
            Button("Để sau", role:.cancel) {}
        } message: { Text("Ký và cài đè IPA để cập nhật ứng dụng.") }
        .alert("Shun Native",isPresented:Binding(get:{ !message.isEmpty },set:{ if !$0 { message = "" } })) { Button("Đóng") { message = "" } } message: { Text(message) }
    }
}

private extension View {
    func controlChip() -> some View {
        self.foregroundStyle(ShunTheme.blue)
            .background(ShunTheme.soft, in: RoundedRectangle(cornerRadius: 13))
    }

    func shunGlass(radius: CGFloat) -> some View {
        self.background(ShunTheme.glass.opacity(0.78), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(ShunTheme.outline, lineWidth: 1).allowsHitTesting(false))
            .shadow(color: ShunTheme.blue.opacity(0.055), radius: 8, y: 3)
    }
}

private struct ChannelStyle: Codable {
    var schemaVersion = 1
    var layout = "grid"
    var thumbnailWidth = 145
    var cornerRadius = 16
    var heartCorner = "topTrailing"
    static func read(_ data: Data) throws -> Self {
        let style = try JSONDecoder().decode(Self.self, from:data)
        guard style.schemaVersion == 1, ["grid","list"].contains(style.layout),
              (96...260).contains(style.thumbnailWidth), (0...36).contains(style.cornerRadius),
              ["topLeading","topTrailing"].contains(style.heartCorner) else { throw URLError(.cannotParseResponse) }
        return style
    }
}

private struct MatchTile: View {
    let station: Station
    let favorite: Bool
    let playing: Bool
    let play: () -> Void
    let toggleFavorite: () -> Void

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: play) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(station.name)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ShunTheme.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Label("Bóng đá trực tiếp", systemImage: "soccerball")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(ShunTheme.muted)
                        Spacer()
                        if playing {
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(ShunTheme.blue)
                        }
                    }.frame(minHeight: 32).padding(.trailing, 46)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .shunGlass(radius: 20)
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(playing ? ShunTheme.blue : Color.clear, lineWidth: 2).allowsHitTesting(false))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Phát " + station.name)
            Button(action: toggleFavorite) {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(favorite ? Color.pink : ShunTheme.blue)
                    .frame(width: 36, height: 36)
                    .background(ShunTheme.soft, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
             .accessibilityLabel((favorite ? "Bỏ yêu thích " : "Yêu thích ") + station.name)
             .padding(.trailing, 9).padding(.bottom, 9)
        }
    }
}

private struct StationTile: View {
    let style: ChannelStyle
    let station: Station
    let favorite: Bool
    let playing: Bool
    let play: () -> Void
    let toggleFavorite: () -> Void
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: CGFloat(style.cornerRadius), style: .continuous) }
    private var logoURL: URL? {
        guard let raw = station.logo, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    var body: some View {
        ZStack(alignment: style.heartCorner == "topLeading" ? .topLeading : .topTrailing) {
            Button(action: play) {
                let row = style.layout == "list"
                let layout = row ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                layout {
                    shape.fill(ShunTheme.soft)
                        .aspectRatio(1.7, contentMode: .fit)
                        .overlay {
                            AsyncImage(url: logoURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFit().padding(14)
                                } else {
                                    Image(systemName: "tv").font(.title).foregroundStyle(ShunTheme.muted)
                                }
                            }
                        }
                        .clipShape(shape)
                        .overlay { shape.strokeBorder(playing ? ShunTheme.blue : ShunTheme.outline, lineWidth: playing ? 2 : 1) }
                    .frame(width: row ? CGFloat(style.thumbnailWidth) : nil)
                    VStack(alignment:.leading,spacing:4) {
                    Text(station.name).font(.subheadline.weight(.semibold)).foregroundStyle(ShunTheme.ink).lineLimit(2, reservesSpace: true)
                    Text(station.group).font(.caption).foregroundStyle(ShunTheme.muted).lineLimit(1)
                    }
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading).shunGlass(radius: CGFloat(style.cornerRadius)).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(action: toggleFavorite) {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(favorite ? Color.pink : ShunTheme.blue)
                    .frame(width: 30, height: 30).background(ShunTheme.glass.opacity(0.92), in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
             .accessibilityLabel((favorite ? "Bỏ yêu thích " : "Yêu thích ") + station.name)
        }
    }
}

private func previousIPARelease() async throws -> URL? {
    struct Item: Decodable {
        struct Asset: Decodable { let name: String }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }
    let prefix = "ios-native-"
    let installed = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    var best = 0
    var page = 1
    while true {
        let url = URL(string: "https://api.github.com/repos/shunkzm0622/ShunEntertainment/releases?per_page=100&page=\(page)")!
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let items = try JSONDecoder().decode([Item].self, from: data)
        for item in items where !item.draft && !item.prerelease && item.tag_name.hasPrefix(prefix) {
            guard let number = Int(item.tag_name.dropFirst(prefix.count)), number < installed, number > best,
                  item.assets.contains(where: { $0.name == "ShunNative-unsigned.ipa" }) else { continue }
            best = number
        }
        if items.count < 100 { break }
        page += 1
    }
    guard best > 0 else { return nil }
    return URL(string: "https://github.com/shunkzm0622/ShunEntertainment/releases/tag/\(prefix)\(best)")
}
