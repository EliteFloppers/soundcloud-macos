use anyhow::Result;
use objc2::{
    MainThreadMarker, ffi,
    runtime::{AnyObject, Imp, Sel},
    sel,
};
use objc2_app_kit::{NSApplication, NSMenu};
use std::cell::OnceCell;
use tao::{dpi::LogicalPosition, platform::macos::WindowBuilderExtMacOS, window::WindowBuilder};
use tray_icon::menu::{
    CheckMenuItem, ContextMenu, Menu, MenuItem, PredefinedMenuItem as Native, Submenu,
    accelerator::{Accelerator, Code, Modifiers},
};

pub fn decorate(builder: WindowBuilder) -> WindowBuilder {
    builder
        .with_titlebar_transparent(true)
        .with_fullsize_content_view(true)
        .with_title_hidden(true)
        .with_traffic_light_inset(LogicalPosition::new(17., 27.))
}

fn shortcut(id: &str, name: &str, key: Code, mods: Modifiers) -> MenuItem {
    MenuItem::with_id(
        id,
        name,
        true,
        Some(Accelerator::new(mods | Modifiers::META, key)),
    )
}
fn cmd(id: &str, label: &str, code: Code) -> MenuItem {
    shortcut(id, label, code, Modifiers::empty())
}

pub fn menu(show_tray: bool) -> Result<Menu> {
    let app = Submenu::with_items(
        "SoundCloud",
        true,
        &[
            &Native::about(Some("О программе SoundCloud"), None),
            &Native::separator(),
            &cmd("settings", "Настройки SoundCloud", Code::Comma),
            &CheckMenuItem::with_id("tray", "Мини-плеер в строке меню", true, show_tray, None),
            &Native::services(Some("Службы")),
            &Native::separator(),
            &Native::hide(Some("Скрыть SoundCloud")),
            &Native::hide_others(Some("Скрыть остальные")),
            &Native::show_all(Some("Показать все")),
            &Native::separator(),
            &cmd("quit", "Завершить SoundCloud", Code::KeyQ),
        ],
    )?;
    let file = Submenu::with_items(
        "Файл",
        true,
        &[
            &cmd("link", "Открыть ссылку…", Code::KeyO),
            &cmd("/upload", "Загрузить трек", Code::KeyU),
            &shortcut(
                "copy",
                "Скопировать ссылку на страницу",
                Code::KeyC,
                Modifiers::SHIFT,
            ),
            &shortcut(
                "browser",
                "Открыть в браузере",
                Code::KeyO,
                Modifiers::SHIFT,
            ),
            &Native::separator(),
            &Native::close_window(Some("Закрыть окно")),
        ],
    )?;
    let edit = Submenu::with_items(
        "Правка",
        true,
        &[
            &Native::undo(Some("Отменить")),
            &Native::redo(Some("Повторить")),
            &Native::separator(),
            &Native::cut(Some("Вырезать")),
            &Native::copy(Some("Скопировать")),
            &Native::paste(Some("Вставить")),
            &Native::paste_and_match_style(Some("Вставить без форматирования")),
            &Native::select_all(Some("Выделить всё")),
            &Native::separator(),
            &cmd("search", "Поиск", Code::KeyF),
        ],
    )?;
    let view = Submenu::with_items(
        "Вид",
        true,
        &[
            &cmd("reload", "Обновить страницу", Code::KeyR),
            &cmd("zoom-in", "Увеличить", Code::Equal),
            &cmd("zoom-out", "Уменьшить", Code::Minus),
            &cmd("zoom-reset", "Реальный размер", Code::Digit0),
            &Native::fullscreen(Some("Полноэкранный режим")),
        ],
    )?;
    let go = Submenu::with_items(
        "Переход",
        true,
        &[
            &cmd("/discover", "Главная", Code::Digit1),
            &cmd("/feed", "Лента", Code::Digit2),
            &cmd("/you", "Медиатека", Code::Digit3),
            &cmd("/you/likes", "Любимые треки", Code::Digit4),
            &cmd("/you/sets", "Плейлисты", Code::Digit5),
            &cmd("/you/albums", "Альбомы", Code::Digit6),
            &cmd("/you/following", "Подписки", Code::Digit7),
            &cmd("/you/history", "История", Code::Digit8),
            &Native::separator(),
            &cmd("track", "Текущий трек", Code::KeyJ),
            &cmd("back", "Назад", Code::BracketLeft),
            &cmd("forward", "Вперёд", Code::BracketRight),
        ],
    )?;
    let player = Submenu::with_items(
        "Плеер",
        true,
        &[
            &cmd("toggle", "Воспроизвести / Пауза", Code::KeyP),
            &shortcut(
                "previous",
                "Предыдущий трек",
                Code::ArrowLeft,
                Modifiers::ALT,
            ),
            &shortcut("next", "Следующий трек", Code::ArrowRight, Modifiers::ALT),
            &cmd("like", "Нравится", Code::KeyL),
            &MenuItem::with_id("shuffle", "Перемешать", true, None),
            &MenuItem::with_id("repeat", "Повтор", true, None),
        ],
    )?;
    let menu = Menu::with_items(&[&app, &file, &edit, &view, &go, &player])?;
    menu.init_for_nsapp();
    Ok(menu)
}

// Tao owns NSApplication.delegate. Supply only the optional Dock menu selector;
// never replace Tao's delegate or override an existing implementation.
thread_local! { static DOCK: OnceCell<Menu> = const { OnceCell::new() }; }
unsafe extern "C-unwind" fn application_dock_menu(
    _: &AnyObject,
    _: Sel,
    _: &NSApplication,
) -> *mut NSMenu {
    DOCK.try_with(|slot| {
        slot.get()
            .map_or(std::ptr::null_mut(), |menu| menu.ns_menu().cast())
    })
    .unwrap_or_default()
}
pub fn dock(menu: &Menu) {
    let Some(mtm) = MainThreadMarker::new() else {
        return;
    };
    let app = NSApplication::sharedApplication(mtm);
    let Some(delegate) = app.delegate() else {
        return;
    };
    let object: &AnyObject = (*delegate).as_ref();
    DOCK.with(|slot| {
        let _ = slot.set(menu.clone());
    });
    // SAFETY: AppKit calls applicationDockMenu: on the main thread. The callback
    // has Objective-C encoding @@:@ and DOCK retains the returned NSMenu.
    unsafe {
        let method: unsafe extern "C-unwind" fn(&AnyObject, Sel, &NSApplication) -> *mut NSMenu =
            application_dock_menu;
        let imp = std::mem::transmute::<
            unsafe extern "C-unwind" fn(&AnyObject, Sel, &NSApplication) -> *mut NSMenu,
            Imp,
        >(method);
        let _ = ffi::class_addMethod(
            std::ptr::from_ref(object.class()).cast_mut(),
            sel!(applicationDockMenu:),
            imp,
            c"@@:@".as_ptr(),
        );
    }
}
