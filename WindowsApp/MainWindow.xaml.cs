using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;
using Drawing = System.Drawing;
using Forms = System.Windows.Forms;

namespace SoundCloud.Windows;

public partial class MainWindow : Window
{
    private static readonly Uri HomeUri = new("https://soundcloud.com/discover");
    private static readonly Brush ActiveBrush = new SolidColorBrush(Color.FromRgb(255, 85, 0));
    private readonly ObservableCollection<LibraryEntry> _library = [];
    private List<LibraryEntry> _allLibraryItems = [];
    private readonly List<PopupWebWindow> _popups = [];
    private readonly DispatcherTimer _positionTimer = new() { Interval = TimeSpan.FromMilliseconds(400) };
    private readonly DispatcherTimer _libraryTimer = new() { Interval = TimeSpan.FromMinutes(5) };
    private CoreWebView2Environment? _webViewEnvironment;
    private PlayerSnapshot _player = new();
    private DateTime _positionReceivedAt = DateTime.UtcNow;
    private DateTime _lastLibraryRefresh = DateTime.MinValue;
    private string _currentPath = "/";
    private string? _filter;
    private Uri? _pendingCommandUrl;
    private Uri? _pendingPageUrl;
    private string _librarySearch = "";
    private Forms.NotifyIcon? _trayIcon;
    private Forms.ToolStripMenuItem? _trayPlayItem;
    private Forms.ToolStripMenuItem? _trayLikeItem;
    private Drawing.Icon? _ownedTrayIcon;
    private IntPtr _trayIconHandle;
    private HwndSource? _windowSource;
    private bool _initializing;
    private bool _isExiting;
    private bool _syncingVolumeSlider;
    private bool _sendingSliderVolume;
    private double? _pendingSliderVolume;

    public MainWindow()
    {
        InitializeComponent();
        InitializeEqualizerPopup();
        LibraryList.ItemsSource = _library;
        _positionTimer.Tick += (_, _) => UpdatePositionDisplay();
        _libraryTimer.Tick += async (_, _) => await RefreshLibraryAsync();
        StateChanged += (_, _) => UpdateWindowStateButton();
        Activated += async (_, _) => await RefreshLibraryAsync(TimeSpan.FromSeconds(60));
    }

    private static string SettingsDirectory =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SoundCloud");

    private static string SettingsPath => Path.Combine(SettingsDirectory, "settings.json");

    private async void Window_Loaded(object sender, RoutedEventArgs e)
    {
        if (_initializing) return;
        _initializing = true;
        try
        {
            Directory.CreateDirectory(SettingsDirectory);
            var settings = LoadSettings();
            if (settings.Zoom is >= 0.5 and <= 3) SoundCloudView.ZoomFactor = settings.Zoom;

            var profileDirectory = Path.Combine(SettingsDirectory, "WebView2");
            _webViewEnvironment = await CoreWebView2Environment.CreateAsync(null, profileDirectory);
            await SoundCloudView.EnsureCoreWebView2Async(_webViewEnvironment);
            var core = SoundCloudView.CoreWebView2;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsZoomControlEnabled = false;
            core.Settings.AreDefaultScriptDialogsEnabled = true;
            core.Settings.IsWebMessageEnabled = true;
            core.WebMessageReceived += WebMessageReceived;
            core.NavigationStarting += NavigationStarting;
            core.NavigationCompleted += NavigationCompleted;
            core.SourceChanged += (_, _) => UpdateNavigationState();
            core.HistoryChanged += (_, _) => UpdateNavigationState();
            core.NewWindowRequested += NewWindowRequested;
            core.DownloadStarting += DownloadStarting;

            await InstallEqualizerAsync(core);
            var bridge = ReadResource("SoundCloud.Windows.bridge.js");
            await core.AddScriptToExecuteOnDocumentCreatedAsync(bridge);
            var css = ReadResource("SoundCloud.Windows.theme.css");
            await core.AddScriptToExecuteOnDocumentCreatedAsync(BuildThemeScript(css));

            CreateTrayIcon();
            UpdateNavigationState();
            var target = _pendingPageUrl
                ?? (Uri.TryCreate(settings.LastUrl, UriKind.Absolute, out var last) && IsMainSite(last) ? last : HomeUri);
            core.Navigate(target.AbsoluteUri);
            _positionTimer.Start();
            _libraryTimer.Start();
        }
        catch (Exception ex)
        {
            MessageBox.Show(this,
                "Не удалось запустить встроенный браузер. Установите Microsoft Edge WebView2 Runtime и попробуйте снова.\n\n" + ex.Message,
                "SoundCloud", MessageBoxButton.OK, MessageBoxImage.Error);
            _isExiting = true;
            Application.Current.Shutdown();
        }
    }

