//! A trusted local shell, the site in its own child WebView, and a lazy child for
//! the equalizer. A separate view lets the panel overlap the player without
//! giving soundcloud.com access to privileged desktop IPC or a new OS window.
use anyhow::Result;
use serde_json::json;
use std::{cell::RefCell, path::Path, rc::Rc};
use tao::{
    dpi::LogicalSize,
    event_loop::EventLoopWindowTarget,
    window::{Window, WindowBuilder},
};
use wry::{
    NewWindowFeatures, NewWindowResponse, PageLoadEvent, WebContext, WebView, WebViewBuilder,
};
#[cfg(target_os = "macos")]
use wry::{WebViewBuilderExtMacos, WebViewExtMacOS};
#[cfg(windows)]
use wry::{WebViewBuilderExtWindows, WebViewExtWindows};

use crate::{
    Event, Proxy, links,
    model::{Bounds, PageEvent, UiEvent},
    settings::Equalizer,
};

const KEYS: &str = include_str!("../Resources/keys.js");

fn local_html(panel: bool) -> String {
    let (html, css, script) = if panel {
        (
            include_str!("../ui/equalizer.html"),
            include_str!("../ui/equalizer.css"),
            include_str!("../ui/equalizer.js"),
        )
    } else {
        (
            include_str!("../ui/index.html"),
            include_str!("../ui/style.css"),
            include_str!("../ui/shell.js"),
        )
    };
    // Only the isolated test driver supplies in-memory artwork fixtures.
    #[cfg(all(windows, debug_assertions, feature = "desktop-tests"))]
    let html = if std::env::var_os("SCD_TEST_DRIVER").is_some() {
        html.replacen("img-src ", "img-src data: ", 1)
    } else {
        html.to_owned()
    };
    html.replace("/* STYLE */", css)
        .replace("/* KEYS */", KEYS)
        .replace("/* SCRIPT */", script)
        .replace("{{platform}}", std::env::consts::OS)
}

fn site_script(eq: &Equalizer, fixture: Option<&str>) -> String {
    let origins = if let Some(origin) = fixture {
        vec![origin]
    } else {
        vec![
            "https://soundcloud.com",
            "https://www.soundcloud.com",
            "https://m.soundcloud.com",
        ]
    };
    let mut audio = include_str!("../Resources/equalizer.js").to_string();
    if fixture.is_some() {
        audio = audio.replace("includes(location.hostname)", "includes('soundcloud.com')");
    }
    format!(
        r#"(() => {{
        if (window.top !== window || window.opener || !{}.includes(location.origin)) return;
        const theme = {};
        {}
        window.__scdEqualizer?.configure({});
        {}
        {}
        {}
    }})();"#,
        json!(origins),
        json!(include_str!("../Resources/theme.css")),
        audio,
        eq.config(),
        include_str!("../Resources/bridge.js"),
        KEYS,
        include_str!("../Resources/site.js")
    )
}

fn local_builder<'a>(context: &'a mut WebContext, proxy: Proxy, panel: bool) -> WebViewBuilder<'a> {
    let loaded = std::cell::Cell::new(false);
    let builder = WebViewBuilder::new_with_web_context(context)
        .with_html(local_html(panel))
        .with_background_color(if panel {
            (28, 28, 30, 255)
        } else {
            (0, 0, 0, 255)
        })
        .with_focused(!panel)
        .with_accept_first_mouse(true)
        .with_hotkeys_zoom(false)
        .with_devtools(cfg!(debug_assertions))
        .with_navigation_handler(move |url| {
            // NavigateToString reports its initial document as a data URL on WebView2.
            // Only the embedded document may load in this privileged renderer.
            (url == "about:blank" || url.starts_with("data:text/html;charset=utf-8;base64,"))
                && !loaded.replace(true)
        })
        .with_new_window_req_handler(|_, _| NewWindowResponse::Deny)
        .with_download_started_handler(|_, _| false)
        .with_ipc_handler(move |req| {
            if req.body().len() > 32_768 {
                return;
            }
            if let Ok(msg) = serde_json::from_str::<UiEvent>(req.body()) {
                let _ = proxy.send_event(Event::Ui { panel, msg });
            }
        });
    #[cfg(windows)]
    let builder = builder
        .with_browser_accelerator_keys(false)
        .with_default_context_menus(false)
        .with_additional_browser_args("--disable-features=msWebOOUI,msPdfOOUI");
    builder
}

enum Navigation {
    Player,
    Login,
    NewWindow,
}

fn allowed_navigation(url: &str, proxy: &Proxy, target: Navigation, fixture: Option<&str>) -> bool {
    if url == "about:blank" {
        return true;
    }
    let Some(url) = links::web_url(url) else {
        return false;
    };
    if let Some(origin) = fixture {
        return origin == url.origin().ascii_serialization();
    }
    if links::in_app(&url) {
        return true;
    }
    // WKNavigationDelegate also sees iframe requests, including sign-in
    // challenges. Only a new-window request may launch another application.
    // The privileged IPC handler is in a separate, local WebView.
    if cfg!(target_os = "macos") && !matches!(target, Navigation::NewWindow) {
        return url.scheme() == "https";
    }
    let _ = proxy.send_event(Event::External {
        url,
        popup: matches!(target, Navigation::Login),
    });
    false
}

