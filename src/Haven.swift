import SwiftUI

private struct PanelButton: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).frame(height: 27)
            .foregroundStyle(primary ? Color.white : Color.primary)
            .background(primary ? UI.accent : Color.primary.opacity(0.045), in: UI.field)
            .overlay(UI.field.stroke(UI.stroke))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .contentShape(UI.field)
    }
}

private enum UI {
    static let accent = Color(red: 1, green: 0.42, blue: 0.31)
    private static func adaptive(_ dark: NSColor, _ light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
    static let highlight = adaptive(NSColor(red: 1, green: 0.51, blue: 0.39, alpha: 1),
                                    NSColor(red: 0.76, green: 0.23, blue: 0.16, alpha: 1))
    static let surface = adaptive(NSColor(red: 0.075, green: 0.12, blue: 0.20, alpha: 1),
                                  NSColor(red: 0.95, green: 0.965, blue: 0.98, alpha: 1))
    static let canvas = adaptive(NSColor(red: 0.045, green: 0.075, blue: 0.135, alpha: 1),
                                 NSColor(red: 0.985, green: 0.99, blue: 1, alpha: 1))
    static let mono = Font.system(size: 11, design: .monospaced)
    static let stroke = Color.primary.opacity(0.13)
    static let field = RoundedRectangle(cornerRadius: 5)
}



struct Torrent: Decodable, Identifiable {
    let id: Int
    let name, state: String
    let done, total, uploaded: Int64
    let speed, upload: Double
    let livePeers, seenPeers: Int
    let eta: String?
    let finished: Bool
    let error: String?

    var status: String {
        if let error { return error }
        if state == "paused" { return "Paused" }
        if finished { return "Complete · seeding" }
        if state == "initializing" { return "Checking…" }
        return "Downloading"
    }

    var metrics: String {
        var values = [
            "↓ " + ByteCountFormatter.string(fromByteCount: Int64(speed * 1048576), countStyle: .file) + "/s",
            "↑ " + ByteCountFormatter.string(fromByteCount: Int64(upload * 1048576), countStyle: .file) + "/s",
            "Peers \(livePeers)/\(seenPeers)",
            "\(uploaded.formatted(.byteCount(style: .file))) uploaded"
        ]
        if let eta, !finished { values.append("ETA \(eta)") }
        return values.joined(separator: "  ·  ")
    }
}

struct Update: Decodable {
    let rows: [Torrent]?
    let error: String?
    let added: Bool?
    let trash: [String]?
}

@MainActor
final class Engine: ObservableObject {
    @Published var online = false
    @Published var rows: [Torrent] = []
    @Published var message = "Starting Haven…"
    let folder = URL.downloadsDirectory.appending(path: "Haven")
    private let process = Process()
    private let input = Pipe()

    init() {
        let output = Pipe()
        process.executableURL = Bundle.main.url(forAuxiliaryExecutable: "webtorrent-rs")
        process.arguments = ["engine", folder.path, URL.applicationSupportDirectory.appending(path:"Haven").path]
        process.standardInput = input
        process.standardOutput = output
        do {
            try process.run()
            Task {
                do {
                    for try await line in output.fileHandleForReading.bytes.lines {
                        let update = try JSONDecoder().decode(Update.self, from: Data(line.utf8))
                        if let rows = update.rows {
                            if !online { online = true }
                            self.rows = rows.sorted { $0.id > $1.id }
                            if message == "Starting Haven…" { message = "" }
                        }
                        if let paths = update.trash {
                            message = ""
                            for path in paths {
                                do {
                                    try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
                                } catch {
                                    message = "Removed from Haven. Some files could not be moved to the Trash. " + error.localizedDescription
                                }
                            }
                        }
                        if let error = update.error { message = error }
                        if update.added == true { message = "" }
                    }
                    online = false
                    message = "Download engine stopped. Restart Haven."
                } catch { online = false; message = error.localizedDescription }
            }
        } catch { message = error.localizedDescription }
    }