    private static string ReadResource(string name)
    {
        using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)
            ?? throw new FileNotFoundException($"Не найден ресурс {name}.");
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd();
    }

    private static string BuildThemeScript(string css)
    {
        var cssLiteral = JsonSerializer.Serialize(css);
        return """
            (() => {
              if (!['soundcloud.com', 'www.soundcloud.com', 'm.soundcloud.com'].includes(location.hostname)) return;
              const installTheme = () => {
                const root = document.documentElement;
                if (!root) return false;
                if (!document.getElementById('scd-theme')) {
                  const style = document.createElement('style');
                  style.id = 'scd-theme';
                  style.textContent =
            """ + cssLiteral + """
                  ;
                  (document.head || root).appendChild(style);
                }
                return true;
              };
              const forceDark = () => {
                const body = document.body;
                if (body && !body.classList.contains('theme-dark')) {
                  body.classList.remove('theme-light');
                  body.classList.add('theme-dark');
                }
              };
              if (!installTheme()) {
                const rootObserver = new MutationObserver(() => {
                  if (installTheme()) rootObserver.disconnect();
                });
                rootObserver.observe(document, { childList: true });
              }
              const initializeTheme = () => {
                installTheme();
                forceDark();
                if (document.body) {
                  new MutationObserver(forceDark).observe(document.body, { attributes: true, attributeFilter: ['class'] });
                }
              };
              if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', initializeTheme, { once: true });
              } else {
                initializeTheme();
              }
            })();
            """;
    }

    private void WebMessageReceived(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        if (!Uri.TryCreate(e.Source, UriKind.Absolute, out var source) || !IsMainSite(source)) return;
        try
        {
            using var document = JsonDocument.Parse(e.WebMessageAsJson);
            var body = document.RootElement;
            if (!body.TryGetProperty("type", out var typeValue)) return;
            var type = typeValue.GetString();
            if (type == "state" && body.TryGetProperty("state", out var state))
            {
                _player = PlayerSnapshot.FromJson(state);
                _positionReceivedAt = DateTime.UtcNow;
                UpdatePlayerControls();
                UpdatePositionDisplay();
                UpdateTrayMenu();
            }
            else if (type == "library")
            {
                if (body.TryGetProperty("error", out _) && _library.Count > 1) return;
                var items = new List<LibraryEntry>();
                if (body.TryGetProperty("items", out var entries) && entries.ValueKind == JsonValueKind.Array)
                {
                    foreach (var entry in entries.EnumerateArray())
                    {
                        var item = LibraryEntry.FromJson(entry);
                        if (item is not null) items.Add(item);
                    }
                }
                RebuildLibrary(items);
            }
        }
        catch (JsonException)
        {
            // Ignore malformed messages from page scripts.
        }
    }

    private void NavigationStarting(object? sender, CoreWebView2NavigationStartingEventArgs e)
    {
        if (!Uri.TryCreate(e.Uri, UriKind.Absolute, out var uri)) return;
        if (IsGoogleOAuth(uri))
        {
            e.Cancel = true;
            OpenGoogleOAuthExternally(uri, this);
            return;
        }
        if (!IsInternal(uri) && !IsInApp(uri))
        {
            e.Cancel = true;
            OpenExternal(uri);
            return;
        }
        UpdateNavigationState();
    }

    private async void NavigationCompleted(object? sender, CoreWebView2NavigationCompletedEventArgs e)
    {
        UpdateNavigationState();
        if (!e.IsSuccess) return;
        if (_pendingCommandUrl is not null)
        {
            var command = _pendingCommandUrl;
            _pendingCommandUrl = null;
            await DispatchCommandUrlAsync(command);
        }
        _ = CallBridgeAsync("loadLibrary()");
    }

    public void HandleStartupArguments(string[] args)
    {
        var argument = args.FirstOrDefault();
        if (!Uri.TryCreate(argument, UriKind.Absolute, out var url)) return;
        if (url.Scheme.Equals("scd", StringComparison.OrdinalIgnoreCase))
        {
            _pendingCommandUrl = url;
            RestoreFromTray();
        }
        else if (IsMainSite(url) || IsInApp(url))
        {
            _pendingPageUrl = url;
        }
        else
        {
            OpenExternal(url);
        }
    }

    private async Task DispatchCommandUrlAsync(Uri url)
    {
        RestoreFromTray();
        switch (url.Host.ToLowerInvariant())
        {
            case "play-pause":
            case "toggle": await CallBridgeAsync("toggle()"); break;
            case "play": await CallBridgeAsync("play()"); break;
            case "pause": await CallBridgeAsync("pause()"); break;
            case "next": await CallBridgeAsync("next()"); break;
            case "previous":
            case "prev": await CallBridgeAsync("previous()"); break;
            case "like": await CallBridgeAsync("like()"); break;
            case "queue": await CallBridgeAsync("toggleQueue()"); break;
            case "mute": await CallBridgeAsync("toggleMute()"); break;
            case "volume":
                if (double.TryParse(url.AbsolutePath.Trim('/'), System.Globalization.NumberStyles.Float,
                    System.Globalization.CultureInfo.InvariantCulture, out var percent))
                {
                    var value = Math.Clamp(percent, 0, 100) / 100;
                    await CallBridgeAsync($"setVolume({value.ToString("R", System.Globalization.CultureInfo.InvariantCulture)})");
                }
                break;
            case "search":
                var encoded = url.Query.TrimStart('?').Split('&')
                    .FirstOrDefault(item => item.StartsWith("q=", StringComparison.Ordinal));
                if (encoded is not null)
                {
                    var query = Uri.UnescapeDataString(encoded[2..].Replace("+", " "));
                    SearchBox.Text = query;
                    await SearchAsync();
                }
                break;
            case "open":
                var path = url.AbsolutePath;
                if (string.IsNullOrEmpty(path)) path = "/";
                await NavigatePathAsync(path + url.Query + url.Fragment);
                break;
        }
    }

    private async void NewWindowRequested(object? sender, CoreWebView2NewWindowRequestedEventArgs e)
    {
        if (Uri.TryCreate(e.Uri, UriKind.Absolute, out var requested) && IsGoogleOAuth(requested))
        {
            e.Handled = true;
            OpenGoogleOAuthExternally(requested, this);
            return;
        }
        if (Uri.TryCreate(e.Uri, UriKind.Absolute, out requested)
            && !IsInternal(requested) && !IsInApp(requested))
        {
            e.Handled = true;
            OpenExternal(requested);
            return;
        }

        if (_webViewEnvironment is null)
        {
            e.Handled = true;
            return;
        }

        var deferral = e.GetDeferral();
        PopupWebWindow? popup = null;
        try
        {
            popup = new PopupWebWindow(_webViewEnvironment);
            popup.Closed += (_, _) => _popups.Remove(popup);
            _popups.Add(popup);
            popup.Owner = this;
            popup.Show();
            await popup.InitializeAsync();
            e.NewWindow = popup.WebView.CoreWebView2;
            e.Handled = true;
        }
        catch (Exception ex)
        {
            popup?.Close();
            e.Handled = true;
            MessageBox.Show(this, "Не удалось открыть окно входа.\n\n" + ex.Message, "SoundCloud",
                MessageBoxButton.OK, MessageBoxImage.Warning);
        }
        finally
        {
            deferral.Complete();
        }
    }

    private void DownloadStarting(object? sender, CoreWebView2DownloadStartingEventArgs e)
    {
        var downloads = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        downloads = Path.Combine(downloads, "Downloads");
        Directory.CreateDirectory(downloads);
        var name = CleanFileName(e.ResultFilePath is { Length: > 0 } ? Path.GetFileName(e.ResultFilePath) : e.DownloadOperation?.ResultFilePath);
        if (string.IsNullOrWhiteSpace(name)) name = "SoundCloud download";
        if (!Path.HasExtension(name)) name += ".mp3";
        e.ResultFilePath = UniqueFilePath(downloads, name);
    }

    private static string? CleanFileName(string? name)
    {
        if (string.IsNullOrWhiteSpace(name)) return null;
        foreach (var invalid in Path.GetInvalidFileNameChars()) name = name.Replace(invalid, '_');
        return name.Trim();
    }

    private static string UniqueFilePath(string folder, string filename)
    {
        var stem = Path.GetFileNameWithoutExtension(filename);
        var extension = Path.GetExtension(filename);
        var candidate = Path.Combine(folder, filename);
        for (var suffix = 2; File.Exists(candidate); suffix++)
            candidate = Path.Combine(folder, $"{stem} ({suffix}){extension}");
        return candidate;
    }

    private async Task RefreshLibraryAsync(TimeSpan? minimumInterval = null)
    {
        if (SoundCloudView.CoreWebView2 is null) return;
        if (DateTime.UtcNow - _lastLibraryRefresh < (minimumInterval ?? TimeSpan.Zero)) return;
        _lastLibraryRefresh = DateTime.UtcNow;
        await CallBridgeAsync("loadLibrary()");
    }

    private void RebuildLibrary(IReadOnlyList<LibraryEntry> items, bool updateCache = true)
    {
        if (updateCache) _allLibraryItems = items.ToList();
        _library.Clear();
        if (_filter != "albums" && MatchesLibrarySearch("Любимые треки", "Плейлист"))
        {
            _library.Add(new LibraryEntry
            {
                Title = "Любимые треки",
                Subtitle = "Плейлист",
                Url = new Uri("https://soundcloud.com/you/likes"),
                Kind = "playlist",
                IsLikedTracks = true
            });
        }

        foreach (var item in _allLibraryItems)
            if (_filter switch
                {
                    "albums" => item.Kind == "album",
                    "playlists" => item.Kind != "album",
                    _ => true
                } && MatchesLibrarySearch(item.Title, item.Subtitle))
                _library.Add(item);
    }

    private bool MatchesLibrarySearch(string title, string subtitle) =>
        string.IsNullOrWhiteSpace(_librarySearch)
        || title.Contains(_librarySearch, StringComparison.CurrentCultureIgnoreCase)
        || subtitle.Contains(_librarySearch, StringComparison.CurrentCultureIgnoreCase);

    private void UpdatePlayerControls()
    {
        TrackTitle.Text = _player.HasTrack && !string.IsNullOrWhiteSpace(_player.Title) ? _player.Title : "Выберите трек";
        TrackArtist.Text = _player.HasTrack ? _player.Artist : "";
        LikeButton.Content = _player.Liked ? "♥" : "♡";
        LikeButton.Foreground = _player.Liked ? ActiveBrush : (Brush)FindResource("SubtextBrush");
        PlayPauseButton.Content = _player.Playing ? "Ⅱ" : "▶";
        PlayPauseButton.ToolTip = _player.Playing ? "Пауза" : "Воспроизвести";
        ShuffleButton.Foreground = _player.Shuffle ? ActiveBrush : (Brush)FindResource("SubtextBrush");
        RepeatButton.Content = _player.Repeat switch { "one" => "↻₁", "all" => "↻", _ => "↻" };
        RepeatButton.Foreground = _player.Repeat == "none" ? (Brush)FindResource("SubtextBrush") : ActiveBrush;
        RepeatButton.ToolTip = _player.Repeat switch { "one" => "Повтор одного трека", "all" => "Повтор всех треков", _ => "Повтор выключен" };
        QueueButton.Foreground = _player.QueueVisible ? ActiveBrush : (Brush)FindResource("SubtextBrush");
        DetailLikeButton.Content = _player.Liked ? "♥" : "♡";
        DetailLikeButton.Foreground = _player.Liked ? ActiveBrush : (Brush)FindResource("SubtextBrush");
        UpdateVolumeControls();
        DetailTrackTitle.Text = _player.HasTrack && !string.IsNullOrWhiteSpace(_player.Title) ? _player.Title : "Пока ничего не играет";
        DetailTrackArtist.Text = _player.HasTrack ? _player.Artist : "Выбери трек на SoundCloud";
        DetailInfoText.Text = _player.HasTrack && !string.IsNullOrWhiteSpace(_player.Artist)
            ? $"{_player.Title}\n{_player.Artist}"
            : "Здесь появится информация о текущем треке";

        var enabled = _player.HasTrack;
        LikeButton.IsEnabled = enabled;
        ShuffleButton.IsEnabled = enabled;
        PreviousButton.IsEnabled = enabled;
        NextButton.IsEnabled = enabled;
        RepeatButton.IsEnabled = enabled;
        QueueButton.IsEnabled = enabled;
        DetailLikeButton.IsEnabled = enabled;

        SetImage(ArtworkImage, _player.Artwork);
        SetImage(DetailArtworkImage, _player.Artwork);
    }

    private void UpdatePositionDisplay()
    {
        var position = _player.Position;
        if (_player.Playing) position += (DateTime.UtcNow - _positionReceivedAt).TotalSeconds;
        if (_player.Duration > 0) position = Math.Min(position, _player.Duration);
        PositionText.Text = FormatTime(position);
        DurationText.Text = FormatTime(_player.Duration);
        if (!ProgressSlider.IsMouseCaptureWithin && !ProgressSlider.IsKeyboardFocusWithin)
        {
            ProgressSlider.Maximum = Math.Max(1, _player.Duration);
            ProgressSlider.Value = Math.Clamp(position, 0, Math.Max(1, _player.Duration));
        }
    }

    private static string FormatTime(double seconds)
    {
        if (!double.IsFinite(seconds) || seconds < 0) seconds = 0;
        var time = TimeSpan.FromSeconds(seconds);
        return time.TotalHours >= 1
            ? $"{(int)time.TotalHours}:{time.Minutes:00}:{time.Seconds:00}"
            : $"{time.Minutes}:{time.Seconds:00}";
    }

    private static void SetImage(System.Windows.Controls.Image image, string? url)
    {
        image.Source = null;
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme is not ("https" or "http")) return;
        try
        {
            image.Source = new BitmapImage(uri);
        }
        catch (IOException)
        {
            // Artwork is optional and can be unavailable while the track still plays.
        }
    }

    private async Task<string?> CallBridgeAsync(string expression)
    {
        var core = SoundCloudView.CoreWebView2;
        if (core is null) return null;
        try
        {
            return await core.ExecuteScriptAsync($"window.__scd ? window.__scd.{expression} : null");
        }
        catch (InvalidOperationException)
        {
            return null;
        }
    }

    private async Task NavigatePathAsync(string path)
    {
        if (SoundCloudView.CoreWebView2 is null) return;
        _currentPath = path;
        UpdateNavigationState();
        var result = await CallBridgeAsync($"navigate({JsonSerializer.Serialize(path)})");
        if (result is null or "null")
        {
            var target = new Uri(HomeUri, path.StartsWith('/') ? path : "/" + path);
            SoundCloudView.CoreWebView2.Navigate(target.AbsoluteUri);
        }
    }

    private async Task OpenUrlAsync(Uri url)
    {
        if (!IsInApp(url))
        {
            OpenExternal(url);
            return;
        }

        if (IsMainSite(url) && SoundCloudView.CoreWebView2 is not null
            && SoundCloudView.Source is { } current && IsMainSite(current))
        {
            var components = url.PathAndQuery + url.Fragment;
            await NavigatePathAsync(string.IsNullOrEmpty(components) ? "/" : components);
        }
        else if (SoundCloudView.CoreWebView2 is not null)
        {
            SoundCloudView.CoreWebView2.Navigate(url.AbsoluteUri);
        }
    }

    private async Task SearchAsync()
    {
        var query = SearchBox.Text.Trim();
        if (query.Length == 0) return;
        var result = await CallBridgeAsync($"search({JsonSerializer.Serialize(query)})");
        if (result is null or "null")
            await NavigatePathAsync("/search?q=" + Uri.EscapeDataString(query));
    }

    private void UpdateNavigationState()
    {
        if (SoundCloudView.CoreWebView2 is null) return;
        BackButton.IsEnabled = SoundCloudView.CoreWebView2.CanGoBack;
        ForwardButton.IsEnabled = SoundCloudView.CoreWebView2.CanGoForward;
        if (SoundCloudView.Source is { } uri && IsMainSite(uri))
        {
            _currentPath = uri.PathAndQuery + uri.Fragment;
            if (string.IsNullOrEmpty(_currentPath)) _currentPath = "/";
        }
    }

    private static bool IsMainSite(Uri uri) => uri.Scheme is "https" or "http"
        && uri.Host.ToLowerInvariant() is "soundcloud.com" or "www.soundcloud.com" or "m.soundcloud.com";

    private static bool IsInApp(Uri uri)
    {
        if (uri.Scheme is not ("https" or "http")) return false;
        var host = uri.Host.ToLowerInvariant();
        if (host is "soundcloud.com" or "www.soundcloud.com" or "m.soundcloud.com" or "on.soundcloud.com"
            or "secure.soundcloud.com" or "api-auth.soundcloud.com" or "checkout.soundcloud.com"
            or "appleid.apple.com")
            return true;
        return (host == "facebook.com" || host.EndsWith(".facebook.com", StringComparison.Ordinal))
               && (uri.AbsolutePath.Contains("oauth", StringComparison.OrdinalIgnoreCase)
                   || uri.AbsolutePath.StartsWith("/login", StringComparison.OrdinalIgnoreCase));
    }

    internal static bool IsGoogleOAuth(Uri uri) =>
        uri.Host.Equals("accounts.google.com", StringComparison.OrdinalIgnoreCase);

    internal static void OpenGoogleOAuthExternally(Uri uri, Window? owner)
    {
        MessageBox.Show(owner,
            "Google не разрешает авторизацию во встроенных браузерах. Запрос будет открыт во внешнем браузере. " +
            "SoundCloud может не передать эту сессию обратно приложению; для входа здесь используйте пароль SoundCloud.",
            "Вход через Google", MessageBoxButton.OK, MessageBoxImage.Information);
        OpenExternal(uri);
    }

    private static bool IsInternal(Uri uri) =>
        uri.Scheme is "about" or "blob" or "data" or "javascript" or "file";

    private static void OpenExternal(Uri uri)
    {
        try { Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true }); }
        catch (Exception ex) { MessageBox.Show("Не удалось открыть ссылку:\n" + ex.Message, "SoundCloud", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }

    private void Back_Click(object sender, RoutedEventArgs e)
    {
        if (SoundCloudView.CoreWebView2?.CanGoBack == true) SoundCloudView.CoreWebView2.GoBack();
    }

    private void Forward_Click(object sender, RoutedEventArgs e)
    {
        if (SoundCloudView.CoreWebView2?.CanGoForward == true) SoundCloudView.CoreWebView2.GoForward();
    }

    private async void Home_Click(object sender, RoutedEventArgs e) => await NavigatePathAsync("/discover");

    private async void NavigateButton_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is string path) await NavigatePathAsync(path);
    }

    private async void SearchBox_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        e.Handled = true;
        await SearchAsync();
    }

    private void SearchBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        SearchPlaceholderText.Visibility = string.IsNullOrEmpty(SearchBox.Text) ? Visibility.Visible : Visibility.Collapsed;
    }

    private void SearchBox_GotKeyboardFocus(object sender, KeyboardFocusChangedEventArgs e)
    {
        if (SearchBox.Text.Length > 0) SearchBox.SelectAll();
    }

    private async void Upload_Click(object sender, RoutedEventArgs e) => await NavigatePathAsync("/upload");

    private void Filter_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is not string filter) return;
        _filter = filter == "all" || _filter == filter ? null : filter;
        var inactive = (Brush)FindResource("ElevatedBrush");
        EverythingFilterButton.Background = _filter is null ? Brushes.White : inactive;
        EverythingFilterButton.Foreground = _filter is null ? Brushes.Black : Brushes.White;
        PlaylistsFilterButton.Background = _filter == "playlists" ? Brushes.White : inactive;
        PlaylistsFilterButton.Foreground = _filter == "playlists" ? Brushes.Black : Brushes.White;
        AlbumsFilterButton.Background = _filter == "albums" ? Brushes.White : inactive;
        AlbumsFilterButton.Foreground = _filter == "albums" ? Brushes.Black : Brushes.White;
        RebuildLibrary(_allLibraryItems, updateCache: false);
    }

    private void LibrarySearch_TextChanged(object sender, TextChangedEventArgs e)
    {
        _librarySearch = LibrarySearchBox.Text.Trim();
        RebuildLibrary(_allLibraryItems, updateCache: false);
    }

    private void LibraryFocus_Click(object sender, RoutedEventArgs e)
    {
        LibrarySearchBox.Focus();
    }

    private async void Profile_Click(object sender, RoutedEventArgs e) => await NavigatePathAsync("/you");

    private void Minimize_Click(object sender, RoutedEventArgs e) => SystemCommands.MinimizeWindow(this);

    private void MaximizeRestore_Click(object sender, RoutedEventArgs e)
    {
        if (WindowState == WindowState.Maximized)
            SystemCommands.RestoreWindow(this);
        else
            SystemCommands.MaximizeWindow(this);
        UpdateWindowStateButton();
    }

    private void UpdateWindowStateButton()
    {
        if (MaximizeButton is null) return;
        var maximized = WindowState == WindowState.Maximized;
        MaximizeButton.Content = maximized ? "❐" : "□";
        MaximizeButton.ToolTip = maximized ? "Восстановить" : "Развернуть";
    }

    private void CloseWindow_Click(object sender, RoutedEventArgs e) => Close();

    private void TitleBar_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is DependencyObject source
            && (FindVisualAncestor<Button>(source) is not null || FindVisualAncestor<TextBox>(source) is not null))
            return;

        if (e.ClickCount == 2)
        {
            MaximizeRestore_Click(this, new RoutedEventArgs());
            return;
        }
        if (WindowState != WindowState.Maximized) DragMove();
    }

    private static T? FindVisualAncestor<T>(DependencyObject? source) where T : DependencyObject
    {
        while (source is not null)
        {
            if (source is T match) return match;
            source = VisualTreeHelper.GetParent(source);
        }
        return null;
    }

    private async void LibraryList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (LibraryList.SelectedItem is not LibraryEntry item) return;
        LibraryList.SelectedItem = null;
        await OpenUrlAsync(item.Url);
    }

    private async void ProgressSlider_Commit(object sender, RoutedEventArgs e)
    {
        if (_player.Duration <= 0) return;
        var seconds = Math.Clamp(ProgressSlider.Value, 0, _player.Duration);
        _player.Position = seconds;
        _positionReceivedAt = DateTime.UtcNow;
        await CallBridgeAsync($"seek({seconds.ToString("R", System.Globalization.CultureInfo.InvariantCulture)})");
        UpdatePositionDisplay();
    }

    private void UpdateVolumeControls()
    {
        // Incoming player snapshots can lag a drag or a series of wheel steps.
        if (_sendingSliderVolume || VolumeSlider.IsMouseCaptureWithin) return;

        _syncingVolumeSlider = true;
        VolumeSlider.Value = _player.Muted ? 0 : _player.Volume;
        _syncingVolumeSlider = false;
        UpdateMuteButton(_player.Volume, _player.Muted);
    }

    private void UpdateMuteButton(double volume, bool muted)
    {
        MuteButton.Content = muted || volume < 0.5 ? "◖" : "◖))";
        MuteButton.ToolTip = muted ? "Включить звук" : "Выключить звук";
    }

    private void VolumeSlider_MouseWheel(object sender, MouseWheelEventArgs e)
    {
        const double wheelUnitsPerNotch = 120;
        var slider = (Slider)sender;
        var value = slider.Value + slider.SmallChange * (e.Delta / wheelUnitsPerNotch);
        slider.Value = Math.Clamp(value, slider.Minimum, slider.Maximum);
        e.Handled = true;
    }

    private async void VolumeSlider_ValueChanged(object sender, RoutedPropertyChangedEventArgs<double> e)
    {
        if (_syncingVolumeSlider || SoundCloudView?.CoreWebView2 is null) return;

        _pendingSliderVolume = e.NewValue;
        UpdateMuteButton(e.NewValue, muted: false);
        if (_sendingSliderVolume) return;

        // Send the newest value as soon as the current browser call completes.
        _sendingSliderVolume = true;
        try
        {
            while (_pendingSliderVolume is double value)
            {
                _pendingSliderVolume = null;
                await CallBridgeAsync($"setVolume({value.ToString("R", System.Globalization.CultureInfo.InvariantCulture)})");
            }
        }
        finally
        {
            _sendingSliderVolume = false;
        }
    }

    private async void Like_Click(object sender, RoutedEventArgs e) => await CallBridgeAsync("like()");
    private async void Shuffle_Click(object sender, RoutedEventArgs e) => await CallBridgeAsync("shuffle()");
    private async void Previous_Click(object sender, RoutedEventArgs e) => await CallBridgeAsync("previous()");
    private async void Next_Click(object sender, RoutedEventArgs e) => await CallBridgeAsync("next()");
    private async void Repeat_Click(object sender, RoutedEventArgs e) => await CallBridgeAsync("repeat()");
    private async void Queue_Click(object sender, RoutedEventArgs e) => await CallBridgeAsync("toggleQueue()");
    private async void PlayPause_Click(object sender, RoutedEventArgs e) => await CallBridgeAsync("toggle()");

    private async void Mute_Click(object sender, RoutedEventArgs e)
    {
        _player.Muted = !_player.Muted;
        await CallBridgeAsync("toggleMute()");
        UpdatePlayerControls();
    }

    private async void Artwork_Click(object sender, System.Windows.Input.MouseButtonEventArgs e) => await OpenCurrentTrackAsync();

    private async void OpenCurrentTrack_Click(object sender, RoutedEventArgs e) => await OpenCurrentTrackAsync();

    private async Task OpenCurrentTrackAsync()
    {
        if (_player.TrackUrl is not null) await OpenUrlAsync(_player.TrackUrl);
    }

    private async void Artist_Click(object sender, System.Windows.Input.MouseButtonEventArgs e)
    {
        if (_player.ArtistUrl is not null) await OpenUrlAsync(_player.ArtistUrl);
    }

    private async void Window_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key is Key.MediaPlayPause) { await CallBridgeAsync("toggle()"); e.Handled = true; return; }
        if (e.Key is Key.MediaNextTrack) { await CallBridgeAsync("next()"); e.Handled = true; return; }
        if (e.Key is Key.MediaPreviousTrack) { await CallBridgeAsync("previous()"); e.Handled = true; return; }
        if (e.Key is Key.MediaStop) { await CallBridgeAsync("pause()"); e.Handled = true; return; }
        if (Keyboard.FocusedElement is TextBox or PasswordBox) return;

        var ctrl = (Keyboard.Modifiers & ModifierKeys.Control) != 0;
        var alt = (Keyboard.Modifiers & ModifierKeys.Alt) != 0;
        if (ctrl && alt && e.Key == Key.Right) { await CallBridgeAsync("next()"); e.Handled = true; }
        else if (ctrl && alt && e.Key == Key.Left) { await CallBridgeAsync("previous()"); e.Handled = true; }
        else if (ctrl && e.Key == Key.P) { await CallBridgeAsync("toggle()"); e.Handled = true; }
        else if (ctrl && e.Key == Key.L) { await CallBridgeAsync("like()"); e.Handled = true; }
        else if (ctrl && e.Key == Key.F) { SearchBox.Focus(); e.Handled = true; }
        else if (ctrl && e.Key == Key.J && _player.TrackUrl is not null) { await OpenUrlAsync(_player.TrackUrl); e.Handled = true; }
        else if (ctrl && e.Key == Key.U) { await NavigatePathAsync("/upload"); e.Handled = true; }
        else if (ctrl && e.Key == Key.O) { await PromptForLinkAsync(); e.Handled = true; }
        else if (ctrl && e.Key == Key.OemOpenBrackets) { Back_Click(this, new RoutedEventArgs()); e.Handled = true; }
        else if (ctrl && e.Key == Key.OemCloseBrackets) { Forward_Click(this, new RoutedEventArgs()); e.Handled = true; }
        else if (ctrl && e.Key == Key.D0) { SoundCloudView.ZoomFactor = 1; e.Handled = true; }
        else if (ctrl && (e.Key == Key.OemPlus || e.Key == Key.Add)) { SoundCloudView.ZoomFactor = Math.Min(3, SoundCloudView.ZoomFactor * 1.1); e.Handled = true; }
        else if (ctrl && (e.Key == Key.OemMinus || e.Key == Key.Subtract)) { SoundCloudView.ZoomFactor = Math.Max(0.5, SoundCloudView.ZoomFactor / 1.1); e.Handled = true; }
        else if (ctrl && (int)e.Key >= (int)Key.D1 && (int)e.Key <= (int)Key.D8)
        {
            var section = (int)e.Key - (int)Key.D1;
            var paths = new[] { "/discover", "/feed", "/you/likes", "/you/following", "/you/history", "/you/likes", "/you/sets", "/you/albums" };
            await NavigatePathAsync(paths[section]);
            e.Handled = true;
        }
    }

    private async Task PromptForLinkAsync()
    {
        var dialog = new Window
        {
            Title = "Открыть ссылку SoundCloud",
            Owner = this,
            Width = 480,
            Height = 170,
            ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = (Brush)FindResource("PanelBrush"),
            Foreground = Brushes.White
        };
        var layout = new DockPanel { Margin = new Thickness(16) };
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        var open = new Button { Content = "Открыть", IsDefault = true, MinWidth = 90, Margin = new Thickness(0, 8, 8, 0), Padding = new Thickness(12, 5, 12, 5) };
        var cancel = new Button { Content = "Отмена", IsCancel = true, MinWidth = 90, Margin = new Thickness(0, 8, 0, 0), Padding = new Thickness(12, 5, 12, 5) };
        buttons.Children.Add(open);
        buttons.Children.Add(cancel);
        DockPanel.SetDock(buttons, Dock.Bottom);
        layout.Children.Add(buttons);
        var input = new TextBox { Text = "https://soundcloud.com/", Margin = new Thickness(0, 8, 0, 0), Padding = new Thickness(8) };
        layout.Children.Add(input);
        dialog.Content = layout;
        open.Click += (_, _) => dialog.DialogResult = true;
        dialog.Loaded += (_, _) => { input.Focus(); input.SelectAll(); };
        if (dialog.ShowDialog() != true) return;
        var candidate = input.Text.Trim();
        if (!candidate.Contains("://", StringComparison.Ordinal)) candidate = "https://" + candidate;
        if (!Uri.TryCreate(candidate, UriKind.Absolute, out var url) || !IsInApp(url))
        {
            MessageBox.Show(this, "Укажите действующую ссылку SoundCloud.", "SoundCloud", MessageBoxButton.OK, MessageBoxImage.Information);
            return;
        }
        await OpenUrlAsync(url);
    }

    private void CreateTrayIcon()
    {
        if (_trayIcon is not null) return;
        var contextMenu = new Forms.ContextMenuStrip();
        contextMenu.Items.Add("Показать SoundCloud", null, (_, _) => RestoreFromTray());
        contextMenu.Items.Add(new Forms.ToolStripSeparator());
        _trayPlayItem = new Forms.ToolStripMenuItem("Воспроизвести", null, async (_, _) => await CallBridgeAsync("toggle()"));
        contextMenu.Items.Add(_trayPlayItem);
        contextMenu.Items.Add("Предыдущий трек", null, async (_, _) => await CallBridgeAsync("previous()"));
        contextMenu.Items.Add("Следующий трек", null, async (_, _) => await CallBridgeAsync("next()"));
        _trayLikeItem = new Forms.ToolStripMenuItem("Нравится", null, async (_, _) => await CallBridgeAsync("like()"));
        contextMenu.Items.Add(_trayLikeItem);
        contextMenu.Items.Add(new Forms.ToolStripSeparator());
        contextMenu.Items.Add("Выход", null, (_, _) => ExitApplication());
        contextMenu.Opening += (_, _) => UpdateTrayMenu();

        _trayIcon = new Forms.NotifyIcon
        {
            Text = "SoundCloud",
            Icon = CreateTrayDrawingIcon(),
            ContextMenuStrip = contextMenu,
            Visible = true
        };
        _trayIcon.DoubleClick += (_, _) => RestoreFromTray();
        UpdateTrayMenu();
    }

    private Drawing.Icon CreateTrayDrawingIcon()
    {
        using var bitmap = new Drawing.Bitmap(64, 64);
        using (var graphics = Drawing.Graphics.FromImage(bitmap))
        {
            graphics.SmoothingMode = Drawing.Drawing2D.SmoothingMode.AntiAlias;
            graphics.Clear(Drawing.Color.FromArgb(255, 85, 0));
            var bars = new[] { (x: 9, h: 15, w: 5), (x: 18, h: 27, w: 7), (x: 30, h: 40, w: 9), (x: 44, h: 29, w: 7), (x: 55, h: 18, w: 5) };
            using var brush = new Drawing.SolidBrush(Drawing.Color.White);
            foreach (var bar in bars)
                graphics.FillRoundedRectangle(brush, new Drawing.Rectangle(bar.x - bar.w / 2, 32 - bar.h / 2, bar.w, bar.h), Math.Max(2, bar.w / 2));
        }
        _trayIconHandle = bitmap.GetHicon();
        _ownedTrayIcon = Drawing.Icon.FromHandle(_trayIconHandle);
        return _ownedTrayIcon;
    }

    private void UpdateTrayMenu()
    {
        if (_trayPlayItem is not null) _trayPlayItem.Text = _player.Playing ? "Пауза" : "Воспроизвести";
        if (_trayLikeItem is not null) _trayLikeItem.Text = _player.Liked ? "Убрать из любимых треков" : "Добавить в любимые треки";
        if (_trayIcon is not null)
            _trayIcon.Text = string.IsNullOrWhiteSpace(_player.Title) ? "SoundCloud" : "SoundCloud — " + _player.Title[..Math.Min(45, _player.Title.Length)];
    }

    private void RestoreFromTray()
    {
        Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
    }

    private void ExitApplication()
    {
        _isExiting = true;
        _trayIcon?.Dispose();
        _trayIcon = null;
        _ownedTrayIcon?.Dispose();
        _ownedTrayIcon = null;
        if (_trayIconHandle != IntPtr.Zero) { DestroyIcon(_trayIconHandle); _trayIconHandle = IntPtr.Zero; }
        Close();
    }

    private void Window_Closing(object? sender, CancelEventArgs e)
    {
        if (!_isExiting)
        {
            e.Cancel = true;
            Hide();
            return;
        }

        _positionTimer.Stop();
        _libraryTimer.Stop();
        SaveSettings();
        foreach (var popup in _popups.ToArray()) popup.Close();
        _trayIcon?.Dispose();
        _trayIcon = null;
        _ownedTrayIcon?.Dispose();
        _ownedTrayIcon = null;
        if (_trayIconHandle != IntPtr.Zero) { DestroyIcon(_trayIconHandle); _trayIconHandle = IntPtr.Zero; }
    }

    private void SaveSettings()
    {
        try
        {
            Directory.CreateDirectory(SettingsDirectory);
            var current = SoundCloudView.Source;
            if (current is not null && IsMainSite(current))
            {
                var settings = new AppSettings(current.AbsoluteUri, SoundCloudView.ZoomFactor);
                File.WriteAllText(SettingsPath, JsonSerializer.Serialize(settings, new JsonSerializerOptions { WriteIndented = true }));
            }
        }
        catch (IOException)
        {
            // A settings write failure should not keep the player from closing.
        }
    }

    private static AppSettings LoadSettings()
    {
        try
        {
            if (File.Exists(SettingsPath))
                return JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(SettingsPath)) ?? new AppSettings();
        }
        catch (Exception ex) when (ex is IOException or JsonException)
        {
            // Ignore a stale or incomplete settings file.
        }
        return new AppSettings();
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        var handle = new WindowInteropHelper(this).Handle;
        _windowSource = HwndSource.FromHwnd(handle);
        _windowSource?.AddHook(WindowMessageHook);
        _windowSource?.AddHook(WindowWorkArea.HandleMessage);
        try
        {
            var darkMode = 1;
            var result = DwmSetWindowAttribute(handle, 20, ref darkMode, sizeof(int));
            if (result != 0) _ = DwmSetWindowAttribute(handle, 19, ref darkMode, sizeof(int));
        }
        catch (DllNotFoundException)
        {
        }
    }

    private IntPtr WindowMessageHook(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        const int WmAppCommand = 0x0319;
        if (msg != WmAppCommand) return IntPtr.Zero;
        var command = (lParam.ToInt64() >> 16) & 0x7ff;
        switch (command)
        {
            case 11: _ = CallBridgeAsync("next()"); handled = true; break;
            case 12: _ = CallBridgeAsync("previous()"); handled = true; break;
            case 13: _ = CallBridgeAsync("pause()"); handled = true; break;
            case 14: _ = CallBridgeAsync("toggle()"); handled = true; break;
        }
        return IntPtr.Zero;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    [DllImport("dwmapi.dll", PreserveSig = true)]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int valueSize);

    private sealed record AppSettings(string? LastUrl = null, double Zoom = 1);
}

