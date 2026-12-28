#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod app;
mod desktop;
#[cfg(all(windows, debug_assertions, feature = "desktop-tests"))]
#[path = "../Tests/support/driver.rs"]
mod driver;
mod links;
#[cfg(target_os = "macos")]
mod macos;
mod model;
#[cfg(windows)]
mod presence;
mod settings;
mod views;
#[cfg(windows)]
mod windows;

use anyhow::{Context, Result};
use links::Action;
use model::{PageEvent, UiEvent};
use std::path::PathBuf;
use tao::{
    dpi::{LogicalSize, PhysicalPosition},
    event::{Event as TaoEvent, WindowEvent},
    event_loop::{ControlFlow, EventLoopBuilder, EventLoopProxy},
    window::{Theme, WindowBuilder},
};

type Proxy = EventLoopProxy<Event>;
#[derive(Debug)]
enum Event {
    #[cfg(all(windows, debug_assertions, feature = "desktop-tests"))]
    Test(driver::Command),
    Ui {
        panel: bool,
        msg: UiEvent,
    },
    Page(PageEvent),
    Command(Action),
    Launch(Action),
    Loading(bool),
    External {
        url: url::Url,
        popup: bool,
    },
    Notice(&'static str),
    Menu(String),
    Shuffle(bool),
    #[cfg(windows)]
    CloseLogin,
}

struct Profile {
    dir: PathBuf,
    fixture: Option<String>,
    #[cfg(windows)]
    isolated: bool,
}

impl Profile {
    fn new() -> Result<Self> {
        // Integration tests can only load a loopback fixture in a debug build.
        #[cfg(debug_assertions)]
        if let Some(dir) = std::env::var_os("SCD_TEST_DATA") {
            let fixture = std::env::var("SCD_TEST_ORIGIN").ok().and_then(|raw| {
                let url = links::web_url(&raw)?;
                (url.scheme() == "http" && url.host_str() == Some("127.0.0.1"))
                    .then(|| url.origin().ascii_serialization())
            });
            return Ok(Self {
                dir: PathBuf::from(dir),
                fixture,
                #[cfg(windows)]
                isolated: true,
            });
        }
        let dir = dirs::data_local_dir()
            .context("Не удалось найти папку данных приложения")?
            .join("SoundCloud");
        Ok(Self {
            dir,
            fixture: None,
            #[cfg(windows)]
            isolated: false,
        })
    }
}

fn main() {
    if let Err(error) = run() {
        let msg = format!("Не удалось открыть SoundCloud.\n\n{error:#}");
        eprintln!("{msg}");
        #[cfg(windows)]
        if !cfg!(debug_assertions) {
            windows::error(&msg);
        }
        std::process::exit(1);
    }
}

fn run() -> Result<()> {
    let profile = Profile::new()?;
    let arg = std::env::args_os()
        .nth(1)
        .and_then(|s| s.into_string().ok());
    #[cfg(windows)]
    if !profile.isolated && windows::forward(arg.as_deref()) {
        return Ok(());
    }
    std::fs::create_dir_all(&profile.dir)?;
    let event_loop = EventLoopBuilder::<Event>::with_user_event().build();
    let proxy = event_loop.create_proxy();
    let mut builder = WindowBuilder::new()
        .with_title("SoundCloud")
        .with_theme(Some(Theme::Dark))
        .with_background_color((0, 0, 0, 255))
        .with_window_icon(Some(desktop::window_icon()?))
        .with_visible(false)
        .with_min_inner_size(LogicalSize::new(900., 550.))
        .with_inner_size(LogicalSize::new(1520., 950.));
    if let Some(monitor) = event_loop.primary_monitor() {
        let scale = monitor.scale_factor();
        let size = monitor.size().to_logical::<f64>(scale);
        let w = (size.width * 0.90).clamp(900., 1600.);
        let h = (size.height * 0.86).clamp(550., 1000.);
        let pos = monitor.position();
        builder = builder
            .with_inner_size(LogicalSize::new(w, h))
            .with_position(PhysicalPosition::new(
                pos.x + ((size.width - w) * 0.5 * scale) as i32,
                pos.y + ((size.height - h) * 0.38 * scale) as i32,
            ));
    }
    #[cfg(windows)]
    let builder = windows::decorate(builder, profile.isolated);
    #[cfg(target_os = "macos")]
    let builder = macos::decorate(builder);
    let window = builder.build(&event_loop)?;
    #[cfg(windows)]
    if !profile.isolated {
        windows::listen(&window, proxy.clone())?;
    }
    let mut app = app::App::new(
        &event_loop,
        proxy,
        window,
        profile,
        arg.as_deref().and_then(links::launch),
    )?;
    #[cfg(windows)]
    if !app.isolated() && !cfg!(debug_assertions) {
        let exe = std::env::current_exe()?;
        if exe
            .file_name()
            .is_some_and(|n| n.eq_ignore_ascii_case("SoundCloud.exe"))
        {
            if let Err(e) = windows::register(&exe) {
                eprintln!("scd: {e}");
            }
            if let Err(e) = windows::shortcut(&exe) {
                eprintln!("Shortcut: {e}");
            }
        }
    }
    let id = app.views.window.id();
    app.views.restore();
    event_loop.run(move |event, _, flow| {
        match event {
            TaoEvent::UserEvent(event) => app.handle(event),
            TaoEvent::WindowEvent {
                window_id, event, ..
            } if window_id == id => match event {
                WindowEvent::Resized(_) | WindowEvent::ScaleFactorChanged { .. } => {
                    app.views.resize()
                }
                WindowEvent::CloseRequested => app.hide(),
                WindowEvent::Focused(true) => app.refresh_if_needed(),
                WindowEvent::Destroyed => app.quit = true,
                _ => (),
            },
            TaoEvent::WindowEvent {
                window_id,
                event: WindowEvent::CloseRequested,
                ..
            } if app.views.login.is(window_id) => app.close_login(),
            TaoEvent::Opened { urls, .. } => {
                for url in urls {
                    if let Some(a) = links::launch(url.as_str()) {
                        app.handle(Event::Launch(a));
                    }
                }
            }
            TaoEvent::Reopen { .. } => app.views.restore(),
            TaoEvent::LoopDestroyed => {
                app.shutdown();
                return;
            }
            _ => (),
        }
        if app.quit {
            app.shutdown();
            *flow = ControlFlow::Exit;
        } else {
            *flow = ControlFlow::WaitUntil(app.tick());
        }
    });
}
