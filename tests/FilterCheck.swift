import Foundation

@main
struct FilterCheck {
    static func main() {
        let items = try! JSONDecoder().decode([Media].self, from: Data("""
        [
          {"id":"1","name":"Beta","type":"series","releaseInfo":"2019–2025","genres":["Drama"],"imdbRating":"8.1"},
          {"id":"2","name":"Alpha","type":"movie","releaseInfo":"2024","genres":["Drama"],"imdbRating":"7.2"},
          {"id":"3","name":"Delta","type":"movie"}
        ]
        """.utf8))
        precondition(MediaFilter().apply(items).count == 3)
        precondition(MediaFilter(genre: "Drama", year: 2020, score: 7).apply(items).map(\.id) == ["2"])
        precondition(MediaFilter(score: 8).apply(items).map(\.id) == ["1"])
        precondition(MediaFilter(order: .rating).apply(items).map(\.id) == ["1","2","3"])
        precondition(MediaFilter(order: .newest).apply(items).map(\.id) == ["2","1","3"])
        precondition(MediaFilter(order: .title).apply(items).map(\.id) == ["2","1","3"])
        let strict = MediaFilter(year: 2020, score: 7)
        var feed = CatalogFeed()
        feed.append([items[0]], filters: strict)
        precondition(feed.items.isEmpty && !feed.finished && feed.offset == 1)
        feed.append([items[0], items[1], items[1]], filters: strict)
        precondition(feed.items.map(\.id) == ["2"] && feed.offset == 4)
        feed.append([], filters: strict)
        precondition(feed.finished && feed.items.count == 1)
        var sorted = CatalogFeed()
        sorted.append([items[0]], filters: MediaFilter(order: .newest))
        sorted.append([items[1]], filters: MediaFilter(order: .newest))
        precondition(sorted.items.map(\.id) == ["2","1"])
        sorted.append([items[1]], filters: MediaFilter(order: .newest))
        precondition(sorted.finished)
        let sources = [
            Source(name: "Torrentio\n4k HDR", title: "👤 2 💾 7.1 GB", infoHash: "a", fileIdx: nil),
            Source(name: "1080p 3D", title: "👤 21 💾 263.34 MB", infoHash: "b", fileIdx: nil),
            Source(name: "DVD", title: nil, infoHash: "c", fileIdx: nil),
            Source(name: "2160p", title: "👤 0 💾 1,5 GB", infoHash: "d", fileIdx: nil)
        ]
        let row = Source(name: "Torrentio\n1080p", title: "Test.mkv\n👤 25 💾 1,5 GB ⚙️ Example", infoHash: "e", fileIdx: 1)
        precondition(row.sizeLabel == "1,5 GB" && row.formatLabel == "1080p")
        precondition(row.displayTitle == "Test.mkv\nExample")
        precondition(sources[2].displayTitle == sources[2].id)
        var filter = DownloadFilter()
        precondition(filter.apply(sources).map(\.infoHash) == ["b","a","d","c"])
        filter.quality = 2160
        filter.maxGB = 2
        precondition(filter.apply(sources).map(\.infoHash) == ["d"])
        filter.minimum = 1
        precondition(filter.apply(sources).isEmpty)
        filter.quality = 1080
        precondition(filter.apply(sources).map(\.infoHash) == ["b"])
        filter = DownloadFilter(order: .small)
        precondition(filter.apply(sources).map(\.infoHash) == ["b","d","a","c"])
    }
}