    func send(_ action: String, _ value: String, index: Int? = nil, folder: String? = nil) {
        guard process.isRunning else { return }
        if action == "add" { message = "Loading torrent…" }
        do {
            let data = try JSONSerialization.data(withJSONObject: [action, value, index as Any, folder as Any])
            try input.fileHandleForWriting.write(contentsOf: data + Data([10]))
        } catch { message = error.localizedDescription }
    }

}

struct TorrentRow: View {
    let torrent: Torrent
    let engine: Engine
    @State private var removing = false

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: torrent.finished ? "checkmark.circle.fill" : "arrow.down.circle")
                .font(.body).foregroundStyle(torrent.state == "paused" ? Color.secondary : torrent.finished ? .green : UI.highlight)
            VStack(alignment: .leading, spacing: 6) {
                Text(torrent.name).font(.system(size: 12, weight: .medium, design: .monospaced)).help(torrent.name).lineLimit(1).truncationMode(.middle)
                ProgressView(value: Double(torrent.done), total: Double(max(1, torrent.total)))
                HStack {
                    Text(torrent.status)
                    Text(Double(torrent.done) / Double(max(1, torrent.total)), format: .percent.precision(.fractionLength(1)))
                    Spacer()
                    Text(torrent.done.formatted(.byteCount(style: .file)) + " of " +
                         torrent.total.formatted(.byteCount(style: .file)))
                }.font(UI.mono).foregroundStyle(.secondary)
                Text(torrent.metrics).font(UI.mono).foregroundStyle(.secondary).lineLimit(2)
            }
            let paused = torrent.state == "paused"
            Button {
                engine.send(paused ? "resume" : "pause", String(torrent.id))
            } label: {
                Label(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
            }.labelStyle(.iconOnly).disabled(!paused && torrent.state != "live")
            Button { removing = true } label: {
                Label("Remove torrent", systemImage: "trash")
            }.labelStyle(.iconOnly).help("Remove torrent")
            .confirmationDialog("Remove ‘\(torrent.name)’?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove from Haven only") { engine.send("remove", String(torrent.id)) }
                if torrent.finished {
                    Button("Also move files to Trash", role: .destructive) {
                        engine.send("trash", String(torrent.id))
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Haven will stop seeding. Files in the Trash will no longer be available to your media player or library manager.")
            }
        }.padding(.vertical, 10).controlSize(.small)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let url = Bundle.main.url(forResource: "HavenMark-v2", withExtension: "png"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct Haven: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Window("Haven", id: "haven") { Content() }
            .defaultSize(width: 1020, height: 730)
            .windowStyle(.hiddenTitleBar)
    }
}

struct Poster: View {
    let item: Media
    var body: some View {
        Color.secondary.opacity(0.1).aspectRatio(2/3, contentMode: .fit)
            .overlay {
                AsyncImage(url: item.poster.flatMap(URL.init(string:))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "film").font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

struct Content: View {
    @StateObject private var engine = Engine()
    @AppStorage("showSidebar") private var sidebar = true
    @AppStorage("listMode") private var listMode = false
    @FocusState private var searching: Bool
    @State private var section = "movie"
    private var title: String { section == "downloads" ? "Downloads" : section == "movie" ? "Movies" : "TV Shows" }
    @State private var query = ""
    @State private var selected: Media?
    @State private var filters = MediaFilter()
    private let genres = ["Action", "Adventure", "Animation", "Biography", "Comedy", "Crime", "Documentary",
                          "Drama", "Family", "Fantasy", "History", "Horror", "Music", "Mystery", "Reality-TV",
                          "Romance", "Sci-Fi", "Sport", "Thriller", "War", "Western"]

    @AppStorage("moviesFolder") private var movies = libraryPath("Movies")
    @AppStorage("seriesFolder") private var series = libraryPath("TV")
    @AppStorage("otherFolder") private var other = URL.downloadsDirectory.appending(path: "Haven").path
    @State private var foldersOpen = false
    @State private var incoming: [URL] = []
    @State private var destination = 0

    private var filterBar: some View {
        HStack(spacing: 8) {
            if !sidebar {
                FilterMenu("Genre", "theatermasks", filters.genre.isEmpty ? nil : filters.genre) {
                    Picker("Genre", selection: $filters.genre) {
                        Text("All genres").tag("")
                        ForEach(genres, id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            FilterMenu("Year", "calendar", filters.year == 0 ? nil : "From \(filters.year)") {
                Picker("From", selection: $filters.year) {
                    Text("All years").tag(0)
                    let current = Calendar.current.component(.year, from: Date())
                    ForEach((1900...current).reversed(), id: \.self) { Text(String($0)).tag($0) }
                }
            }
            FilterMenu("IMDb", "star", filters.score == 0 ? nil : "IMDb \(filters.score)+") {
                Picker("IMDb", selection: $filters.score) {
                    Text("All ratings").tag(0)
                    ForEach(5...9, id: \.self) { Text("\($0)+").tag($0) }
                }
            }
            if filters != MediaFilter() {
                Button { filters = MediaFilter() } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain).help("Reset filters").accessibilityLabel("Reset filters")
            }
            Spacer()
            FilterMenu(query.isEmpty ? "Popular" : "Relevance", "arrow.up.arrow.down",
                       filters.order == .original ? nil : filters.order.rawValue) {
                Picker("Sort by", selection: $filters.order) {
                    ForEach(MediaFilter.Order.allCases, id: \.self) { order in
                        Text(order == .original ? (query.isEmpty ? "Popular" : "Relevance") : order.rawValue).tag(order)
                    }
                }
            }
        }
    }

    private var paths: [String] { [other, movies, series] }

    private var folderSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Download folders", systemImage: "folder.badge.gearshape").font(.headline)
            Divider()
            Text("New downloads use these folders. Existing files stay where they are.")
                .foregroundStyle(.secondary)
            FolderRow(title: "Movies", path: $movies)
            Divider()
            FolderRow(title: "TV Shows", path: $series)
            Divider()
            FolderRow(title: "Other torrents", path: $other)
            Divider()
            Text("Choose folders your media player or library manager can scan automatically.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Done") { foldersOpen = false }.buttonStyle(PanelButton(primary: true)).keyboardShortcut(.defaultAction) }
        }.padding(18).frame(width: 520).background(UI.canvas.ignoresSafeArea())
    }

    private var importSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Open torrent", systemImage: "arrow.down.to.line").font(.headline)
            Divider()
            if let url = incoming.first {
                Text(url.isFileURL ? url.lastPathComponent : url.absoluteString)
                    .font(UI.mono).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                Picker("Save to", selection: $destination) {
                    Text("Other").tag(0)
                    Text("Movies").tag(1)
                    Text("TV Shows").tag(2)
                }.pickerStyle(.segmented)
                Label(paths[destination], systemImage: "folder").font(UI.mono).foregroundStyle(UI.highlight)
                Divider()
                HStack {
                    Button("Cancel") { incoming.removeFirst() }.buttonStyle(PanelButton()).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Download") {
                        engine.send("add", url.isFileURL ? url.path : url.absoluteString, folder: paths[destination])
                        incoming.removeFirst()
                    }.buttonStyle(PanelButton(primary: true))
                }
            }
        }.padding(18).frame(width: 490).background(UI.canvas.ignoresSafeArea()).tint(UI.accent)
    }

