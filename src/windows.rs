//! Per-user Windows integration. No admin install, external scripts or local HTTP server.
use crate::{
    Event, Proxy,
    links::{self, Action, Transport},
    model::{UiEvent, WindowAction},
};
use anyhow::{Context, Result};
use std::{
    cell::OnceCell,
    path::Path,
    time::{Duration, Instant},
};
use tao::{
    platform::windows::{WindowBuilderExtWindows, WindowExtWindows},
    window::{Window, WindowBuilder},
};
use windows::{
    Win32::{
        Foundation::{HWND, LPARAM, LRESULT, WPARAM},
        System::{
            Com::{CLSCTX_INPROC_SERVER, CoCreateInstance, IPersistFile},
            DataExchange::COPYDATASTRUCT,
        },
        UI::{
            Shell::{
                DefSubclassProc, IShellLinkW, RemoveWindowSubclass, SetWindowSubclass, ShellLink,
            },
            WindowsAndMessaging::{
                AllowSetForegroundWindow, FindWindowW, GetWindowThreadProcessId, MB_ICONERROR,
                MB_OK, MessageBoxW, SMTO_ABORTIFHUNG, SendMessageTimeoutW, WM_APPCOMMAND,
                WM_COPYDATA, WM_NCDESTROY,
            },
        },
    },
    core::{HSTRING, Interface, PCWSTR, w},
};

const CLASS: &str = "SoundCloud.Rust.Desktop";
const COPY_TAG: usize = 0x53434431;
thread_local! { static EVENTS: OnceCell<Proxy> = const { OnceCell::new() }; }

pub fn decorate(builder: WindowBuilder, isolated: bool) -> WindowBuilder {
    builder
        .with_decorations(false)
        .with_window_classname(if isolated {
            "SoundCloud.Rust.Test"
        } else {
            CLASS
        })
        .with_undecorated_shadow(true)
}

pub fn error(message: &str) {
    // SAFETY: both nul-terminated strings are valid until the modal call returns.
    unsafe {
        MessageBoxW(
            None,
            &HSTRING::from(message),
            w!("SoundCloud"),
            MB_OK | MB_ICONERROR,
        );
    }
}

/// Route window shortcuts even if a third-party iframe has keyboard focus.
/// Never accept these privileged actions as messages from the website.
pub fn accelerators(view: &wry::WebView, proxy: Proxy) -> Result<()> {
    use webview2_com::{
        AcceleratorKeyPressedEventHandler,
        Microsoft::Web::WebView2::Win32::{
            COREWEBVIEW2_KEY_EVENT_KIND_KEY_DOWN, COREWEBVIEW2_PHYSICAL_KEY_STATUS,
        },
    };
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        GetKeyState, VK_CONTROL, VK_F, VK_F11, VK_MENU, VK_Q, VK_SHIFT,
    };
    use wry::WebViewExtWindows;
    let mut token = 0;
    // SAFETY: WebView2 retains the callback for the controller's lifetime.
    // Only enqueue events here; re-entering WebView2 synchronously can deadlock.
    unsafe {
        view.controller().add_AcceleratorKeyPressed(
            &AcceleratorKeyPressedEventHandler::create(Box::new(move |_, args| {
                let Some(args) = args else { return Ok(()) };
                let mut kind = Default::default();
                let mut key = 0;
                args.KeyEventKind(&mut kind)?;
                if kind != COREWEBVIEW2_KEY_EVENT_KIND_KEY_DOWN
                    || GetKeyState(VK_MENU.0.into()) < 0
                    || GetKeyState(VK_SHIFT.0.into()) < 0
                {
                    return Ok(());
                }
                args.VirtualKey(&mut key)?;
                let ctrl = GetKeyState(VK_CONTROL.0.into()) < 0;
                let window = |action| Event::Ui {
                    panel: false,
                    msg: UiEvent::Window { action },
                };
                let event = match (key, ctrl) {
                    (k, true) if k == u32::from(VK_Q.0) => window(WindowAction::Quit),
                    (k, true) if k == u32::from(VK_F.0) => Event::Command(Action::FocusSearch),
                    (k, false) if k == u32::from(VK_F11.0) => window(WindowAction::Fullscreen),
                    _ => return Ok(()),
                };
                let mut status = COREWEBVIEW2_PHYSICAL_KEY_STATUS::default();
                args.PhysicalKeyStatus(&mut status)?;
                args.SetHandled(true)?;
                if !status.WasKeyDown.as_bool() {
                    let _ = proxy.send_event(event);
                }
                Ok(())
            })),
            &mut token,
        )?;
    }
    Ok(())
}