internal sealed class PlayerSnapshot
{
    public bool HasTrack { get; set; }
    public bool Playing { get; set; }
    public string Title { get; set; } = "";
    public string Artist { get; set; } = "";
    public string? Artwork { get; set; }
    public double Position { get; set; }
    public double Duration { get; set; }
    public bool Liked { get; set; }
    public bool Shuffle { get; set; }
    public string Repeat { get; set; } = "none";
    public Uri? TrackUrl { get; set; }
    public Uri? ArtistUrl { get; set; }
    public bool QueueVisible { get; set; }
    public double Volume { get; set; } = 1;
    public bool Muted { get; set; }

    public static PlayerSnapshot FromJson(JsonElement json) => new()
    {
        HasTrack = GetBool(json, "hasTrack"),
        Playing = GetBool(json, "playing"),
        Title = GetString(json, "title"),
        Artist = GetString(json, "artist"),
        Artwork = GetString(json, "artwork"),
        Position = GetNumber(json, "position"),
        Duration = GetNumber(json, "duration"),
        Liked = GetBool(json, "liked"),
        Shuffle = GetBool(json, "shuffle"),
        Repeat = GetString(json, "repeat", "none"),
        TrackUrl = GetUri(json, "url"),
        ArtistUrl = GetUri(json, "artistUrl"),
        QueueVisible = GetBool(json, "queueVisible"),
        Volume = Math.Clamp(GetNumber(json, "volume", 1), 0, 1),
        Muted = GetBool(json, "muted")
    };