    private func tab(_ key: String, _ label: String, _ icon: String, _ shortcut: KeyEquivalent) -> some View {
        Button { section = key } label: {
            Image(systemName: icon).font(.system(size: 16))
                .frame(width: 38, height: 36)
                .foregroundStyle(section == key ? UI.highlight : Color.secondary)
                .background(UI.accent.opacity(section == key ? 0.18 : 0), in: UI.field)
                .contentShape(Rectangle())
        }.help(label + "  ⌘" + String(shortcut.character)).keyboardShortcut(shortcut)
            .accessibilityLabel(label).accessibilityAddTraits(section == key ? .isSelected : [])
    }

    private var rail: some View {
        VStack(spacing: 6) {
            Image("HavenMark-v2").resizable().scaledToFit().frame(width: 27, height: 27).frame(height: 34)
            Divider().padding(.horizontal, 8)
            tab("movie", "Movies", "film", "1")
            tab("series", "TV Shows", "tv", "2")
            tab("downloads", "Downloads", "arrow.down.to.line", "3")
            Spacer()
            Button { foldersOpen = true } label: {
                Image(systemName: "gearshape").font(.title3).frame(width: 38, height: 36)
            }.help("Download folders  ⌘,").accessibilityLabel("Download folders").keyboardShortcut(",")
        }.padding(.vertical, 6).frame(width: 52).buttonStyle(.plain).background(UI.surface)
    }

