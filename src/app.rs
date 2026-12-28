use crate::{
    Event, Profile, Proxy,
    desktop::Desktop,
    links::{self, Action, Transport},
    model::{AudioStatus, Library, PageEvent, Player, UiEvent, WindowAction},
    settings::{Adjustment, Equalizer, MANUAL, PRESETS, Settings},
    views::Views,
};
use anyhow::{Context, Result};
use serde_json::{Value, json};
use std::{
    collections::VecDeque,
    time::{Duration, Instant},
};
use tao::{
    event_loop::EventLoopWindowTarget,
    window::{Fullscreen, ResizeDirection, Window},
};
use url::Url;

const REFRESH: Duration = Duration::from_secs(300);
const SAVE_DELAY: Duration = Duration::from_millis(250);

pub struct App {
    pub views: Views,
    pub quit: bool,
    desktop: Option<Desktop>,
    profile: Profile,
    proxy: Proxy,
    prefs: Settings,
    eq: Equalizer,
    audio_status: AudioStatus,
    player: Player,
    library: Library,
    page_ready: bool,
    pending: VecDeque<Action>,
    refresh: Instant,
    save_settings: Option<Instant>,
    save_eq: Option<Instant>,
    apply_eq: Option<Instant>,
    #[cfg(windows)]
    publisher: Option<crate::presence::Publisher>,
}

impl App {
    pub fn new(
        target: &EventLoopWindowTarget<Event>,
        proxy: Proxy,
        window: Window,
        profile: Profile,
        initial: Option<Action>,
    ) -> Result<Self> {
        let prefs = Settings::load(&profile.dir);
        let eq = Equalizer::load(&profile.dir);
        let start = profile.fixture.as_deref().unwrap_or(&prefs.last_url);
        let views = Views::create(
            target,
            window,
            proxy.clone(),
            &profile.dir,
            start,
            &eq,
            profile.fixture.clone(),
        )
        .context("Проверь установку системного веб-браузера (WebView2 в Windows)")?;
        let _ = views.site.zoom(prefs.zoom);
        #[cfg(all(windows, debug_assertions, feature = "desktop-tests"))]
        if profile.isolated
            && profile.fixture.is_some()
            && std::env::var_os("SCD_TEST_DRIVER").is_some()
        {
            crate::driver::start(proxy.clone())?;
        }
        let desktop = Desktop::new(proxy.clone(), &prefs)
            .map_err(|e| eprintln!("Tray: {e:#}"))
            .ok();
        #[cfg(windows)]
        let publisher = if prefs.presence {
            crate::presence::Publisher::start(&profile.dir).ok()
        } else {
            None
        };
        Ok(Self {
            views,
            quit: false,
            desktop,
            profile,
            proxy,
            prefs,
            eq,
            player: Player::default(),
            library: Library::default(),
            audio_status: AudioStatus::Ready,
            page_ready: false,
            pending: initial.into_iter().collect(),
            refresh: Instant::now() + REFRESH,
            save_settings: None,
            save_eq: None,
            apply_eq: None,
            #[cfg(windows)]
            publisher,
        })
    }

    #[cfg(windows)]
    pub fn isolated(&self) -> bool {
        self.profile.isolated
    }

