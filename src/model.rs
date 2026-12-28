use crate::{
    links::{self, Action},
    settings::Adjustment,
};
use serde::{Deserialize, Serialize};

/// The remote renderer is only allowed to report playback data and focus/keyboard events.
/// It never gets the desktop UI's IPC handler.
#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum PageEvent {
    State {
        state: Player,
    },
    Library {
        items: Vec<Entry>,
        error: Option<String>,
    },
    Equalizer {
        status: AudioStatus,
    },
    Ready,
    Location,
    Click,
    Shortcut {
        key: Key,
    },
}
#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum AudioStatus {
    #[default]
    Ready,
    Active,
    Restricted,
    Unsupported,
    Waiting,
}
#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub struct Player {
    pub has_track: bool,
    pub playing: bool,
    pub title: String,
    pub artist: String,
    pub artwork: String,
    pub url: String,
    pub artist_url: String,
    pub position: f64,
    pub duration: f64,
    pub volume: f64,
    pub muted: bool,
    pub shuffle: bool,
    pub repeat: String,
    pub liked: bool,
    pub queue_visible: bool,
}

impl Default for Player {
    fn default() -> Self {
        Self {
            has_track: false,
            playing: false,
            title: String::new(),
            artist: String::new(),
            artwork: String::new(),
            url: String::new(),
            artist_url: String::new(),
            position: 0.,
            duration: 0.,
            volume: 1.,
            muted: false,
            shuffle: false,
            repeat: "none".into(),
            liked: false,
            queue_visible: false,
        }
    }
}