    private var genreList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Genres").fontWeight(.semibold)
                Spacer()
                Text(String(genres.count)).font(UI.mono).foregroundStyle(.secondary)
            }.padding(.horizontal, 13).frame(height: 46)
            Divider()
            ScrollView {
                VStack(spacing: 1) {
                    ForEach([""] + genres, id: \.self) { genre in
                        Button { filters.genre = genre } label: {
                            HStack(spacing: 8) {
                                Image(systemName: genre.isEmpty ? "square.stack" : "number")
                                    .font(.system(size: 11)).frame(width: 15)
                                Text(genre.isEmpty ? "All genres" : genre)
                                Spacer()
                                if genre == filters.genre { Image(systemName: "checkmark").font(.caption) }
                            }
                            .padding(.horizontal, 8).frame(height: 27)
                            .foregroundStyle(genre == filters.genre ? UI.highlight : Color.primary.opacity(0.82))
                            .background(UI.accent.opacity(genre == filters.genre ? 0.16 : 0), in: UI.field)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(genre == filters.genre ? .isSelected : [])
                    }
                }.padding(6)
            }
        }.frame(width: 170).background(UI.surface)
    }

    private var header: some View {
        HStack(spacing: 12) {
            if section != "downloads" {
                Button { sidebar.toggle() } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(.plain).help("Show or hide genres  ⌘B").keyboardShortcut("b")
            }
            Text("Haven").fontWeight(.semibold)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            Text(title).fontWeight(.medium)
            Spacer()
            if section == "downloads" {
                Menu("Open in Finder", systemImage: "folder") {
                    ForEach(Array(["Other", "Movies", "TV Shows"].enumerated()), id: \.offset) { i, label in
                        Button(label) { NSWorkspace.shared.open(URL(fileURLWithPath: paths[i])) }
                    }
                }.fixedSize()
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Title or IMDb ID", text: $query).textFieldStyle(.plain).focused($searching)
                    if query.isEmpty {
                        Button("⌘F") { searching = true }.font(UI.mono).foregroundStyle(.secondary).keyboardShortcut("f")
                    } else {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Clear search field")
                    }
                }.buttonStyle(.plain).padding(.horizontal, 9).frame(maxWidth: 340).frame(height: 28)
                    .background(Color.primary.opacity(0.04), in: UI.field)
                    .overlay(UI.field.stroke(searching ? UI.highlight : UI.stroke))
            }
        }.padding(.horizontal, 14).frame(height: 46).background(UI.surface)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Label(engine.online ? "Connected" : "Disconnected", systemImage: "circle.fill")
                .foregroundStyle(engine.online ? Color.green : .orange)
            Text("\(engine.rows.count) torrents")
            Spacer()
            if section != "downloads" { Text("Cinemeta").foregroundStyle(.secondary) }
            Label(String(format: "%.2f MiB/s", engine.rows.reduce(0) { $0 + $1.speed }), systemImage: "arrow.down")
            Label(String(format: "%.2f MiB/s", engine.rows.reduce(0) { $0 + $1.upload }), systemImage: "arrow.up")
        }.font(UI.mono).padding(.horizontal, 12).frame(height: 28).background(UI.surface)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                rail
                Divider()
                if sidebar && section != "downloads" {
                    genreList
                    Divider()
                }
                VStack(spacing: 0) {
                    header
                    Divider()
                    if section == "downloads" {
                        if !engine.message.isEmpty { Text(engine.message).textSelection(.enabled).padding(10) }
                        if engine.rows.isEmpty && engine.message.isEmpty {
                            ContentUnavailableView("No downloads yet", systemImage: "arrow.down.circle")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(engine.rows) { torrent in
                                        TorrentRow(torrent: torrent, engine: engine)
                                        Divider()
                                    }
                                }.padding(.horizontal, 16)
                            }
                        }
                        Text("Completed downloads keep seeding until you pause them.").font(.caption).foregroundStyle(.secondary).padding(10)
                    } else {
                        HStack(spacing: 10) {
                            filterBar
                            Divider().frame(height: 18)
                            Button { listMode.toggle() } label: {
                                Image(systemName: listMode ? "square.grid.2x2" : "list.bullet")
                                    .frame(width: 24, height: 24)
                            }.buttonStyle(.plain).help(listMode ? "Posters" : "Table")
                                .accessibilityLabel(listMode ? "Posters" : "Table")
                        }.padding(.horizontal, 14).frame(height: 43)
                        Divider()
                        CatalogGrid(section: section, query: query, filters: filters, selected: $selected, listMode: listMode)
                            .id(CatalogKey(section: section, query: query, filters: filters))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            Divider()
            footer
        }
        .background(UI.canvas.ignoresSafeArea()).tint(UI.accent)
        .frame(minWidth: 800, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity, alignment: .top)
        .disabled(selected != nil)
        .accessibilityHidden(selected != nil)
        .overlay {
            if let item = selected {
                ZStack {
                    Button { selected = nil } label: {
                        Color.black.opacity(0.52).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).ignoresSafeArea().accessibilityHidden(true)
                    Details(item: item, folder: item.type == "series" ? $series : $movies,
                            dismiss: { selected = nil }) { source in
                        guard let magnet = source.magnet else { return }
                        engine.send("add", magnet, index: source.fileIdx, folder: item.type == "series" ? series : movies)
                        selected = nil
                        section = "downloads"
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(UI.stroke))
                    .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
                    .padding(16)
                }
            }
        }
        .onOpenURL { url in
            guard (url.isFileURL && url.pathExtension.lowercased() == "torrent") ||
                  url.absoluteString.hasPrefix("magnet:?") else { return }
            selected = nil
            foldersOpen = false
            section = "downloads"
            if incoming.isEmpty { destination = 0 }
            incoming.append(url)
        }
        .sheet(isPresented: $foldersOpen) { folderSettings }
        .sheet(isPresented: Binding(get: { !incoming.isEmpty }, set: { if !$0 { incoming.removeAll() } })) {
            importSheet
        }
    }
}

