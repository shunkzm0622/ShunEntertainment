import SwiftUI
import AVKit
import KSPlayer
import WebKit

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
    var body: some Scene { WindowGroup { Television().preferredColorScheme(.dark) } }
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
                let url = URL(string: "https://api.github.com/repos/shunkzm0622/Streamhub/releases?per_page=100&page=\(page)")!
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let releases = try JSONDecoder().decode([NativeRelease].self, from: data)
                for release in releases where !release.draft && !release.prerelease && release.tag_name.hasPrefix("ios-soft-") {
                    guard let build = Int(release.tag_name.dropFirst("ios-soft-".count)), build > best,
                          let asset = release.assets.first(where: { $0.name == "ShunSoft-unsigned.ipa" }) else { continue }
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
    @State private var softUpdating = false
    @AppStorage("softLastCheck") private var softLastCheck = 0.0
    @AppStorage("softCurrentPackage") private var softCurrentPackage = Data()
    @AppStorage("softPreviousPackage") private var softPreviousPackage = Data()
    private struct SoftPackage: Codable {
        let catalog: Data
        let style: Data
    }
    private func applySoft(_ package: SoftPackage) throws {
        let rows = try decode(package.catalog)
        let appearance = try ChannelStyle.read(package.style)
        catalog = rows
        style = appearance
        if !group.isEmpty && !rows.contains(where: { $0.group == group }) { group = "" }
    }
    private func fetchSoftFile(_ name: String) async throws -> Data {
        let branch = name == "iptv_channels_grouped.json" ? "main" : "ios-soft-update"
        let url = URL(string: "https://raw.githubusercontent.com/shunkzm0622/Streamhub/" + branch + "/" + name)!
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty, data.count <= 20_000_000 else { throw URLError(.badServerResponse) }
        return data
    }
    @MainActor private func softUpdate(manual: Bool) async {
        guard !softUpdating else { return }
        softUpdating = true
        defer { softUpdating = false }
        do {
            async let channels = fetchSoftFile("iptv_channels_grouped.json")
            async let appearance = fetchSoftFile("native-ui.json")
            let package = try await SoftPackage(catalog: channels, style: appearance)
            let rows = try decode(package.catalog)
            _ = try ChannelStyle.read(package.style)
            guard Set(rows.map(\.id)).count == rows.count else { throw URLError(.cannotParseResponse) }
            let encoded = try JSONEncoder().encode(package)
            if let current = try? JSONDecoder().decode(SoftPackage.self, from: softCurrentPackage),
               current.catalog == package.catalog && current.style == package.style {
                softLastCheck = Date().timeIntervalSince1970
                if manual { message = "Bạn đang dùng cấu hình và danh sách mới nhất." }
                return
            }
            if !softCurrentPackage.isEmpty {
                softPreviousPackage = softCurrentPackage
            } else if let oldCatalog = try? Data(contentsOf: cache),
                      let oldStyle = try? JSONEncoder().encode(style),
                      (try? decode(oldCatalog)) != nil {
                softPreviousPackage = (try? JSONEncoder().encode(SoftPackage(catalog: oldCatalog, style: oldStyle))) ?? Data()
            } else if let bundled = Bundle.main.url(forResource: "stations", withExtension: "json", subdirectory: "Web"),
                      let oldCatalog = try? Data(contentsOf: bundled),
                      let oldStyle = try? JSONEncoder().encode(style) {
                softPreviousPackage = (try? JSONEncoder().encode(SoftPackage(catalog: oldCatalog, style: oldStyle))) ?? Data()
            }
            try applySoft(package)
            softCurrentPackage = encoded
            softLastCheck = Date().timeIntervalSince1970
            if manual { message = "Đã cập nhật giao diện và \\(rows.count) kênh." }
        } catch {
            if manual { message = "Cập nhật thất bại. Giữ nguyên dữ liệu hiện tại. " + error.localizedDescription }
        }
    }
    @MainActor private func rollbackSoft() {
        guard !softUpdating else { return }
        do {
            let previous = try JSONDecoder().decode(SoftPackage.self, from: softPreviousPackage)
            try applySoft(previous)
            softCurrentPackage = softPreviousPackage
            softPreviousPackage = Data()
            softLastCheck = Date().timeIntervalSince1970
            message = "Đã khôi phục cấu hình trước."
        } catch { message = "Không thể khôi phục: " + error.localizedDescription }
    }
    @ViewBuilder private var browser: some View {
            HStack(spacing:8) {
                Text(playback.station?.name ?? "Shun Entertainment").font(.headline).lineLimit(1)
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
                    Button(softUpdating ? "Đang cập nhật…" : "Cập nhật") { Task { await softUpdate(manual: true) } }.disabled(softUpdating)
                    Button("Khôi phục cấu hình trước") { rollbackSoft() }.disabled(softUpdating || softPreviousPackage.isEmpty)
                } label: { Image(systemName:latestIPA == nil ? "ellipsis.circle" : "arrow.down.circle.fill").frame(width:38,height:44).controlChip() }
            }.padding(.horizontal,10).padding(.vertical,6).background(Color(red:0.06,green:0.10,blue:0.16))
            HStack {
                Image(systemName:"magnifyingglass")
                TextField("Tìm tên kênh, nhóm…",text:$query)
                Menu {
                    Button("Tất cả danh mục") { group = "" }
                    ForEach(Set(catalog.map(\.group)).union([footballGroup]).sorted(),id:\.self) { item in Button(item) { group = item } }
                } label: { Label(group.isEmpty ? "Danh mục" : group,systemImage:"line.3.horizontal.decrease.circle").lineLimit(1) }
                Button { Task { await softUpdate(manual: true) } } label: { Image(systemName:"arrow.clockwise").frame(width:36,height:44).controlChip() }.disabled(softUpdating).accessibilityLabel("Cập nhật giao diện và danh sách")
            }.padding(.horizontal,10).padding(.vertical,4)
            let saved = favorites
            ScrollView {
                LazyVGrid(columns: style.layout == "list" ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: CGFloat(style.thumbnailWidth)), spacing: 12)], spacing: 16) {
                    ForEach(visible) { station in
                        StationTile(style: style, station: station, favorite: saved.contains(station.id),
                                    playing: playback.station?.id == station.id,
                                    play: { playback.tune(station) },
                                    toggleFavorite: {
                            var updated = favorites
                            if !updated.insert(station.id).inserted { updated.remove(station.id) }
                            if let data = try? JSONEncoder().encode(updated) { favoriteData = data }
                        })
                    }
                }.padding(12)
            }

    }
    var body: some View {
        GeometryReader { geometry in
          let landscape = geometry.size.width > geometry.size.height
          VStack(spacing: 0) {
            ZStack {
                Color.black
                if let layer = playback.layer { VideoSurface(layer: layer).id(ObjectIdentifier(layer)) }
                if !playback.status.isEmpty || playback.station == nil {
                    Text(playback.station == nil ? "Chọn kênh để xem" : playback.status).font(.caption).padding(8).background(.black.opacity(0.7)).allowsHitTesting(false)
                }
            }.frame(maxWidth:.infinity).frame(height: fullscreen ? geometry.size.height : min(geometry.size.width * 9/16, geometry.size.height * 0.52))
            .overlay(alignment:.topTrailing) {
                if playback.station != nil {
                    Button { fullscreen.toggle() } label: {
                        Image(systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").frame(width:44,height:44).background(.black.opacity(0.65), in: Circle())
                    }.accessibilityLabel(fullscreen ? "Thoát toàn màn hình" : "Toàn màn hình").padding(8)
                }
            }
            if !fullscreen { browser }
          }.onChange(of: landscape) { fullscreen = $0 && playback.station != nil }
           .onChange(of: playback.station?.id) { _ in if landscape { fullscreen = playback.station != nil } }

        }.statusBarHidden(fullscreen).background(Color.black.ignoresSafeArea()).background(Color(red:0.035,green:0.055,blue:0.10)).tint(.mint).sheet(isPresented:$camera) {
            NavigationStack { TrafficCamera().navigationTitle("Traffic Camera").navigationBarTitleDisplayMode(.inline).toolbar { Button("Đóng") { camera = false } } }
        }.task { await updateFootballSchedule() }.task {
            do {
                if let data = try? Data(contentsOf: cache), let rows = try? decode(data) { catalog = rows }
                else if let url = Bundle.main.url(forResource:"stations",withExtension:"json",subdirectory:"Web") { catalog = try decode(Data(contentsOf:url)) }
            } catch { message = error.localizedDescription }
            if let stored = try? ChannelStyle.read(cachedStyle) { style = stored }
            if let saved = try? JSONDecoder().decode(SoftPackage.self, from: softCurrentPackage) { try? applySoft(saved) }
            if Date().timeIntervalSince1970 - softLastCheck >= 86400 { await softUpdate(manual: false) }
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
        self.foregroundStyle(.white)
            .background(Color(red:0.10,green:0.16,blue:0.24), in: RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.white.opacity(0.16)))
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
                    shape.fill(Color(red: 0.13, green: 0.19, blue: 0.26))
                        .aspectRatio(1.7, contentMode: .fit)
                        .overlay {
                            AsyncImage(url: logoURL) { phase in
                                if let image = phase.image {
                                    image.resizable().scaledToFit().padding(14)
                                } else {
                                    Image(systemName: "tv").font(.title).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .clipShape(shape)
                        .overlay { shape.strokeBorder(playing ? Color.mint : Color.white.opacity(0.12), lineWidth: playing ? 2 : 1) }
                    .frame(width: row ? CGFloat(style.thumbnailWidth) : nil)
                    VStack(alignment:.leading,spacing:4) {
                    Text(station.name).font(.subheadline.weight(.semibold)).lineLimit(2, reservesSpace: true)
                    Text(station.group).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(action: toggleFavorite) {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(favorite ? Color.pink : Color.white)
                    .frame(width: 30, height: 30).background(.black.opacity(0.72), in: Circle())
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
    let prefix = "ios-soft-"
    let installed = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    var best = 0
    var page = 1
    while true {
        let url = URL(string: "https://api.github.com/repos/shunkzm0622/Streamhub/releases?per_page=100&page=\(page)")!
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let items = try JSONDecoder().decode([Item].self, from: data)
        for item in items where !item.draft && !item.prerelease && item.tag_name.hasPrefix(prefix) {
            guard let number = Int(item.tag_name.dropFirst(prefix.count)), number < installed, number > best,
                  item.assets.contains(where: { $0.name == "ShunSoft-unsigned.ipa" }) else { continue }
            best = number
        }
        if items.count < 100 { break }
        page += 1
    }
    guard best > 0 else { return nil }
    return URL(string: "https://github.com/shunkzm0622/Streamhub/releases/tag/\(prefix)\(best)")
}
