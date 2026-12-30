<p align="center">
  <img src="assets/haven-icon.png" alt="Haven sailboat logo" width="128">
</p>

<h1 align="center">Haven Desktop</h1>

<p align="center">A native macOS torrent client with a SwiftUI interface and a Rust download engine.<br>Browse movie and TV catalogs, inspect torrent sources, and send downloads to folders you choose.</p>

<p align="center"><a href="https://github.com/mikeschoneveld/haven-desktop/releases"><img src="https://img.shields.io/github/v/release/mikeschoneveld/haven-desktop?label=Download%20for%20macOS" alt="macOS prerelease"></a></p>

> Haven is a client. It does not host or provide media files. You are responsible for choosing lawful sources and respecting copyright in your location.

## Screenshots

The screenshots below show the populated movie and TV show catalogs, filtered by genre.

<p align="center">
  <img src="screenshots/action-catalog.png" alt="Haven movie catalog filtered to Action, with a populated poster grid" width="100%">
</p>

<p align="center">
  <img src="screenshots/tv-crime.png" alt="Haven TV show catalog filtered to Crime, with a populated poster grid" width="100%">
</p>


## Features

- Native macOS interface for movies, TV shows, and downloads
- Catalog search by title or IMDb ID, with genre, year, rating, and sort filters
- Automatic catalog pagination while scrolling
- Torrent source filters for resolution, seeders, and file size
- Movie and episode details, posters, and source metadata
- Separate destinations for movies, TV shows, and other torrents
- Open `.torrent` files and `magnet:` links with Haven
- Pause, resume, and remove downloads
- Optional removal of completed files to the macOS Trash
- Rust BitTorrent engine built on [`librqbit`](https://github.com/ikatson/rqbit)

Catalog metadata comes from Cinemeta. Torrent source listings come from the Torrentio Stremio add-on. Those services are external and can change or become unavailable. Haven does not bundle them or guarantee source availability.

## Download

Download the Apple Silicon build from [GitHub Releases](https://github.com/mikeschoneveld/haven-desktop/releases). Unzip `Haven-macos-arm64.zip` and move `Haven.app` to Applications. Intel Macs are not supported by this build.

Release builds are currently unsigned and not notarized. macOS may show a security warning on first launch. A signed and notarized release needs an Apple Developer account and its credentials configured for the release workflow.

## Requirements

- macOS
- Xcode Command Line Tools, including Swift
- Rust and Cargo

Install the Xcode Command Line Tools if needed:

```sh
xcode-select --install
```

Install Rust through [rustup](https://rustup.rs/) if it is not already available.

## Build and run

From the repository directory, build the release engine and macOS app:

```sh
sh build-app.sh
```

The script builds `Haven.app` and opens it. To run the app with a debug engine during development:

```sh
cargo run
```

To build just the Rust engine:

```sh
cargo build --release --locked
```

## Use

Choose **Movies** or **TV Shows**, then search by title or IMDb ID. Select a catalog item to view its details and available sources. For TV shows, choose a season and episode. Use the source filters to narrow results, then select **Download**.

A source without a selected file downloads the full torrent. Completed torrents continue seeding while Haven is running until paused or removed. Peers in a torrent swarm can see your IP address.

Open **Download folders** with `⌘,` to choose where movies, TV shows, and other downloads are saved. By default, Haven uses `~/Downloads/Haven/Movies`, `~/Downloads/Haven/TV`, and `~/Downloads/Haven`. Folder changes apply to new downloads. Point your media player or library manager at those folders if you want it to find the files automatically.

When opening a `.torrent` file or magnet link, choose a destination and start the download. In **Downloads**, remove a torrent to stop it in Haven. For completed torrents, Haven can also move the selected files to the macOS Trash.

## Command-line engine

The Rust client supports ordinary BitTorrent peers. WebRTC and browser peers are not supported.

Download a torrent into a dedicated folder:

```sh
cargo run -- download ./example.torrent ./downloads
```

Stream the largest file to a player that accepts standard input, such as `mpv`:

```sh
cargo run -- stream ./example.torrent ./stream-cache | mpv -
```

A full magnet link can be used in place of the torrent file. Quote it in the shell. The client stores downloaded data on disk, including during streaming. Seeking through a pipe is limited. The command exits when the transfer or stream ends, or when interrupted with `Ctrl+C`.

## Tests

Run the Rust test suite:

```sh
cargo test --locked
```

Run the Swift catalog checks after building the app:

```sh
swiftc src/Catalog.swift tests/CatalogCheck.swift -o target/catalog-check
./target/catalog-check
```

## Data and privacy

The app stores its torrent session under `~/Library/Application Support/Haven`. Search terms and catalog requests go to Cinemeta. Opening a title requests source listings from Torrentio. Poster images are fetched from the image service referenced by catalog metadata. Torrent peers can see your IP address during transfers.

## License

No license has been assigned yet. All rights remain with their respective owners until a license is added.