struct Details: View {
    let item: Media
    @Binding var folder: String
    let dismiss: () -> Void
    let download: (Source) -> Void
    @State private var detail: Media?
    @State private var season = 1
    @State private var episode = ""
    @State private var sources: [Source] = []
    @State private var filter = DownloadFilter()
    @State private var status = "Loading…"
    @State private var infoError = ""
    private var media: Media { detail ?? item }
    private var episodes: [Episode] { media.episodes.filter { $0.season == season } }
    private func resolution(_ q: Int) -> String {
        q == 0 ? "Other" : q == 2160 ? "4K" : q == 4320 ? "8K" : "\(q)p"
    }
    private var video: String { item.type == "movie" ? item.id : episode }

    private var metadata: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Poster(item: media)
                Text(media.name).font(.system(size: 17, weight: .semibold)).textSelection(.enabled)
                HStack {
                    Text(media.id).foregroundStyle(UI.highlight).textSelection(.enabled)
                    Spacer()
                    if let rating = media.imdbRating, !rating.isEmpty {
                        Label(rating, systemImage: "star.fill").foregroundStyle(.orange)
                    }
                }.font(UI.mono)
                Divider()
                HStack {
                    Text(media.releaseInfo ?? "–")
                    Spacer()
                    Text(media.runtime ?? "")
                }.font(UI.mono)
                Text(media.genres?.joined(separator: " · ") ?? "").foregroundStyle(.secondary)
                Text(media.description ?? "").lineSpacing(3).textSelection(.enabled)
                if !infoError.isEmpty { Text(infoError).foregroundStyle(.secondary) }
            }.font(.callout).padding(15)
        }.frame(width: 222).background(UI.surface)
    }

    private var episodeBar: some View {
        HStack {
            FilterMenu("Season", "square.stack", season == 0 ? "Specials" : "Season \(season)") {
                Picker("Season", selection: $season) {
                    ForEach(Set(media.episodes.compactMap(\.season)).sorted(), id: \.self) { s in
                        Text(s == 0 ? "Specials" : "Season \(s)").tag(s)
                    }
                }
            }.onChange(of: season) { episode = episodes.first?.id ?? "" }
            let current = episodes.first { $0.id == episode }
            FilterMenu("Episode", "play.rectangle", current.map { "\($0.number ?? 0) · \($0.name ?? $0.id)" }, expand: true) {
                Picker("Episode", selection: $episode) {
                    ForEach(episodes) { ep in
                        Text("\(ep.number ?? 0) · \(ep.name ?? ep.id)").tag(ep.id)
                    }
                }
            }
        }.padding(.horizontal, 14).frame(height: 43)
    }

    private var sourceFilters: some View {
        HStack(spacing: 8) {
            FilterMenu("Quality", "display", filter.quality < 0 ? nil : resolution(filter.quality)) {
                Picker("Quality", selection: $filter.quality) {
                    Text("All resolutions").tag(-1)
                    ForEach(Set(sources.map(\.quality)).sorted(by: >), id: \.self) { q in
                        Text(resolution(q)).tag(q)
                    }
                }
            }
            FilterMenu("Seeders", "person.2", filter.minimum == 0 ? nil : "\(filter.minimum)+") {
                Picker("Seeders", selection: $filter.minimum) {
                    Text("Any").tag(0)
                    ForEach([1, 5, 10, 25, 50, 100, 250], id: \.self) { n in
                        Text("\(n)+").tag(n)
                    }
                }
            }
            FilterMenu("Size", "externaldrive", filter.maxGB == 0 ? nil : "≤ \(filter.maxGB) GB") {
                Picker("Max.", selection: $filter.maxGB) {
                    Text("No limit").tag(0)
                    ForEach([1, 2, 5, 10, 20, 50], id: \.self) { gb in
                        Text("\(gb) GB").tag(gb)
                    }
                }
            }
            Button { filter = DownloadFilter() } label: {
                Image(systemName: "arrow.counterclockwise").frame(width: 24, height: 24)
            }.buttonStyle(.plain).help("Reset filters").accessibilityLabel("Reset filters")
            Spacer()
            FilterMenu("Popular", "arrow.up.arrow.down", filter.order == .popular ? nil : filter.order.rawValue) {
                Picker("Sort by", selection: $filter.order) {
                    ForEach(DownloadFilter.Order.allCases, id: \.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
            }.help("Popular sorts by reported seeder count.")
        }.padding(.horizontal, 14).frame(height: 44)
    }

    private func sourceRow(_ source: Source) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(source.formatLabel).fontWeight(.semibold).foregroundStyle(UI.highlight)
                        .lineLimit(1).frame(width: 130, alignment: .leading)
                    Label(source.seeders.map(String.init) ?? "–", systemImage: "person.2")
                        .foregroundStyle(.green).frame(width: 74, alignment: .leading).help("Seeders")
                    Label(source.sizeLabel ?? "–", systemImage: "externaldrive")
                        .lineLimit(1).minimumScaleFactor(0.8).frame(width: 112, alignment: .leading)
                    if source.fileIdx == nil { Text("Full torrent").foregroundStyle(.orange) }
                }.font(UI.mono)
                Text(source.displayTitle).font(UI.mono).foregroundStyle(.secondary)
                    .lineLimit(3).truncationMode(.middle).help(source.title ?? source.id).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { download(source) } label: { Label("Download", systemImage: "arrow.down") }
                .buttonStyle(PanelButton(primary: true)).fixedSize()
        }.padding(.horizontal, 14).padding(.vertical, 11)
    }

    var body: some View {
        let matches = filter.apply(sources)
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: item.type == "movie" ? "film" : "tv").foregroundStyle(UI.highlight)
                Text(item.type == "movie" ? "Movies" : "TV Shows").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                Text(media.name).fontWeight(.medium).lineLimit(1)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 24, height: 24) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Close").help("Close (Esc)")
            }.padding(.horizontal, 15).frame(height: 42).background(UI.surface)
            Divider()
            HStack(spacing: 0) {
                metadata
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    if item.type == "series", !media.episodes.isEmpty {
                        episodeBar
                        Divider()
                    }
                    sourceFilters
                    Divider()
                    HStack {
                        Text("Downloads").fontWeight(.medium)
                        Spacer()
                        Text("\(matches.count) / \(sources.count)").font(UI.mono).foregroundStyle(.secondary)
                    }.padding(.horizontal, 14).frame(height: 30).background(UI.surface)
                    Divider()
                    if !status.isEmpty || matches.isEmpty {
                        VStack(spacing: 10) {
                            if status == "Loading…" || status == "Searching downloads…" { ProgressView().controlSize(.small) }
                            Text(status.isEmpty ? "No downloads match these filters." : status)
                        }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(matches) { source in
                                    sourceRow(source)
                                    Divider()
                                }
                            }
                        }.id(video)
                    }
                    Divider()
                    FolderRow(title: "Save to", path: $folder).padding(14).background(UI.surface)
                }
            }
            Divider()
            HStack {
                Label("Torrentio", systemImage: "network").font(UI.mono)
                Spacer()
                Label("Peers can see your IP address when you download.", systemImage: "info.circle")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 28).background(UI.surface)
        }
        .frame(maxWidth: 824, maxHeight: 610).background(UI.canvas).tint(UI.accent)
        .task {
            do {
                detail = try await Catalog.details(item)
            } catch { infoError = "Could not load additional information." }
            if item.type == "series" {
                season = media.episodes.first(where: { $0.season != 0 })?.season ?? 0
                episode = episodes.first?.id ?? ""
                if episode.isEmpty { status = "No episodes available." }
            }
        }
        .task(id: video) {
            guard !video.isEmpty else { return }
            sources = []
            status = "Searching downloads…"
            do {
                let found = try await Catalog.sources(item.type, video)
                try Task.checkCancellation()
                if !found.contains(where: { $0.quality == filter.quality }) { filter.quality = -1 }
                sources = found
                status = found.isEmpty ? "No torrents found." : ""
            } catch {
                if !Task.isCancelled { status = "Torrentio is unavailable. " + error.localizedDescription }
            }
        }
    }
}