impl Player {
    pub fn validated(mut self) -> Self {
        self.volume = self.volume.clamp(0., 1.);
        if !self.has_track {
            return Self {
                volume: self.volume,
                muted: self.muted,
                ..Default::default()
            };
        }
        self.duration = self.duration.clamp(0., 604800.);
        self.position = self.position.clamp(
            0.,
            if self.duration > 0. {
                self.duration
            } else {
                604800.
            },
        );
        for field in [&mut self.url, &mut self.artist_url] {
            if !links::web_url(field).is_some_and(|u| links::is_main(&u)) {
                field.clear();
            }
        }
        if !links::artwork_url(&self.artwork) {
            self.artwork.clear();
        }
        self.title = self.title.chars().take(512).collect();
        self.artist = self.artist.chars().take(512).collect();
        if !matches!(self.repeat.as_str(), "one" | "all") {
            self.repeat = "none".into();
        }
        self
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Entry {
    pub title: String,
    pub url: String,
    #[serde(default)]
    pub owner: String,
    #[serde(default)]
    pub artwork: String,
    #[serde(default)]
    pub kind: String,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Filter {
    #[default]
    All,
    Playlists,
    Albums,
}

#[derive(Default, Debug)]
pub struct Library {
    entries: Vec<Entry>,
    pub filter: Filter,
    pub query: String,
}
impl Library {
    pub fn replace(&mut self, entries: Vec<Entry>) {
        self.entries = entries
            .into_iter()
            .filter_map(|mut entry| {
                if entry.title.trim().is_empty()
                    || !links::web_url(&entry.url).is_some_and(|u| links::is_main(&u))
                {
                    return None;
                }
                if !links::artwork_url(&entry.artwork) {
                    entry.artwork.clear();
                }
                Some(entry)
            })
            .take(200)
            .collect();
    }
    pub fn visible(&self) -> Vec<&Entry> {
        let query = self.query.trim().to_lowercase();
        self.entries
            .iter()
            .filter(|entry| {
                let album = entry.kind == "album";
                let matches = match self.filter {
                    Filter::Albums => album,
                    Filter::Playlists => !album,
                    Filter::All => true,
                };
                matches
                    && (query.is_empty()
                        || entry.title.to_lowercase().contains(&query)
                        || entry.owner.to_lowercase().contains(&query))
            })
            .collect()
    }
    pub fn show_likes(&self) -> bool {
        !matches!(self.filter, Filter::Albums)
            && "любимые треки плейлист".contains(&self.query.trim().to_lowercase())
    }
}

#[derive(Clone, Copy, Default, Debug, Deserialize, PartialEq)]
pub struct Bounds {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Bounds {
    pub fn valid(self) -> bool {
        [self.x, self.y].iter().all(|v| (0.0..=32768.).contains(v))
            && [self.width, self.height]
                .iter()
                .all(|v| (1.0..=32768.).contains(v))
    }
}
impl From<Bounds> for wry::Rect {
    fn from(b: Bounds) -> Self {
        Self {
            position: wry::dpi::LogicalPosition::new(b.x, b.y).into(),
            size: wry::dpi::LogicalSize::new(b.width, b.height).into(),
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum UiEvent {
    Ready,
    Layout { site: Bounds, panel: Bounds },
    Command { command: Action },
    Shortcut { key: Key },
    Library { filter: Filter, query: String },
    Window { action: WindowAction },
    Resize { edge: String },
    Details { visible: bool },
    ToggleEqualizer,
    Dismiss,
    Adjust { edit: Adjustment },
}
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum WindowAction {
    Minimize,
    Maximize,
    Close,
    Drag,
    Quit,
    Fullscreen,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Key {
    pub code: String,
    #[serde(default)]
    pub alt: bool,
}
impl Key {
    pub fn action(&self) -> Option<Action> {
        use crate::links::Transport::*;
        use Action::*;
        let command = match self.code.as_str() {
            "ArrowRight" if self.alt => Transport(Next),
            "ArrowLeft" if self.alt => Transport(Previous),
            "KeyP" => Transport(Toggle),
            "KeyL" => Transport(Like),
            "KeyO" => FocusLink,
            "KeyF" => FocusSearch,
            "KeyR" => Reload,
            "KeyJ" => Current,
            "KeyU" => Navigate("/upload".into()),
            "Comma" => Navigate("/settings".into()),
            "BracketLeft" => Back,
            "BracketRight" => Forward,
            "Digit0" | "Numpad0" => Zoom(0),
            "Equal" | "NumpadAdd" => Zoom(1),
            "Minus" | "NumpadSubtract" => Zoom(-1),
            digits => {
                let section = digits
                    .strip_prefix("Digit")?
                    .parse::<usize>()
                    .ok()?
                    .checked_sub(1)?;
                let sections = if cfg!(target_os = "macos") {
                    [
                        "/discover",
                        "/feed",
                        "/you",
                        "/you/likes",
                        "/you/sets",
                        "/you/albums",
                        "/you/following",
                        "/you/history",
                    ]
                } else {
                    [
                        "/discover",
                        "/feed",
                        "/you/likes",
                        "/you/following",
                        "/you/history",
                        "/you/likes",
                        "/you/sets",
                        "/you/albums",
                    ]
                };
                Navigate((*sections.get(section)?).into())
            }
        };
        Some(command)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn invalid_page_messages_cannot_issue_desktop_commands() {
        for json in [
            r#"{"type":"window","action":"quit"}"#,
            r#"{"type":"command","command":{"type":"open","value":"file:///secret"}}"#,
        ] {
            assert!(serde_json::from_str::<PageEvent>(json).is_err());
        }
        let player: Player = serde_json::from_str(r#"{"hasTrack":true,"volume":1.4,"position":35,"duration":20,"artwork":"file:///secret","url":"https://example.org"}"#).unwrap();
        let player = player.validated();
        assert!(player.artwork.is_empty() && player.url.is_empty());
        assert_eq!((player.volume, player.position), (1., 20.));
    }
    #[test]
    fn empty_snapshot_clears_track_but_keeps_volume() {
        let state = Player {
            title: "stale".into(),
            muted: true,
            volume: 0.2,
            ..Default::default()
        }
        .validated();
        assert_eq!(
            (state.title.as_str(), state.volume, state.muted),
            ("", 0.2, true)
        );
    }
    #[test]
    fn library_uses_both_search_and_filter() {
        let entries = serde_json::from_str(r#"[{"title":"Любимый","owner":"Имя","kind":"album","url":"https://soundcloud.com/a/sets/b"},{"title":"Test","url":"https://soundcloud.com/a/sets/c"},{"title":"Bad","url":"file:///tmp"}]"#).unwrap();
        let mut library = Library::default();
        library.replace(entries);
        assert_eq!(library.visible().len(), 2);
        library.query = "иМя".into();
        assert_eq!(library.visible()[0].title, "Любимый");
        library.filter = Filter::Playlists;
        assert!(library.visible().is_empty());
        library.query.clear();
        assert!(library.show_likes());
        assert_eq!(library.visible()[0].title, "Test");
    }
}