pub fn forward(argument: Option<&str>) -> bool {
    let text = argument.unwrap_or("scd://show");
    if links::launch(text).is_none() {
        return false;
    }
    // SAFETY: SendMessageTimeout copies the data synchronously. No pointer is retained.
    unsafe {
        let Ok(hwnd) = FindWindowW(&HSTRING::from(CLASS), PCWSTR::null()) else {
            return false;
        };
        let mut pid = 0;
        GetWindowThreadProcessId(hwnd, Some(&mut pid));
        let _ = AllowSetForegroundWindow(pid);
        let data = COPYDATASTRUCT {
            dwData: COPY_TAG,
            cbData: text.len() as u32,
            lpData: text.as_ptr().cast_mut().cast(),
        };
        let until = Instant::now() + Duration::from_secs(3);
        loop {
            let mut response = 0;
            let delivered = SendMessageTimeoutW(
                hwnd,
                WM_COPYDATA,
                WPARAM(0),
                LPARAM(std::ptr::from_ref(&data) as isize),
                SMTO_ABORTIFHUNG,
                2500,
                Some(&mut response),
            );
            if response == 1 || delivered.0 == 0 || Instant::now() >= until {
                return true;
            }
            // The main window exists but its message hook may still be starting up.
            std::thread::sleep(Duration::from_millis(60));
        }
    }
}

pub fn listen(window: &Window, proxy: Proxy) -> Result<()> {
    EVENTS.with(|cell| {
        let _ = cell.set(proxy);
    });
    // SAFETY: the subclass and its event sender live on the window's UI thread.
    unsafe {
        SetWindowSubclass(HWND(window.hwnd() as _), Some(subclass), 1, 0).ok()?;
    }
    Ok(())
}

unsafe extern "system" fn subclass(
    hwnd: HWND,
    msg: u32,
    w: WPARAM,
    l: LPARAM,
    id: usize,
    _: usize,
) -> LRESULT {
    let event = match msg {
        WM_COPYDATA if l.0 != 0 => {
            // SAFETY: WM_COPYDATA supplies a system-marshalled struct and payload valid for
            // this callback only. Copy into a validated Action before returning.
            let data = unsafe { &*(l.0 as *const COPYDATASTRUCT) };
            if data.dwData != COPY_TAG
                || data.lpData.is_null()
                || !(1..=8192).contains(&data.cbData)
            {
                return LRESULT(0);
            }
            let bytes = unsafe {
                std::slice::from_raw_parts(data.lpData.cast::<u8>(), data.cbData as usize)
            };
            std::str::from_utf8(bytes)
                .ok()
                .and_then(links::launch)
                .map(Event::Launch)
        }
        WM_APPCOMMAND => {
            let action = match (l.0 >> 16) & 0x7ff {
                11 => Some(Transport::Next),
                12 => Some(Transport::Previous),
                13 => Some(Transport::Pause),
                14 => Some(Transport::Toggle),
                _ => None,
            };
            action.map(|a| Event::Command(Action::Transport(a)))
        }
        WM_NCDESTROY => {
            // SAFETY: unregister exactly this subclass before the HWND is destroyed.
            unsafe {
                let _ = RemoveWindowSubclass(hwnd, Some(subclass), id);
            }
            None
        }
        _ => None,
    };
    if let Some(event) = event {
        let _ = EVENTS.try_with(|p| {
            if let Some(proxy) = p.get() {
                let _ = proxy.send_event(event);
            }
        });
        return LRESULT(1);
    }
    // SAFETY: forward the original parameters for messages we do not consume.
    unsafe { DefSubclassProc(hwnd, msg, w, l) }
}

pub fn register(executable: &Path) -> Result<()> {
    use winreg::{RegKey, enums::HKEY_CURRENT_USER};
    let (key, _) = RegKey::predef(HKEY_CURRENT_USER).create_subkey(r"Software\Classes\scd")?;
    key.set_value("", &"URL: SoundCloud Desktop commands")?;
    key.set_value("URL Protocol", &"")?;
    let (command, _) = key.create_subkey(r"Shell\Open\Command")?;
    command.set_value("", &format!("\"{}\" \"%1\"", executable.display()))?;
    Ok(())
}

pub fn shortcut(executable: &Path) -> Result<()> {
    let programs = dirs::data_dir()
        .context("AppData")?
        .join(r"Microsoft\Windows\Start Menu\Programs");
    std::fs::create_dir_all(&programs)?;
    let destination = programs.join("SoundCloud.lnk");
    // SAFETY: WebView2 has initialized COM on this thread. The borrowed paths are valid
    // for their respective calls. The COM wrappers release both interfaces on return.
    unsafe {
        let link: IShellLinkW = CoCreateInstance(&ShellLink, None, CLSCTX_INPROC_SERVER)?;
        let path = HSTRING::from(executable);
        link.SetPath(&path)?;
        link.SetWorkingDirectory(&HSTRING::from(executable.parent().context("directory")?))?;
        link.SetDescription(w!("SoundCloud desktop player"))?;
        link.SetIconLocation(&path, 0)?;
        let persist: IPersistFile = link.cast()?;
        persist.Save(&HSTRING::from(destination.as_path()), true)?;
    }
    Ok(())
}