private struct CatalogKey: Hashable {
    let section, query: String
    let filters: MediaFilter
}

private struct CatalogGrid: View {
    let section, query: String
    let filters: MediaFilter
    @Binding var selected: Media?
    let listMode: Bool
    @State private var feed = CatalogFeed()
    @State private var failure: String?

    var body: some View {
        ScrollView {
            if listMode {
                HStack(spacing: 10) {
                    Text("Title")
                    Spacer()
                    Text("IMDb ID").frame(width: 90, alignment: .leading)
                    Text("Year").frame(width: 78, alignment: .leading)
                    Text("Runtime").frame(width: 64, alignment: .trailing)
                    Text("Score").frame(width: 48, alignment: .trailing)
                }.font(UI.mono).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 10)
            }
            LazyVGrid(columns: listMode ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 125), spacing: 14)], spacing: listMode ? 0 : 16) {
                ForEach(feed.items) { item in
                    Button { selected = item } label: {
                        if listMode {
                            VStack(spacing: 0) {
                                HStack(spacing: 10) {
                                    Poster(item: item).frame(width: 27, height: 41)
                                    Text(item.name).fontWeight(.medium).lineLimit(1).help(item.name)
                                    Spacer()
                                    Group {
                                        Text(item.id).frame(width: 90, alignment: .leading).foregroundStyle(UI.highlight)
                                        Text(item.releaseInfo ?? "–").frame(width: 78, alignment: .leading)
                                        Text(item.runtime ?? "–").frame(width: 64, alignment: .trailing)
                                        Text(item.imdbRating.flatMap { $0.isEmpty ? nil : "★ " + $0 } ?? "–")
                                            .foregroundStyle(.orange).frame(width: 48, alignment: .trailing)
                                    }.font(UI.mono).lineLimit(1)
                                }.padding(.vertical, 5).contentShape(Rectangle())
                                Divider()
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 5) {
                                Poster(item: item)
                                Text(item.name).font(.system(size: 12, weight: .semibold)).help(item.name).lineLimit(1)
                                HStack {
                                    Text(item.releaseInfo ?? "")
                                    Spacer()
                                    if let rating = item.imdbRating, !rating.isEmpty {
                                        Image(systemName: "star.fill").foregroundStyle(.orange)
                                        Text(rating)
                                    }
                                }.font(UI.mono).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }
                    }.buttonStyle(.plain)
                }
                if !feed.finished && failure == nil {
                    ProgressView().controlSize(.small).frame(height: 48)
                        .accessibilityLabel("Load more titles")
                        .task(id: feed.offset) { await loadPage() }
                }
            }.padding(.horizontal, 14).padding(.vertical, listMode ? 0 : 14)
            if let failure {
                Text(failure).foregroundStyle(.secondary)
                Button("Try again") { self.failure = nil }
            } else if feed.finished && feed.items.isEmpty {
                Text("No titles found. Adjust your search or filters.").foregroundStyle(.secondary)
            }
        }
    }

    private func loadPage() async {
        do {
            if feed.offset == 0 && !query.isEmpty { try await Task.sleep(for: .milliseconds(350)) }
            var page = try await Catalog.search(section, query, genre: filters.genre, skip: feed.offset)
            if filters.needsDetails && !query.isEmpty {
                page = try await Catalog.enriched(page)
            }
            try Task.checkCancellation()
            feed.append(page, filters: filters)
        } catch {
            if !Task.isCancelled { failure = "Cinemeta could not load titles. " + error.localizedDescription }
        }
    }
}