    private static bool GetBool(JsonElement json, string name) =>
        json.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.True;

    private static string GetString(JsonElement json, string name, string fallback = "") =>
        json.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String
            ? value.GetString() ?? fallback : fallback;

    private static double GetNumber(JsonElement json, string name, double fallback = 0) =>
        json.TryGetProperty(name, out var value) && value.TryGetDouble(out var number) && double.IsFinite(number)
            ? number : fallback;

    private static Uri? GetUri(JsonElement json, string name) =>
        Uri.TryCreate(GetString(json, name), UriKind.Absolute, out var uri) ? uri : null;
}

internal sealed class LibraryEntry
{
    public string Title { get; init; } = "";
    public string Subtitle { get; init; } = "";
    public Uri Url { get; init; } = new("https://soundcloud.com/");
    public string Kind { get; init; } = "playlist";
    public bool IsLikedTracks { get; init; }
    public BitmapImage? Artwork { get; init; }

    public static LibraryEntry? FromJson(JsonElement json)
    {
        var title = json.TryGetProperty("title", out var titleValue) ? titleValue.GetString() : null;
        var link = json.TryGetProperty("url", out var urlValue) ? urlValue.GetString() : null;
        if (string.IsNullOrWhiteSpace(title) || !Uri.TryCreate(link, UriKind.Absolute, out var url)) return null;
        var kind = json.TryGetProperty("kind", out var kindValue) ? kindValue.GetString() ?? "playlist" : "playlist";
        var owner = json.TryGetProperty("owner", out var ownerValue) ? ownerValue.GetString() ?? "" : "";
        var label = kind switch { "album" => "Альбом", "station" => "Станция", _ => "Плейлист" };
        var artworkUrl = json.TryGetProperty("artwork", out var artworkValue) ? artworkValue.GetString() : null;
        BitmapImage? artwork = null;
        if (Uri.TryCreate(artworkUrl, UriKind.Absolute, out var artworkUri))
        {
            try { artwork = new BitmapImage(artworkUri); }
            catch (IOException) { }
        }
        return new LibraryEntry
        {
            Title = title,
            Subtitle = string.IsNullOrEmpty(owner) ? label : $"{label} • {owner}",
            Url = url,
            Kind = kind,
            Artwork = artwork
        };
    }
}

