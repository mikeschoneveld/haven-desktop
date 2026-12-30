use anyhow::{bail, Context, Result};
use librqbit::{
    AddTorrent, AddTorrentOptions, AddTorrentResponse, Session, SessionOptions,
    SessionPersistenceConfig,
};
use serde_json::{json, Value};
use std::{path::PathBuf, sync::Arc, time::Duration};
use tokio::io::{self, AsyncBufReadExt};

pub async fn run(folder: PathBuf, state: PathBuf) -> Result<()> {
    std::fs::create_dir_all(&folder)?;
    let session = Session::new_with_opts(
        folder,
        SessionOptions {
            persistence: Some(SessionPersistenceConfig::Json {
                folder: Some(state),
            }),
            ..Default::default()
        },
    )
    .await?;
    let mut lines = io::BufReader::new(io::stdin()).lines();
    let mut timer = tokio::time::interval(Duration::from_secs(1));
    loop {
        tokio::select! {
            line=lines.next_line()=> {
                let Some(line)=line? else {break};
                let session=session.clone();
                tokio::spawn(async move {
                    if let Err(e)=command(&session,&line).await {
                        println!("{}",json!({"error":format!("{e:#}")}));
                    }
                });
            }
            _=timer.tick()=>println!("{}",snapshot(&session)),
        }
    }
    session.stop().await;
    Ok(())
}

fn snapshot(session: &Session) -> Value {
    let rows = session.with_torrents(|items| {
        items
            .map(|(id, h)| {
                let s = h.stats();
                json!({"id":id,"name":h.name().unwrap_or_else(||format!("Torrent {id}")),
            "state":s.state,"done":s.progress_bytes,"total":s.total_bytes,"uploaded":s.uploaded_bytes,
            "finished":s.finished,
            "upload":s.live.as_ref().map(|l|l.upload_speed.mbps).unwrap_or_default(),
            "speed":s.live.as_ref().map(|l|l.download_speed.mbps).unwrap_or_default(),
            "livePeers":s.live.as_ref().map(|l|l.snapshot.peer_stats.live).unwrap_or_default(),
            "seenPeers":s.live.as_ref().map(|l|l.snapshot.peer_stats.seen).unwrap_or_default(),
            "eta":s.live.as_ref().and_then(|l|l.time_remaining.as_ref()).map(ToString::to_string),
            "error":s.error})
            })
            .collect::<Vec<_>>()
    });
    json!({"rows":rows})
}

fn trash_paths(session: &Arc<Session>, id: usize) -> Result<Vec<PathBuf>> {
    let details = librqbit::Api::new(session.clone(), None).api_torrent_details(id.into())?;
    let root = std::fs::canonicalize(details.output_folder)?;
    let handle = session.get(id.into()).context("Unknown torrent")?;
    if !handle.stats().finished {
        bail!("Only completed downloads can be moved to Trash");
    }
    let selected = handle.only_files();
    let mut paths = Vec::new();
    handle.with_metadata(|meta| -> Result<()> {
        for (i, file) in meta.file_infos.iter().enumerate() {
            if selected.as_ref().is_some_and(|ids| !ids.contains(&i)) {
                continue;
            }
            let path = root.join(&file.relative_filename);
            if !path.try_exists()? {
                continue;
            }
            let info = path.symlink_metadata()?;
            if !info.is_file()
                || path.canonicalize()? != path
                || !path.starts_with(&root)
                || info.len() != file.len
            {
                bail!("File changed or unsafe path: {}", path.display());
            }
            paths.push(path);
        }
        Ok(())
    })??;
    Ok(paths)
}

async fn command(session: &Arc<Session>, line: &str) -> Result<()> {
    let (action, value, index, folder): (String, String, Option<usize>, Option<String>) =
        serde_json::from_str(line)?;
    match action.as_str() {
        "remove" | "trash" => {
            let id: usize = value.parse()?;
            let files = if action == "trash" {
                trash_paths(session, id)?
            } else {
                Vec::new()
            };
            session.delete(id.into(), false).await?;
            println!("{}", json!({"trash":files}));
        }
        "pause" | "resume" => {
            let id: usize = value.parse()?;
            let handle = session.get(id.into()).context("Unknown torrent")?;
            if action == "pause" {
                session.pause(&handle).await?
            } else {
                session.unpause(&handle).await?
            }
        }
        "add" => {
            let torrent = if value.starts_with("magnet:?") {
                AddTorrent::from_url(value)
            } else if value.to_lowercase().ends_with(".torrent") {
                AddTorrent::from_local_filename(&value)?
            } else {
                bail!("Use a magnet link or .torrent file")
            };
            if let Some(path) = &folder {
                let dir = std::path::Path::new(path);
                if !dir.is_absolute() || !dir.is_dir() {
                    bail!("Download folder unavailable: {path}");
                }
            }
            let options = AddTorrentOptions {
                output_folder: folder,
                only_files: index.map(|i| vec![i]),
                ..Default::default()
            };
            if let AddTorrentResponse::AlreadyManaged(_, handle) =
                session.add_torrent(torrent, Some(options)).await?
            {
                if let (Some(i), Some(mut files)) = (index, handle.only_files()) {
                    handle.wait_until_initialized().await?;
                    files.push(i);
                    session
                        .update_only_files(&handle, &files.into_iter().collect())
                        .await?;
                }
            }
            println!("{}", json!({"added":true}));
        }
        _ => bail!("Unknown action"),
    }
    Ok(())
}

#[tokio::test]
async fn local_controls() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let session = Session::new_with_opts(
        dir.path().into(),
        SessionOptions {
            disable_dht: true,
            ..Default::default()
        },
    )
    .await?;
    assert!(command(&session, r#"["add","/etc/passwd",null,null]"#)
        .await
        .is_err());
    let dest = dir.path().join("Haven Movies");
    let add = json!(["add", "test.torrent", 0, dest]).to_string();
    assert!(command(&session, &add).await.is_err());
    std::fs::create_dir(&dest)?;
    command(&session, &add).await?;
    let id = snapshot(&session)["rows"][0]["id"].as_u64().unwrap() as usize;
    session
        .get(id.into())
        .unwrap()
        .wait_until_initialized()
        .await?;
    assert!(dest.join("test.bin").exists());
    assert_eq!(session.get(id.into()).unwrap().only_files(), Some(vec![0]));
    for (action, expected) in [("pause", "paused"), ("resume", "live")] {
        command(
            &session,
            &json!([action, &id.to_string(), null, null]).to_string(),
        )
        .await?;
        assert_eq!(snapshot(&session)["rows"][0]["state"], expected);
    }
    assert!(trash_paths(&session, id).is_err());
    command(
        &session,
        &json!(["remove", id.to_string(), null, null]).to_string(),
    )
    .await?;
    assert!(session.get(id.into()).is_none());
    assert!(dest.join("test.bin").exists());
    std::fs::write(dest.join("test.bin"), vec![b'a'; 32768])?;
    let complete = session
        .add_torrent(
            AddTorrent::from_local_filename("test.torrent")?,
            Some(AddTorrentOptions {
                overwrite: true,
                output_folder: Some(dest.to_string_lossy().into_owned()),
                ..Default::default()
            }),
        )
        .await?
        .into_handle()
        .unwrap();
    complete.wait_until_initialized().await?;
    assert_eq!(
        trash_paths(&session, complete.id())?,
        vec![dest.canonicalize()?.join("test.bin")]
    );
    std::fs::write(dest.join("test.bin"), b"changed")?;
    assert!(trash_paths(&session, complete.id()).is_err());
    session.stop().await;
    Ok(())
}
