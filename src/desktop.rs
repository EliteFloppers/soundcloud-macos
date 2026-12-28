use crate::{
    Event, Proxy,
    links::{Action, Transport},
    model::Player,
    settings::Settings,
};
use anyhow::{Context, Result};
use souvlaki::{
    MediaControlEvent, MediaControls, MediaMetadata, MediaPlayback, MediaPosition, PlatformConfig,
};
use std::{io::Cursor, time::Duration};
use tao::window::Window;
#[cfg(windows)]
use tray_icon::menu::CheckMenuItem;
use tray_icon::{
    MouseButton, TrayIcon, TrayIconBuilder, TrayIconEvent,
    menu::{Menu, MenuEvent, MenuItem, PredefinedMenuItem},
};

fn icon(size: u32) -> Result<ico::IconImage> {
    let dir = ico::IconDir::read(Cursor::new(include_bytes!("../Resources/SoundCloud.ico")))?;
    Ok(dir
        .entries()
        .iter()
        .min_by_key(|e| e.width().abs_diff(size))
        .context("empty icon")?
        .decode()?)
}
pub fn window_icon() -> Result<tao::window::Icon> {
    let i = icon(64)?;
    Ok(tao::window::Icon::from_rgba(
        i.rgba_data().to_vec(),
        i.width(),
        i.height(),
    )?)
}

pub struct Desktop {
    tray: TrayIcon,
    track: MenuItem,
    toggle: MenuItem,
    like: MenuItem,
    media: Option<MediaControls>,
    #[cfg(target_os = "macos")]
    _menu: Menu,
    #[cfg(target_os = "macos")]
    _dock: Menu,
}

fn item(id: &str, title: &str) -> MenuItem {
    MenuItem::with_id(id, title, true, None)
}

impl Desktop {
    pub fn new(proxy: Proxy, prefs: &Settings) -> Result<Self> {
        let i = icon(32)?;
        let tray_icon = tray_icon::Icon::from_rgba(i.rgba_data().to_vec(), i.width(), i.height())?;
        let track = item("track", "SoundCloud");
        let toggle = item("toggle", "Воспроизвести");
        let like = item("like", "Добавить в любимые");
        let menu = Menu::new();
        menu.append_items(&[
            &track,
            &PredefinedMenuItem::separator(),
            &toggle,
            &item("previous", "Предыдущий трек"),
            &item("next", "Следующий трек"),
            &like,
            &item("shuffle", "Перемешать"),
            &item("repeat", "Повтор"),
            &PredefinedMenuItem::separator(),
            &item("show", "Показать SoundCloud"),
        ])?;
        #[cfg(windows)]
        menu.append(&CheckMenuItem::with_id(
            "presence",
            "Передавать трек в Music Presence",
            true,
            prefs.presence,
            None,
        ))?;
        menu.append(&item("quit", "Выход"))?;
        #[cfg(target_os = "macos")]
        let main_menu = crate::macos::menu(prefs.show_tray)?;
        #[cfg(target_os = "macos")]
        crate::macos::dock(&menu);
        let tray = TrayIconBuilder::new()
            .with_icon(tray_icon)
            .with_menu(Box::new(menu.clone()))
            .with_tooltip("SoundCloud")
            .with_menu_on_left_click(cfg!(target_os = "macos"))
            .build()?;
        #[cfg(target_os = "macos")]
        tray.set_visible(prefs.show_tray)?;
        let events = proxy.clone();
        MenuEvent::set_event_handler(Some(std::sync::Arc::new(move |event: MenuEvent| {
            let _ = events.send_event(Event::Menu(event.id.0));
        })));
        TrayIconEvent::set_event_handler(Some(move |event: TrayIconEvent| {
            if matches!(
                event,
                TrayIconEvent::DoubleClick {
                    button: MouseButton::Left,
                    ..
                }
            ) {
                let _ = proxy.send_event(Event::Command(Action::Show));
            }
        }));
        Ok(Self {
            tray,
            track,
            toggle,
            like,
            media: None,
            #[cfg(target_os = "macos")]
            _menu: main_menu,
            #[cfg(target_os = "macos")]
            _dock: menu,
        })
    }
    #[cfg(target_os = "macos")]
    pub fn show_tray(&self, visible: bool) {
        let _ = self.tray.set_visible(visible);
    }

    pub fn update(&mut self, old: &Player, p: &Player, window: &Window, proxy: &Proxy) {
        let changed = old.has_track != p.has_track
            || old.title != p.title
            || old.artist != p.artist
            || old.artwork != p.artwork
            || old.duration != p.duration
            || old.url != p.url;
        if changed {
            let title = match (p.title.is_empty(), p.artist.is_empty()) {
                (true, _) => "SoundCloud".into(),
                (_, true) => p.title.clone(),
                _ => format!("{} — {}", p.title, p.artist),
            };
            let label = title.chars().take(56).collect::<String>();
            self.track.set_text(label.replace('&', "&&"));
            let _ = self.tray.set_tooltip(Some(&label));
        }
        if old.playing != p.playing || changed {
            self.toggle.set_text(if p.playing {
                "Пауза"
            } else {
                "Воспроизвести"
            });
        }
        if old.liked != p.liked || changed {
            self.like.set_text(if p.liked {
                "Убрать из любимых"
            } else {
                "Добавить в любимые"
            });
        }
        if !p.has_track {
            if let Some(mut media) = self.media.take() {
                let _ = media.set_playback(MediaPlayback::Stopped);
            }
            return;
        }
        if self.media.is_none() && changed {
            self.media = media_controls(window, proxy.clone())
                .map_err(|e| eprintln!("Media session: {e}"))
                .ok();
        }
        let Some(media) = &mut self.media else {
            return;
        };
        if changed {
            let _ = media.set_metadata(MediaMetadata {
                title: Some(&p.title),
                artist: Some(&p.artist),
                cover_url: (!p.artwork.is_empty()).then_some(p.artwork.as_str()),
                duration: (p.duration > 0.).then(|| Duration::from_secs_f64(p.duration)),
                ..Default::default()
            });
        }
        let progress = Some(MediaPosition(Duration::from_secs_f64(p.position)));
        let _ = media.set_playback(if p.playing {
            MediaPlayback::Playing { progress }
        } else {
            MediaPlayback::Paused { progress }
        });
    }
}

fn media_controls(_window: &Window, proxy: Proxy) -> Result<MediaControls> {
    #[cfg(windows)]
    let hwnd = {
        use tao::platform::windows::WindowExtWindows;
        Some(_window.hwnd() as *mut _)
    };
    #[cfg(target_os = "macos")]
    let hwnd = None;
    let mut controls = MediaControls::new(PlatformConfig {
        display_name: "SoundCloud",
        dbus_name: "soundcloud",
        hwnd,
    })?;
    controls.attach(move |event| {
        use MediaControlEvent as M;
        let action = match event {
            M::Play => Action::Transport(Transport::Play),
            M::Pause | M::Stop => Action::Transport(Transport::Pause),
            M::Toggle => Action::Transport(Transport::Toggle),
            M::Next => Action::Transport(Transport::Next),
            M::Previous => Action::Transport(Transport::Previous),
            M::SetPosition(MediaPosition(t)) => Action::Seek(t.as_secs_f64()),
            M::SetVolume(v) => Action::Volume(v),
            M::Raise => Action::Show,
            M::SetShuffle(value) => {
                let _ = proxy.send_event(Event::Shuffle(value));
                return;
            }
            _ => return,
        };
        let _ = proxy.send_event(Event::Command(action));
    })?;
    Ok(controls)
}