private func libraryPath(_ name: String) -> String {
    URL.downloadsDirectory.appending(path: "Haven").appending(path: name).path
}

private struct FolderRow: View {
    let title: String
    @Binding var path: String

    var body: some View {
        HStack {
            Image(systemName: "folder").foregroundStyle(UI.highlight).frame(width: 20)
            VStack(alignment: .leading) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(path).font(UI.mono).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(path)
            }
            Spacer()
            Button("Change…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = true
                panel.directoryURL = URL(fileURLWithPath: path)
                panel.prompt = "Choose folder"
                if panel.runModal() == .OK, let url = panel.url { path = url.path }
            }.buttonStyle(PanelButton())
        }
    }
}

private struct FilterMenu<Options: View>: View {
    let label, icon: String
    let value: String?
    let options: Options
    let expand: Bool

    init(_ label: String, _ icon: String, _ value: String?, expand: Bool = false, @ViewBuilder options: () -> Options) {
        self.label = label
        self.icon = icon
        self.value = value
        self.expand = expand
        self.options = options()
    }

    var body: some View {
        Menu {
            options.pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).accessibilityHidden(true)
                Text(value ?? label).lineLimit(1)
                if expand { Spacer(minLength: 0) }
                Image(systemName: "chevron.down").font(.caption2.bold()).accessibilityHidden(true)
            }.foregroundStyle(value == nil ? Color.primary : UI.highlight)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .font(.system(size: 12, weight: .medium))
        .fixedSize(horizontal: !expand, vertical: true)
        .padding(.horizontal, 9).frame(height: 27)
        .background(value == nil ? Color.primary.opacity(0.045) : UI.accent.opacity(0.14), in: UI.field)
        .overlay(UI.field.stroke(value == nil ? UI.stroke : UI.accent.opacity(0.5)).allowsHitTesting(false))
        .accessibilityLabel(label).accessibilityValue(value ?? "")
    }
}