    pub fn tick(&mut self) -> Instant {
        let now = Instant::now();
        if now >= self.refresh {
            self.refresh_library();
        }
        if self.apply_eq.is_some_and(|t| now >= t) {
            self.apply_eq = None;
            self.views.apply_eq(&self.eq);
        }
        if self.save_eq.is_some_and(|t| now >= t) {
            self.flush_eq();
        }
        if self.save_settings.is_some_and(|t| now >= t) {
            self.flush_settings();
        }
        [
            self.apply_eq,
            self.save_eq,
            self.save_settings,
            Some(self.refresh),
        ]
        .into_iter()
        .flatten()
        .min()
        .unwrap_or(now + REFRESH)
    }
    fn changed(&mut self) {
        self.save_settings = Some(Instant::now() + SAVE_DELAY);
    }
    fn flush_settings(&mut self) {
        if self.save_settings.take().is_some() && self.prefs.save(&self.profile.dir).is_err() {
            self.notice("Не удалось сохранить настройки приложения");
        }
    }
    fn flush_eq(&mut self) {
        if self.save_eq.take().is_some() && self.eq.save(&self.profile.dir).is_err() {
            self.views
                .send_panel("error", json!("Не удалось сохранить настройки эквалайзера"));
        }
    }
    pub fn shutdown(&mut self) {
        self.flush_eq();
        self.flush_settings();
        #[cfg(windows)]
        {
            self.publisher.take();
        }
        self.desktop.take();
    }
    fn notice(&self, text: &str) {
        self.views.send("notice", json!(text));
    }
    pub fn hide(&mut self) {
        if cfg!(windows) && self.desktop.is_none() {
            self.quit = true;
            return;
        }
        self.views.login.close();
        let _ = self.views.set_panel(false);
        self.views.window.set_visible(false);
        self.flush_settings();
        self.flush_eq();
    }
    pub fn close_login(&mut self) {
        self.views.login.close();
        self.views.restore();
        self.refresh_library();
    }
    fn refresh_library(&mut self) {
        self.refresh = Instant::now() + REFRESH;
        if self.page_ready {
            self.transport(Transport::LoadLibrary);
        }
    }
    pub fn refresh_if_needed(&mut self) {
        if self.page_ready
            && self.refresh.saturating_duration_since(Instant::now()) <= Duration::from_secs(240)
        {
            self.refresh_library();
        }
    }
    fn update_navigation(&mut self) {
        let site = &self.views.site;
        let url = site.url().ok().filter(|url| links::can_restore(url));
        self.views.send(
            "navigation",
            json!({
                "url": url.as_deref().unwrap_or_default(),
                "back": site.can_go_back().unwrap_or(false),
                "forward": site.can_go_forward().unwrap_or(false)
            }),
        );
        if let Some(url) = url.filter(|s| s != &self.prefs.last_url) {
            self.prefs.last_url = url;
            self.changed();
        }
    }
    fn update_player(&mut self, state: Player) {
        let p = state.validated();
        if self.profile.fixture.is_none()
            && let Some(desktop) = self.desktop.as_mut()
        {
            desktop.update(&self.player, &p, &self.views.window, &self.proxy);
        }
        #[cfg(windows)]
        if let Some(publisher) = &self.publisher {
            publisher.publish(&p);
        }
        self.player = p;
        self.views.send("state", json!(self.player));
    }
    fn library(&self) {
        self.views.send(
            "library",
            json!({"items":self.library.visible(),"likes":self.library.show_likes()}),
        );
    }
    fn panel_state(&self) {
        let names: Vec<_> = std::iter::once(MANUAL)
            .chain(PRESETS.iter().map(|(name, _)| *name))
            .chain(self.eq.saved_presets.keys().map(String::as_str))
            .collect();
        self.views
            .send_panel("settings", json!({"eq":self.eq,"names":names}));
        self.views.send_panel("status", json!(self.audio_status));
    }
    fn adjust(&mut self, edit: Adjustment) {
        let live = matches!(edit, Adjustment::SetGains(_));
        if let Err(reason) = self.eq.adjust(edit) {
            self.views.send_panel("error", json!(reason));
            return;
        }
        self.views.send("eqEnabled", json!(self.eq.enabled));
        if !live {
            self.panel_state();
        }
        self.apply_eq
            .get_or_insert(Instant::now() + Duration::from_millis(30));
        self.save_eq = Some(Instant::now() + SAVE_DELAY);
    }
    fn transport(&self, t: Transport) {
        if let Ok(Value::String(key)) = serde_json::to_value(t) {
            self.views.bridge(&key, Value::Null);
        }
    }
    fn navigate(&self, url: Url) {
        if links::is_main(&url) && self.page_ready && self.views.is_player() {
            let path = links::site_path(&url);
            if links::relative(path).is_some() {
                self.views.bridge("navigate", json!(path));
            }
        } else {
            let _ = self.views.site.load_url(url.as_str());
        }
    }
    fn action(&mut self, action: Action) {
        match action {
            Action::Show => self.views.restore(),
            Action::Transport(t) => self.transport(t),
            Action::Volume(v) if v.is_finite() => {
                self.views.bridge("setVolume", json!(v.clamp(0., 1.)))
            }
            Action::Seek(t) if t.is_finite() && self.player.duration > 0. => self
                .views
                .bridge("seek", json!(t.clamp(0., self.player.duration))),
            Action::Seek(_) | Action::Volume(_) => (),
            Action::Search(query) => {
                let q = query.trim();
                if q.is_empty() {
                    return;
                }
                self.views.send("query", json!(q));
                if self.page_ready && self.views.is_player() {
                    self.views.bridge("search", json!(q));
                } else if let Ok(url) =
                    Url::parse_with_params("https://soundcloud.com/search", &[("q", q)])
                {
                    self.navigate(url);
                }
            }
            Action::Navigate(path) => {
                if let Some(url) = links::relative(&path) {
                    self.navigate(url);
                }
            }
            Action::Open(input) => {
                if let Some(url) = links::user_link(&input) {
                    self.views.send("query", json!(""));
                    self.navigate(url);
                } else {
                    self.notice("Укажи ссылку на soundcloud.com или on.soundcloud.com");
                }
            }
            Action::Current | Action::Artist => {
                let raw = if action == Action::Artist {
                    &self.player.artist_url
                } else {
                    &self.player.url
                };
                if let Some(url) = links::user_link(raw) {
                    self.navigate(url);
                }
            }
            Action::FocusSearch | Action::FocusLink => {
                self.views.restore();
                let _ = self.views.shell.focus();
                self.views.send(
                    "focus",
                    json!(if action == Action::FocusLink {
                        "link"
                    } else {
                        "search"
                    }),
                );
            }
            Action::Zoom(delta) => {
                let zoom = match delta.cmp(&0) {
                    std::cmp::Ordering::Equal => 1.,
                    std::cmp::Ordering::Greater => (self.prefs.zoom * 1.1).min(3.),
                    std::cmp::Ordering::Less => (self.prefs.zoom / 1.1).max(0.5),
                };
                if self.views.site.zoom(zoom).is_ok() {
                    self.prefs.zoom = zoom;
                    self.changed();
                }
            }
            Action::Back => {
                let _ = self.views.site.go_back();
            }
            Action::Forward => {
                let _ = self.views.site.go_forward();
            }
            Action::Reload => {
                let _ = self.views.site.reload();
            }
        }
    }
    fn launch(&mut self, action: Action) {
        self.views.restore();
        if self.page_ready || matches!(action, Action::Show | Action::Open(_) | Action::Navigate(_))
        {
            self.action(action);
        } else if self.pending.len() < 32 {
            self.pending.push_back(action);
        }
    }
    fn window(&mut self, action: WindowAction) {
        let window = &self.views.window;
        match action {
            WindowAction::Minimize => window.set_minimized(true),
            WindowAction::Maximize => window.set_maximized(!window.is_maximized()),
            WindowAction::Close => self.hide(),
            WindowAction::Drag => {
                let _ = window.drag_window();
            }
            WindowAction::Quit => self.quit = true,
            WindowAction::Fullscreen => window.set_fullscreen(if window.fullscreen().is_some() {
                None
            } else {
                Some(Fullscreen::Borderless(None))
            }),
        }
    }