pub struct Login {
    view: RefCell<Option<WebView>>,
    window: Window,
}
impl Login {
    fn prepare(target: &EventLoopWindowTarget<Event>, _parent: &Window) -> Result<Self> {
        let builder = WindowBuilder::new()
            .with_title("Вход в SoundCloud")
            .with_inner_size(LogicalSize::new(530., 710.))
            .with_min_inner_size(LogicalSize::new(360., 420.))
            .with_visible(false)
            .with_focused(false);
        #[cfg(windows)]
        let builder = {
            use tao::platform::windows::{WindowBuilderExtWindows, WindowExtWindows};
            builder.with_owner_window(_parent.hwnd())
        };
        Ok(Self {
            view: RefCell::new(None),
            window: builder.build(target)?,
        })
    }
    pub fn close(&self) {
        self.window.set_visible(false);
        self.view.borrow_mut().take();
    }
    pub fn is(&self, id: tao::window::WindowId) -> bool {
        self.window.id() == id
    }
    fn open(&self, features: NewWindowFeatures, proxy: Proxy) -> Result<NewWindowResponse> {
        self.close();
        let nav = proxy.clone();
        let new = proxy.clone();
        let builder = WebViewBuilder::new()
            .with_navigation_handler(move |url| {
                allowed_navigation(&url, &nav, Navigation::Login, None)
            })
            .with_new_window_req_handler(move |url, _| {
                if let Some(url) = links::web_url(&url) {
                    let _ = new.send_event(Event::External { url, popup: false });
                }
                NewWindowResponse::Deny
            });
        #[cfg(windows)]
        let builder = builder.with_environment(features.opener.environment);
        #[cfg(target_os = "macos")]
        let builder = builder.with_webview_configuration(features.opener.target_configuration);
        let view = builder.build(&self.window)?;
        #[cfg(windows)]
        let webview = {
            let webview = view.webview();
            let mut token = 0;
            // SAFETY: the event handler is retained by this view and forwards only a close request.
            unsafe {
                webview.add_WindowCloseRequested(
                    &webview2_com::WindowCloseRequestedEventHandler::create(Box::new(
                        move |_, _| {
                            let _ = proxy.send_event(Event::CloseLogin);
                            Ok(())
                        },
                    )),
                    &mut token,
                )?;
            }
            webview
        };
        #[cfg(target_os = "macos")]
        let webview = view.webview().into_super();
        *self.view.borrow_mut() = Some(view);
        self.window.set_visible(true);
        self.window.set_focus();
        Ok(NewWindowResponse::Create { webview })
    }
}

pub struct Views {
    pub panel: Option<WebView>,
    pub site: WebView,
    pub shell: WebView,
    pub login: Rc<Login>,
    pub window: Window,
    proxy: Proxy,
    local: WebContext,
    _remote: WebContext,
    panel_bounds: Bounds,
    pub panel_open: bool,
    pub fixture: Option<String>,
}

