//! Optional compatibility with the Music Presence reader. No credentials or library data.
use crate::{model::Player, settings};
use serde_json::{Value, json};
use std::{fs, path::Path, sync::mpsc, thread, time::Duration};
use time::{OffsetDateTime, format_description::well_known::Rfc3339};

pub struct Publisher {
    sender: Option<mpsc::Sender<Option<Value>>>,
    worker: Option<thread::JoinHandle<()>>,
}

fn timestamp() -> String {
    OffsetDateTime::now_utc()
        .format(&Rfc3339)
        .unwrap_or_default()
}
fn snapshot(p: &Player) -> Option<Value> {
    p.has_track.then(|| {
        json!({
            "version": 1, "pid": std::process::id(), "observedAt": timestamp(),
            "state": { "hasTrack": true, "playing": p.playing, "title": p.title, "artist": p.artist,
                "artwork": p.artwork, "url": p.url, "position": p.position, "duration": p.duration }
        })
    })
}
impl Publisher {
    pub fn start(dir: &Path) -> std::io::Result<Self> {
        let path = dir.join("presence-v1.json");
        let (sender, receiver) = mpsc::channel::<Option<Value>>();
        let worker = thread::Builder::new()
            .name("music-presence".into())
            .spawn(move || {
                let mut last = None;
                let _ = fs::remove_file(&path);
                loop {
                    let result = if last.is_some() {
                        receiver.recv_timeout(Duration::from_secs(3))
                    } else {
                        receiver
                            .recv()
                            .map_err(|_| mpsc::RecvTimeoutError::Disconnected)
                    };
                    match result {
                        Ok(value) => last = value,
                        Err(mpsc::RecvTimeoutError::Timeout) => (),
                        Err(mpsc::RecvTimeoutError::Disconnected) => break,
                    }
                    if let Some(ref mut value) = last {
                        value["updatedAt"] = timestamp().into();
                        let _ = settings::save(&path, value);
                    } else {
                        let _ = fs::remove_file(&path);
                    }
                }
                let _ = fs::remove_file(&path);
            })?;
        Ok(Self {
            sender: Some(sender),
            worker: Some(worker),
        })
    }
    pub fn publish(&self, state: &Player) {
        if let Some(sender) = &self.sender {
            let _ = sender.send(snapshot(state));
        }
    }
}
impl Drop for Publisher {
    fn drop(&mut self) {
        self.sender.take();
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exports_only_track_metadata_and_stops_on_shutdown() {
        let path = tempfile::tempdir().unwrap();
        let file = path.path().join("presence-v1.json");
        let publisher = Publisher::start(path.path()).unwrap();
        let state = Player {
            has_track: true,
            title: "Трек".into(),
            ..Default::default()
        };
        let data = snapshot(&state).unwrap();
        assert_eq!(data["state"].as_object().unwrap().len(), 8);
        assert!(snapshot(&Player::default()).is_none());
        publisher.publish(&state);
        for _ in 0..100 {
            if file.exists() {
                break;
            }
            thread::sleep(Duration::from_millis(20));
        }
        let value: Value = serde_json::from_slice(&fs::read(&file).unwrap()).unwrap();
        assert_eq!(value["state"]["title"], "Трек");
        assert!(value["updatedAt"].is_string());
        drop(publisher);
        assert!(!file.exists());
    }
}