    fn ui(&mut self, panel: bool, msg: UiEvent) {
        // WKWebView has no CDP endpoint. Drive the same local controls in an
        // isolated debug build with a fixed, bundled script and loopback player.
        #[cfg(debug_assertions)]
        if matches!(msg, UiEvent::Ready)
            && self.profile.fixture.is_some()
            && std::env::var_os("SCD_TEST_UI").is_some()
        {
            let view = if panel {
                self.views.panel.as_ref()
            } else {
                Some(&self.views.shell)
            };
            if let Some(view) = view {
                eprintln!("Test UI ready (equalizer = {panel})");
                let _ = view.evaluate_script(include_str!("../Tests/roundtrip.js"));
            }
        }
        match msg {
            UiEvent::Ready if panel => self.panel_state(),
            UiEvent::Ready => {
                self.views.send(
                    "setup",
                    json!({"details":self.prefs.show_details,"enabled":self.eq.enabled}),
                );
                self.views.send("state", json!(self.player));
                self.library();
                self.update_navigation();
                self.views.resize();
            }
            UiEvent::Layout { site, panel } => self.views.layout(site, panel),
            UiEvent::Command { command } => self.action(command),
            UiEvent::Shortcut { key } => {
                if let Some(action) = key.action() {
                    self.action(action);
                }
            }
            UiEvent::Library { filter, query } => {
                self.library.filter = filter;
                self.library.query = query;
                self.library();
            }
            UiEvent::Window { action } => self.window(action),
            UiEvent::Resize { edge } => {
                use ResizeDirection::*;
                let direction = match edge.as_str() {
                    "n" => North,
                    "ne" => NorthEast,
                    "e" => East,
                    "se" => SouthEast,
                    "s" => South,
                    "sw" => SouthWest,
                    "w" => West,
                    "nw" => NorthWest,
                    _ => return,
                };
                let _ = self.views.window.drag_resize_window(direction);
            }
            UiEvent::Details { visible } => {
                self.prefs.show_details = visible;
                self.changed();
            }
            UiEvent::ToggleEqualizer => {
                if let Err(e) = self.views.set_panel(!self.views.panel_open) {
                    eprintln!("Panel: {e}");
                    self.notice("Не удалось открыть эквалайзер");
                } else if self.views.panel_open {
                    self.panel_state();
                }
            }
            UiEvent::Dismiss => {
                let _ = self.views.set_panel(false);
            }
            UiEvent::Adjust { edit } => self.adjust(edit),
        }
    }
    fn page(&mut self, msg: PageEvent) {
        match msg {
            PageEvent::Ready => {
                self.page_ready = true;
                let _ = self.views.site.zoom(self.prefs.zoom);
                self.views.apply_eq(&self.eq);
                self.update_navigation();
                self.refresh_library();
                while let Some(command) = self.pending.pop_front() {
                    self.action(command);
                }
            }
            PageEvent::Location => self.update_navigation(),
            PageEvent::State { state } => self.update_player(state),
            PageEvent::Library { items, error } => {
                if error.is_none() {
                    self.library.replace(items);
                    self.library();
                }
            }
            PageEvent::Equalizer { status } => {
                self.audio_status = status;
                self.views.send_panel("status", json!(status));
            }
            PageEvent::Click => {
                let _ = self.views.set_panel(false);
            }
            PageEvent::Shortcut { key } => {
                if let Some(action) = key.action() {
                    self.action(action);
                }
            }
        }
    }
    fn menu(&mut self, key: &str) {
        match key {
            "quit" => self.quit = true,
            "show" => self.views.restore(),
            "track" => {
                self.views.restore();
                self.action(Action::Current);
            }
            "toggle" => self.transport(Transport::Toggle),
            "next" => self.transport(Transport::Next),
            "previous" => self.transport(Transport::Previous),
            "like" => self.transport(Transport::Like),
            "shuffle" => self.transport(Transport::Shuffle),
            "repeat" => self.transport(Transport::Repeat),
            "search" => self.action(Action::FocusSearch),
            "link" => self.action(Action::FocusLink),
            "reload" => self.action(Action::Reload),
            "back" => self.action(Action::Back),
            "forward" => self.action(Action::Forward),
            "settings" => self.action(Action::Navigate("/settings".into())),
            "zoom-in" => self.action(Action::Zoom(1)),
            "zoom-out" => self.action(Action::Zoom(-1)),
            "zoom-reset" => self.action(Action::Zoom(0)),
            "browser" => {
                if let Some(url) = links::web_url(&self.prefs.last_url) {
                    let _ = open::that_detached(url.as_str());
                }
            }
            "copy" => {
                let _ = self
                    .views
                    .site
                    .evaluate_script("navigator.clipboard.writeText(location.href)");
            }
            #[cfg(windows)]
            "presence" => {
                self.prefs.presence = !self.prefs.presence;
                if self.prefs.presence {
                    self.publisher = crate::presence::Publisher::start(&self.profile.dir).ok();
                    if let Some(p) = &self.publisher {
                        p.publish(&self.player);
                    }
                } else {
                    self.publisher.take();
                }
                self.changed();
            }
            #[cfg(target_os = "macos")]
            "tray" => {
                self.prefs.show_tray = !self.prefs.show_tray;
                if let Some(d) = &self.desktop {
                    d.show_tray(self.prefs.show_tray);
                }
                self.changed();
            }
            key if key.starts_with('/') => {
                self.views.restore();
                self.action(Action::Navigate(key.into()));
            }
            _ => (),
        }
    }
    pub fn handle(&mut self, event: Event) {
        match event {
            #[cfg(all(windows, debug_assertions, feature = "desktop-tests"))]
            Event::Test(command) => command.run(&self.views),
            Event::Ui { panel, msg } => self.ui(panel, msg),
            Event::Page(msg) => self.page(msg),
            Event::Command(action) => self.action(action),
            Event::Launch(action) => self.launch(action),
            Event::Loading(true) => {
                self.page_ready = false;
                self.audio_status = AudioStatus::Ready;
                if self.player.has_track {
                    self.update_player(Player {
                        volume: self.player.volume,
                        muted: self.player.muted,
                        ..Default::default()
                    });
                }
            }
            Event::Loading(false) => {
                self.update_navigation();
                if self.page_ready {
                    self.refresh_library();
                }
            }
            Event::Notice(text) => self.notice(text),
            Event::External { url, popup } => {
                if popup {
                    self.close_login();
                }
                if self.profile.fixture.is_some() {
                    return;
                }
                if open::that_detached(url.as_str()).is_err() {
                    self.notice("Не удалось открыть браузер");
                } else if links::is_google(&url) {
                    self.notice("Вход Google открыт в браузере. Если сессия не вернётся, войди по паролю SoundCloud.");
                }
            }
            #[cfg(windows)]
            Event::CloseLogin => self.close_login(),
            Event::Menu(key) => self.menu(&key),
            Event::Shuffle(v) => {
                if self.player.shuffle != v {
                    self.transport(Transport::Shuffle);
                }
            }
        }
    }
}
