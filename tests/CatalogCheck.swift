import Foundation

@main
struct CatalogCheck {
    static func main() async throws {
        for kind in ["movie", "series"] {
            let popular = try await Catalog.search(kind, "")
            precondition(!popular.isEmpty)
            let next = try await Catalog.search(kind, "", skip: popular.count)
            precondition(next.contains { item in !popular.contains { $0.id == item.id } })
            let filter = MediaFilter(genre: "Crime", year: 2000, score: 5)
            var feed = CatalogFeed()
            for _ in 0..<3 {
                let page = try await Catalog.search(kind, "", genre: filter.genre, skip: feed.offset)
                let before = feed.items.count
                feed.append(page, filters: filter)
                precondition(feed.items.count > before)
            }
            precondition(Set(feed.items.map(\.id)).count == feed.items.count)
            precondition(feed.items.allSatisfy { $0.startYear >= 2000 && $0.rating >= 5 && $0.genres?.contains("Crime") == true })
            print(kind, feed.offset, feed.items.count)
        }
        let results = try await Catalog.search("movie", "tt1254207")
        let movie = results[0]
        precondition(movie.poster != nil && movie.description != nil)
        let sources = try await Catalog.sources(movie.type, movie.id)
        precondition(sources.first?.magnet != nil)
        print(movie.name, sources.count)
        let shows = try await Catalog.search("series", "Sherlock")
        let enriched = try await Catalog.enriched(Array(shows.prefix(4)))
        precondition(enriched.map(\.id) == shows.prefix(4).map(\.id))
        precondition(!MediaFilter(genre: "Crime", score: 7).apply(enriched).isEmpty)
        let series = try await Catalog.details(shows.first { $0.id == "tt1475582" }!)
        precondition(series.episodes.contains { $0.id == "tt1475582:1:1" })
        print(series.name, series.episodes.count)
    }
}