impl Views {
    pub fn create(
        target: &EventLoopWindowTarget<Event>,
        window: Window,
        proxy: Proxy,
        dir: &Path,
        url: &str,
        eq: &Equalizer,
        fixture: Option<String>,
    ) -> Result<Self> {
        let mut local = WebContext::new(Some(dir.join("Interface")));
        let mut remote = WebContext::new(Some(dir.join("WebView2")));
        let shell = local_builder(&mut local, proxy.clone(), false).build_as_child(&window)?;
        let login = Rc::new(Login::prepare(target, &window)?);
        let auth = login.clone();
        let (nav, ipc, load, popup) = (proxy.clone(), proxy.clone(), proxy.clone(), proxy.clone());
        let (fixture_nav, fixture_ipc) = (fixture.clone(), fixture.clone());
        let builder = WebViewBuilder::new_with_web_context(&mut remote)
            .with_background_color((18, 18, 18, 255))
            .with_visible(false)
            .with_focused(false)
            .with_hotkeys_zoom(false)
            .with_back_forward_navigation_gestures(true)
            .with_background_throttling(wry::BackgroundThrottlingPolicy::Disabled)
            .with_autoplay(true)
            .with_devtools(cfg!(debug_assertions))
            .with_initialization_script_for_main_only(site_script(eq, fixture.as_deref()), true)
            .with_navigation_handler(move |url| {
                allowed_navigation(&url, &nav, Navigation::Player, fixture_nav.as_deref())
            })
            .with_ipc_handler(move |req| {
                if req.body().len() > 1_000_000 {
                    return;
                }
                let Some(source) = links::web_url(&req.uri().to_string()) else {
                    return;
                };
                if !links::is_main(&source)
                    && !fixture_ipc
                        .as_ref()
                        .is_some_and(|o| *o == source.origin().ascii_serialization())
                {
                    return;
                }
                if let Ok(msg) = serde_json::from_str::<PageEvent>(req.body()) {
                    let _ = ipc.send_event(Event::Page(msg));
                }
            })
            .with_new_window_req_handler(move |url, features| {
                if !url.is_empty() && !allowed_navigation(&url, &popup, Navigation::NewWindow, None)
                {
                    return NewWindowResponse::Deny;
                }
                if let Some(u) = links::web_url(&url).filter(|u| {
                    links::is_main(u)
                        && !u.path().starts_with("/connect")
                        && !u.path().starts_with("/sign-in")
                }) {
                    let _ = popup.send_event(Event::Command(links::Action::Open(u.to_string())));
                    return NewWindowResponse::Deny;
                }
                match auth.open(features, popup.clone()) {
                    Ok(response) => response,
                    Err(error) => {
                        eprintln!("Login: {error}");
                        let _ = popup.send_event(Event::Notice("Не удалось открыть окно входа"));
                        NewWindowResponse::Deny
                    }
                }
            })
            .with_on_page_load_handler(move |phase, _| {
                let _ = load.send_event(Event::Loading(matches!(phase, PageLoadEvent::Started)));
            })
            .with_url(url);
        #[cfg(all(debug_assertions, target_os = "macos"))]
        let builder = builder.with_incognito(fixture.is_some());
        #[cfg(windows)]
        let builder = builder.with_browser_accelerator_keys(false)
            .with_additional_browser_args("--autoplay-policy=no-user-gesture-required --disable-features=msWebOOUI,msPdfOOUI,HardwareMediaKeyHandling");
        let site = builder.build_as_child(&window)?;
        #[cfg(windows)]
        for view in [&shell, &site] {
            crate::windows::accelerators(view, proxy.clone())?;
        }
        let views = Self {
            panel: None,
            site,
            shell,
            login,
            window,
            proxy,
            local,
            _remote: remote,
            panel_bounds: Bounds::default(),
            panel_open: false,
            fixture,
        };
        views.resize();
        Ok(views)
    }
    pub fn resize(&self) {
        let size = self.window.inner_size();
        if size.width == 0 || size.height == 0 || self.window.is_minimized() {
            return;
        }
        let _ = self.shell.set_bounds(wry::Rect {
            position: wry::dpi::PhysicalPosition::new(0, 0).into(),
            size: size.into(),
        });
        self.send("maximized", json!(self.window.is_maximized()));
    }
    pub fn layout(&mut self, site: Bounds, panel: Bounds) {
        if !site.valid() || !panel.valid() {
            return;
        }
        let _ = self.site.set_bounds(site.into());
        let _ = self.site.set_visible(true);
        self.panel_bounds = panel;
        if let Some(view) = &self.panel {
            let _ = view.set_bounds(panel.into());
        }
    }
    pub fn set_panel(&mut self, open: bool) -> Result<()> {
        if open == self.panel_open {
            return Ok(());
        }
        if open && self.panel.is_none() {
            let builder = local_builder(&mut self.local, self.proxy.clone(), true)
                .with_bounds(self.panel_bounds.into());
            #[cfg(windows)]
            let builder = builder.with_environment(self.shell.environment());
            let view = builder.build_as_child(&self.window)?;
            #[cfg(windows)]
            crate::windows::accelerators(&view, self.proxy.clone())?;
            self.panel = Some(view);
        }
        if let Some(panel) = &self.panel {
            panel.set_visible(open)?;
            if open {
                let _ = panel.focus();
            }
        }
        self.panel_open = open;
        self.send("panel", json!(open));
        Ok(())
    }
    pub fn send(&self, kind: &str, data: serde_json::Value) {
        send(&self.shell, kind, data);
    }
    pub fn send_panel(&self, kind: &str, data: serde_json::Value) {
        if let Some(panel) = &self.panel {
            send(panel, kind, data);
        }
    }
    pub fn restore(&self) {
        self.window.set_visible(true);
        if self.window.is_minimized() {
            self.window.set_minimized(false);
        }
        self.window.set_focus();
    }
    pub fn is_player(&self) -> bool {
        self.site
            .url()
            .ok()
            .and_then(|s| links::web_url(&s))
            .is_some_and(|u| {
                links::is_main(&u)
                    || self
                        .fixture
                        .as_ref()
                        .is_some_and(|o| *o == u.origin().ascii_serialization())
            })
    }
    pub fn bridge(&self, command: &str, arg: serde_json::Value) {
        if self.is_player() {
            let _ = self
                .site
                .evaluate_script(&format!("window.__scd?.[{}]?.({arg})", json!(command)));
        }
    }
    pub fn apply_eq(&self, eq: &Equalizer) {
        if self.is_player() {
            let _ = self.site.evaluate_script(&format!(
                "window.__scdEqualizer?.configure({})",
                eq.config()
            ));
        }
    }
}

fn send(view: &WebView, kind: &str, data: serde_json::Value) {
    let _ = view.evaluate_script(&format!("window.receive?.({},{data})", json!(kind)));
}