internal sealed class PopupWebWindow : Window
{
    private readonly CoreWebView2Environment _environment;
    public WebView2 WebView { get; } = new();

    public PopupWebWindow(CoreWebView2Environment environment)
    {
        _environment = environment;
        Title = "Вход в SoundCloud";
        Width = 520;
        Height = 680;
        MinWidth = 360;
        MinHeight = 420;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        Background = Brushes.Black;
        Content = WebView;
    }

    public async Task InitializeAsync()
    {
        await WebView.EnsureCoreWebView2Async(_environment);
        WebView.CoreWebView2.Settings.AreDefaultScriptDialogsEnabled = true;
        WebView.CoreWebView2.NavigationStarting += (_, e) =>
        {
            if (!Uri.TryCreate(e.Uri, UriKind.Absolute, out var uri)) return;
            var host = uri.Host.ToLowerInvariant();
            if (MainWindow.IsGoogleOAuth(uri))
            {
                e.Cancel = true;
                MainWindow.OpenGoogleOAuthExternally(uri, this);
                Close();
                return;
            }
            var isAuth = host is "soundcloud.com" or "www.soundcloud.com" or "secure.soundcloud.com"
                or "api-auth.soundcloud.com" or "appleid.apple.com"
                || (host.EndsWith(".facebook.com", StringComparison.Ordinal)
                    && (uri.AbsolutePath.Contains("oauth", StringComparison.OrdinalIgnoreCase)
                        || uri.AbsolutePath.StartsWith("/login", StringComparison.OrdinalIgnoreCase)));
            if (isAuth) return;
            e.Cancel = true;
            try { Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true }); }
            catch { }
        };
    }
}

internal static class DrawingExtensions
{
    public static void FillRoundedRectangle(this Drawing.Graphics graphics, Drawing.Brush brush, Drawing.Rectangle bounds, int radius)
    {
        using var path = new Drawing.Drawing2D.GraphicsPath();
        var d = radius * 2;
        path.AddArc(bounds.X, bounds.Y, d, d, 180, 90);
        path.AddArc(bounds.Right - d, bounds.Y, d, d, 270, 90);
        path.AddArc(bounds.Right - d, bounds.Bottom - d, d, d, 0, 90);
        path.AddArc(bounds.X, bounds.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        graphics.FillPath(brush, path);
    }
}
