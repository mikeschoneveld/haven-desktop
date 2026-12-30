import Foundation

struct Episode: Decodable, Identifiable {
    let id: String
    let season, number: Int?
    let name: String?
}

struct Media: Decodable, Identifiable {
    let id, name, type: String
    let poster, description, releaseInfo, imdbRating, runtime: String?
    let genres: [String]?
    let videos: [Episode]?

    var episodes: [Episode] {
        (videos ?? []).filter { $0.season != nil && $0.number != nil && $0.id.hasPrefix(id + ":") }
            .sorted { ($0.season!, $0.number!) < ($1.season!, $1.number!) }
    }
}

struct Source: Decodable, Identifiable {
    let name, title, infoHash: String?
    let fileIdx: Int?
    var id: String { "\(infoHash ?? ""):\(fileIdx ?? -1)" }
    var magnet: String? {
        guard let hash = infoHash, hash.utf8.count == 40, hash.allSatisfy({ $0.isHexDigit }),
              (fileIdx ?? 0) >= 0 else { return nil }
        return "magnet:?xt=urn:btih:" + hash
    }
}

enum Catalog {
    private static let base = "https://v3-cinemeta.strem.io"
    private struct ListResponse: Decodable { let metas: [Media] }
    private struct DetailResponse: Decodable { let meta: Media }
    private struct StreamResponse: Decodable { let streams: [Source] }

    private static func fetch<T: Decodable>(_ path: String) async throws -> T {
        guard let url = URL(string: path) else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func search(_ type: String, _ query: String, genre: String = "", skip: Int = 0) async throws -> [Media] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.range(of: "^tt[0-9]{7,10}$", options: .regularExpression) != nil {
            guard skip == 0 else { return [] }
            let result: DetailResponse = try await fetch("\(base)/meta/\(type)/\(term).json")
            return [result.meta]
        }
        var params: [String] = []
        if !term.isEmpty {
            let encoded = term.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            params.append("search=" + encoded)
        } else if !genre.isEmpty {
            params.append("genre=" + genre)
        }
        if skip > 0 { params.append("skip=\(skip)") }
        let extra = params.isEmpty ? "" : "/" + params.joined(separator: "&")
        let result: ListResponse = try await fetch("\(base)/catalog/\(type)/top\(extra).json")
        return result.metas
    }

    static func details(_ item: Media) async throws -> Media {
        let result: DetailResponse = try await fetch("\(base)/meta/\(item.type)/\(item.id).json")
        return result.meta
    }

    static func sources(_ type: String, _ id: String) async throws -> [Source] {
        let result: StreamResponse = try await fetch("https://torrentio.strem.fun/stream/\(type)/\(id).json")
        var seen = Set<String>()
        return result.streams.filter { $0.magnet != nil && seen.insert($0.id).inserted }
    }
}

extension Source {
    var formatLabel: String {
        let format = (name ?? "").replacingOccurrences(of: "Torrentio\n", with: "")
        return format.isEmpty ? "Unknown" : format
    }

    var sizeLabel: String? {
        guard let match = title?.firstMatch(of: #/💾\s*([0-9]+(?:[.,][0-9]+)?\s*[KMGT]i?B)/#) else { return nil }
        return String(match.1)
    }

    var displayTitle: String {
        let text = (title ?? "").replacing(#/👤\s*[0-9]+[ \t]*/#, with: "")
            .replacing(#/💾\s*[0-9]+(?:[.,][0-9]+)?\s*[KMGT]i?B[ \t]*/#, with: "")
            .replacingOccurrences(of: "⚙️ ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? id : text
    }

    var quality: Int {
        let label = (name ?? "").lowercased()
        if label.contains("4k") { return 2160 }
        if label.contains("8k") { return 4320 }
        guard let match = label.firstMatch(of: #/\b(\d{3,4})p\b/#) else { return 0 }
        return Int(match.1) ?? 0
    }

    var seeders: Int? {
        guard let match = title?.firstMatch(of: #/👤\s*([0-9]+)/#) else { return nil }
        return Int(match.1)
    }

    var sizeMB: Double? {
        guard let match = title?.firstMatch(of: #/💾\s*([0-9]+(?:[.,][0-9]+)?)\s*([KMGT])i?B/#),
              let amount = Double(match.1.replacingOccurrences(of: ",", with: ".")) else { return nil }
        switch match.2 {
        case "T": return amount * 1024 * 1024
        case "G": return amount * 1024
        case "K": return amount / 1024
        default: return amount
        }
    }
}

struct DownloadFilter {
    enum Order: String, CaseIterable {
        case popular = "Popular"
        case resolution = "Highest quality"
        case small = "Smallest file"
        case original = "Source order"
    }
    var quality = -1
    var minimum = 0
    var maxGB = 0
    var order = Order.popular

    func apply(_ sources: [Source]) -> [Source] {
        let matches = sources.filter {
            (quality == -1 || $0.quality == quality) &&
            (minimum == 0 || ($0.seeders ?? -1) >= minimum) &&
            (maxGB == 0 || ($0.sizeMB ?? .infinity) <= Double(maxGB * 1024))
        }
        switch order {
        case .popular: return matches.sorted { ($0.seeders ?? -1) > ($1.seeders ?? -1) }
        case .resolution: return matches.sorted { $0.quality > $1.quality }
        case .small: return matches.sorted { ($0.sizeMB ?? .infinity) < ($1.sizeMB ?? .infinity) }
        case .original: return matches
        }
    }
}

struct MediaFilter: Hashable {
    enum Order: String, CaseIterable {
        case original = "Default"
        case newest = "Newest first"
        case rating = "Highest rated"
        case title = "Title A–Z"
    }

    var genre = ""
    var year = 0
    var score = 0
    var order = Order.original

    var needsDetails: Bool { !genre.isEmpty || score > 0 || order == .rating }

    func apply(_ items: [Media]) -> [Media] {
        let matches = items.filter {
            (genre.isEmpty || $0.genres?.contains(genre) == true) &&
            (year == 0 || $0.startYear >= year) &&
            (score == 0 || $0.rating >= Double(score))
        }
        switch order {
        case .original: return matches
        case .newest: return matches.sorted { $0.startYear > $1.startYear }
        case .rating: return matches.sorted { $0.rating > $1.rating }
        case .title: return matches.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
}

extension Media {
    var startYear: Int { Int((releaseInfo ?? "").prefix(4)) ?? 0 }
    var rating: Double { Double(imdbRating ?? "") ?? 0 }
}

extension Catalog {
    static func enriched(_ items: [Media]) async throws -> [Media] {
        var result = items
        try await withThrowingTaskGroup(of: (Int, Media).self) { group in
            for (index, item) in items.enumerated() where item.genres == nil || item.imdbRating == nil {
                try Task.checkCancellation()
                if index >= 4, let (i, media) = try await group.next() { result[i] = media }
                group.addTask { (index, (try? await details(item)) ?? item) }
            }
            for try await (i, media) in group { result[i] = media }
        }
        return result
    }
}

struct CatalogFeed {
    private(set) var offset = 0
    private(set) var items: [Media] = []
    private(set) var finished = false
    private var seen = Set<String>()

    mutating func append(_ page: [Media], filters: MediaFilter) {
        // Cinemeta can report hasMore=false on a short intermediate page.
        let fresh = page.filter { seen.insert($0.id).inserted }
        offset += page.count
        finished = fresh.isEmpty
        if filters.order == .original {
            items.append(contentsOf: filters.apply(fresh))
        } else {
            items = filters.apply(items + fresh)
        }
    }
}
