mod ui;
use anyhow::{ensure, Context, Result};
use librqbit::{AddTorrent, Session};
use std::{env, io::IsTerminal, path::PathBuf, time::Duration};
use tokio::io::{self, AsyncWriteExt};

const USAGE: &str =
    "webtorrent-rs ui\nwebtorrent-rs <download|stream> <magnet-link|bestand.torrent> <opslagmap>";

#[tokio::main]
async fn main() -> Result<()> {
    let args: Vec<_> = env::args().skip(1).collect();
    if args.is_empty() || args == ["ui"] {
        let status = std::process::Command::new("sh")
            .current_dir(env!("CARGO_MANIFEST_DIR"))
            .arg("build-app.sh")
            .arg(env::current_exe()?)
            .status()?;
        ensure!(status.success(), "Haven kon niet starten");
        return Ok(());
    }
    if let [mode, folder, state] = args.as_slice() {
        if mode == "engine" {
            return ui::run(folder.into(), state.into()).await;
        }
    }
    if args == ["--help"] {
        println!("{USAGE}");
        return Ok(());
    }
    let [mode, source, folder] = args.as_slice() else {
        anyhow::bail!("{USAGE}");
    };
    ensure!(matches!(mode.as_str(), "download" | "stream"), "{USAGE}");
    ensure!(
        mode != "stream" || !std::io::stdout().is_terminal(),
        "Stuur de stream naar een speler, bijvoorbeeld met | mpv -"
    );
    let torrent = AddTorrent::from_cli_argument(source)?;
    let session = Session::new(PathBuf::from(folder)).await?;
    let result = tokio::select! {
        result = transfer(&session, torrent, mode, None, io::stdout()) => result,
        signal = tokio::signal::ctrl_c() => {
            signal?;
            Err(anyhow::anyhow!("Afgebroken"))
        }
    };
    session.stop().await;
    result
}

async fn transfer(
    session: &std::sync::Arc<Session>,
    torrent: AddTorrent<'_>,
    mode: &str,
    options: Option<librqbit::AddTorrentOptions>,
    mut output: impl io::AsyncWrite + Unpin,
) -> Result<()> {
    eprintln!("Torrent laden…");
    let handle = session
        .add_torrent(torrent, options)
        .await?
        .into_handle()
        .context("Geen torrent geladen")?;
    handle.wait_until_initialized().await?;
    if mode == "stream" {
        let (index, path) = handle
            .with_metadata(|meta| {
                meta.file_infos
                    .iter()
                    .enumerate()
                    .max_by_key(|(_, file)| file.len)
                    .map(|(index, file)| (index, file.relative_filename.clone()))
            })?
            .context("Lege torrent")?;
        eprintln!("Streamen van {}", path.display());
        let mut stream = handle.stream(index)?;
        io::copy(&mut stream, &mut output).await?;
        output.flush().await?;
    } else {
        let mut timer = tokio::time::interval(Duration::from_secs(2));
        loop {
            tokio::select! {
                result = handle.wait_until_completed() => break result?,
                _ = timer.tick() => eprintln!("{}", handle.stats()),
            }
        }
        eprintln!("Download voltooid.");
    }
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn local_transfer() -> Result<()> {
    use librqbit::{AddTorrentOptions, SessionOptions};
    let torrent = || AddTorrent::from_bytes(&include_bytes!("../test.torrent")[..]);
    let local = || SessionOptions {
        disable_dht: true,
        ..Default::default()
    };
    let source = tempfile::tempdir()?;
    let data = vec![b'a'; 32768];
    std::fs::write(source.path().join("test.bin"), &data)?;
    let seed = Session::new_with_opts(
        source.path().into(),
        SessionOptions {
            listen_port_range: Some(44000..44100),
            ..local()
        },
    )
    .await?;
    seed.add_torrent(
        torrent(),
        Some(AddTorrentOptions {
            overwrite: true,
            ..Default::default()
        }),
    )
    .await?
    .into_handle()
    .unwrap()
    .wait_until_completed()
    .await?;
    let peer = ([127, 0, 0, 1], seed.tcp_listen_port().unwrap()).into();
    for mode in ["stream", "download"] {
        let dest = tempfile::tempdir()?;
        let client = Session::new_with_opts(dest.path().into(), local()).await?;
        let mut bytes = Vec::new();
        let options = AddTorrentOptions {
            initial_peers: Some(vec![peer]),
            ..Default::default()
        };
        tokio::time::timeout(
            Duration::from_secs(15),
            transfer(&client, torrent(), mode, Some(options), &mut bytes),
        )
        .await??;
        if mode == "stream" {
            assert_eq!(bytes, data);
        }
        assert_eq!(std::fs::read(dest.path().join("test.bin"))?, data);
        client.stop().await;
    }
    seed.stop().await;
    Ok(())
}
