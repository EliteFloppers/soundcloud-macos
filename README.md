# SoundCloud Desktop

Неофициальный плеер для Windows и macOS. В центре работает SoundCloud, слева находится медиатека с фильтрами, справа — карточка текущего трека. Поиск, нижний плеер и эквалайзер остаются на месте при переходах между страницами.

## Какую версию скачать

Скачайте [SoundCloud 1.1.0 на Rust](https://github.com/EliteFloppers/soundcloud-macos/releases/tag/v1.1.0) для своей системы и распакуйте ZIP.

| Система | Скачать | После распаковки |
|---|---|---|
| Windows 10/11 на Intel или AMD | [Windows-x64](https://github.com/EliteFloppers/soundcloud-macos/releases/download/v1.1.0/SoundCloud-1.1.0-Windows-x64.zip) | `SoundCloud.exe` |
| Windows 11 на ARM | [Windows-arm64](https://github.com/EliteFloppers/soundcloud-macos/releases/download/v1.1.0/SoundCloud-1.1.0-Windows-arm64.zip) | `SoundCloud.exe` |
| macOS 12+ на Apple Silicon или Intel | [macOS-universal](https://github.com/EliteFloppers/soundcloud-macos/releases/download/v1.1.0/SoundCloud-1.1.0-macOS-universal.zip) | `SoundCloud.app` |

<details>
<summary>Предыдущая версия 1.0.0 на Swift и C#</summary>

[Все файлы и описание релиза 1.0](https://github.com/EliteFloppers/soundcloud-macos/releases/tag/v1.0.0)

| Платформа | Сборка | Скачать |
|---|---|---|
| macOS 12+ | Universal для Apple Silicon и Intel | [SoundCloud для macOS](https://github.com/EliteFloppers/soundcloud-macos/releases/download/v1.0.0/SoundCloud-1.0.0-macOS-universal.zip) |
| Windows | x64 для Intel / AMD | [SoundCloud для Windows x64](https://github.com/EliteFloppers/soundcloud-macos/releases/download/v1.0.0/SoundCloud-1.0.0-Windows-x64.zip) |
| Windows | ARM64 | [SoundCloud для Windows ARM64](https://github.com/EliteFloppers/soundcloud-macos/releases/download/v1.0.0/SoundCloud-1.0.0-Windows-arm64.zip) |

</details>

### Windows

1. Если предыдущая версия работает, нажмите правой кнопкой на значок в трее и выберите **Выход**.
2. Распакуйте `SoundCloud.exe` в постоянную папку. При обновлении замените прежний файл.
3. Запустите приложение. Оно добавит ярлык в «Пуск» и зарегистрирует `scd://` для текущего пользователя. Нужен [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/). Устанавливать .NET не требуется.

Крестик скрывает окно в трей. Двойной щелчок по значку или повторный запуск возвращает окно. Клавиша `F11` переключает полноэкранный режим. Для выхода нажмите `Ctrl+Q` или выберите **Выход** в трее. У сборки нет подписи Authenticode.

Приложение использует профиль `%LOCALAPPDATA%\SoundCloud\WebView2` и читает настройки и пресеты предыдущей версии из `settings.json` и `equalizer.json`. Вход Google открывается в системном браузере. Если сессия не возвращается в приложение, войдите по электронной почте и паролю SoundCloud.

Переключатель **Передавать трек в Music Presence** в трее разрешает запись данных текущего трека в локальный файл `%LOCALAPPDATA%\SoundCloud\presence-v1.json`. При выключении функции или штатном выходе файл удаляется. На новой установке передача выключена.

### macOS

1. Завершите предыдущую версию через `⌘Q`.
2. Распакуйте архив Universal и перенесите `SoundCloud.app` в «Программы».
3. Откройте приложение и войдите в SoundCloud. Сборка подписана ad-hoc, без Developer ID и нотарификации Apple.

Управление доступно в строке меню, Dock и системном разделе «Исполняется». Комбинация `⌘W` скрывает окно, `⌘Q` завершает приложение. При первом запуске клиент читает последнюю страницу, масштаб и видимость значка из настроек предыдущей версии. Новые настройки сохраняются в `~/Library/Application Support/SoundCloud`.

## Управление

- Введите запрос или вставьте ссылку SoundCloud в верхнюю строку. В медиатеке можно искать по названию и автору, показывать только плейлисты или альбомы.
- В нижней панели находятся перемотка, очередь, лайк, повтор и перемешивание. Громкость меняется во время перетаскивания. Колесо над шкалой меняет уровень на 5 процентных пунктов за шаг, точная прокрутка — на 1.
- Нажмите значок эквалайзера рядом с громкостью. Панель откроется над кнопкой. Перетаскивайте точки или выбирайте полосу клавишами `←` и `→`, затем меняйте усиление с помощью `↑` и `↓`. Клавиша `Esc` закрывает панель.
- Доступны шесть полос от 60 Гц до 15 кГц с усилением от −12 до +12 дБ, шесть готовых пресетов, сохранение своих настроек и сброс. Если браузер ограничивает обработку конкретного потока, панель показывает его статус. Эквалайзер действует только внутри приложения.

| Действие | Windows | macOS |
|---|---|---|
| Воспроизведение или пауза | `Ctrl+P` | `⌘P` |
| Предыдущий или следующий трек | `Ctrl+Alt+←/→` | `⌥⌘←/→` |
| Лайк или переход к треку | `Ctrl+L` / `Ctrl+J` | `⌘L` / `⌘J` |
| Поиск или открытие ссылки | `Ctrl+F` / `Ctrl+O` | `⌘F` / `⌘O` |
| Главная или лента | `Ctrl+1` / `Ctrl+2` | `⌘1` / `⌘2` |
| Любимые треки | `Ctrl+3` | `⌘4` |
| Плейлисты или альбомы | `Ctrl+7` / `Ctrl+8` | `⌘5` / `⌘6` |
| Подписки или история | `Ctrl+4` / `Ctrl+5` | `⌘7` / `⌘8` |
| Назад или вперёд | `Ctrl+[` / `Ctrl+]` | `⌘[` / `⌘]` |
| Масштаб сайта и сброс | `Ctrl+Plus/Minus/0` | `⌘+/−/0` |

Схема `scd://` принимает команды `show`, `play-pause`, `play`, `pause`, `next`, `previous`, `like`, `shuffle`, `repeat`, `queue`, `mute`, `volume/0…100`, `search?q=запрос` и `open/путь`. Например, `Start-Process 'scd://open/you/likes'` в PowerShell или `open 'scd://open/you/likes'` в Terminal.

## Сборка из исходников

Обе платформы используют стабильный [Rust](https://rustup.rs/) и версии зависимостей из `Cargo.lock`. Скрипты проверяют совпадение версии пакета с `VERSION`.

### Windows

Нужны Visual Studio Build Tools с компонентами «Разработка классических приложений на C++», Windows SDK и MSVC для целевой архитектуры. Для сборки ARM64 установите соответствующие инструменты MSVC.

```powershell
rustup default stable-msvc
.\build-windows.ps1
# Для ARM64
rustup target add aarch64-pc-windows-msvc
.\build-windows.ps1 -Runtime win-arm64
```

Результат для x64 находится в `build\windows\win-x64-current\SoundCloud.exe`, для ARM64 — в `build\windows\win-arm64\SoundCloud.exe`. Папку назначения можно изменить параметром `-OutputDirectory`.

### macOS

Установите Xcode Command Line Tools. Скрипт компилирует обе архитектуры, собирает Universal через `lipo` и проверяет подпись.

```bash
rustup target add aarch64-apple-darwin x86_64-apple-darwin
bash build.sh
```

Результат находится в `build/SoundCloud.app`. Для установки в `/Applications` используйте `bash build.sh install`.

### Проверки

```sh
cargo fmt --all -- --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
cargo build --locked
node Tests/roundtrip.test.cjs
```

Тест `roundtrip` запускает отладочную сборку в изолированном профиле и проверяет плеер и эквалайзер в системном веб-движке. Нужен Node.js 24+. Учётная запись не требуется.

В Windows с WebView2 и Chrome или Edge можно дополнительно проверить звуковые фильтры на синтетических сигналах и управление приложением мышью и клавиатурой.

```powershell
node Tests/equalizer.test.cjs
cargo build --locked --features desktop-tests
node Tests/desktop.test.cjs
```

На Mac запустите `swift Tests/BridgeTest.swift .` для проверки обмена с WKWebView на локальной странице.

### Устройство проекта

| Путь | Назначение |
|---|---|
| `src/` | Окна Tao и Wry, состояние плеера и медиатеки, команды, пресеты, настройки, меню и системное управление воспроизведением на Rust |
| `ui/` | Встроенная HTML/CSS-разметка и обработчики интерфейса. Отдельный веб-сервер и Node.js для запуска не нужны |
| `Resources/` | Иконки, метаданные, тема сайта, интеграция с веб-плеером SoundCloud и обработка звука через Web Audio |
| `Tests/`, `Tools/` | Локальные тесты и генерация иконки для macOS |
| `.github/workflows/release.yml` | Проверка и упаковка трёх сборок. Публикация релиза запускается отдельно по тегу или вручную |

Функции плеера зависят от разметки сайта и доступности SoundCloud. Изменения сайта могут потребовать обновления `Resources/bridge.js`.

SoundCloud — товарный знак SoundCloud Global Limited & Co. KG. Клиент не связан с SoundCloud.
