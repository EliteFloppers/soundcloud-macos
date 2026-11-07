using System;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Media;
using Microsoft.Web.WebView2.Core;

namespace SoundCloud.Windows;

public partial class MainWindow
{
    private readonly EqualizerSettings _equalizer = EqualizerSettings.Load();
    private EqualizerWindow? _equalizerWindow;
    private CancellationTokenSource? _equalizerPending;
    private string _equalizerStatus = "ready";

    private async Task InstallEqualizerAsync(CoreWebView2 core)
    {
        await core.AddScriptToExecuteOnDocumentCreatedAsync(ReadResource("SoundCloud.Windows.equalizer.js"));
        core.NavigationCompleted += async (_, e) => { if (e.IsSuccess) await ApplyEqualizerAsync(); };
        core.WebMessageReceived += (_, e) =>
        {
            if (!Uri.TryCreate(e.Source, UriKind.Absolute, out var uri) || !IsMainSite(uri)) return;
            try
            {
                using var message = JsonDocument.Parse(e.WebMessageAsJson);
                var root = message.RootElement;
                if (root.TryGetProperty("type", out var type) && type.ValueKind == JsonValueKind.String && type.GetString() == "equalizer"
                    && root.TryGetProperty("status", out var status) && status.ValueKind == JsonValueKind.String)
                {
                    _equalizerStatus = status.GetString() ?? "ready";
                    _equalizerWindow?.UpdateStatus(_equalizerStatus);
                }
            }
            catch (JsonException) { }
        };
        UpdateEqualizerButton();
    }

    private void Equalizer_Click(object sender, RoutedEventArgs e)
    {
        if (_equalizerWindow is not null) { _equalizerWindow.Activate(); return; }
        var window = new EqualizerWindow(_equalizer) { Owner = this };
        _equalizerWindow = window;
        window.SettingsChanged += EqualizerSettingsChanged;
        window.UpdateStatus(_equalizerStatus);
        window.Closed += (_, _) => { _equalizer.Save(); _equalizerWindow = null; };
        window.ShowDialog();
    }

    private async void EqualizerSettingsChanged(object? sender, EventArgs e)
    {
        UpdateEqualizerButton();
        _equalizerWindow?.UpdateStatus(_equalizerStatus);
        _equalizerPending?.Cancel();
        _equalizerPending?.Dispose();
        var cancellation = new CancellationTokenSource();
        _equalizerPending = cancellation;
        try
        {
            await Task.Delay(70, cancellation.Token);
            var saved = _equalizer.Save();
            await ApplyEqualizerAsync();
            if (!saved && _equalizerWindow is not null)
                _equalizerWindow.StatusText.Text = "Звук настроен, но сохранить настройки на диск не удалось";
        }
        catch (OperationCanceledException) { }
    }

    private async Task ApplyEqualizerAsync()
    {
        var core = SoundCloudView.CoreWebView2;
        if (core is null || SoundCloudView.Source is not { } uri || !IsMainSite(uri)) return;
        var configuration = JsonSerializer.Serialize(new { enabled = _equalizer.Enabled, gains = _equalizer.Gains });
        try { await core.ExecuteScriptAsync($"window.__scdEqualizer?.configure({configuration})"); }
        catch (InvalidOperationException) { }
    }

    private void UpdateEqualizerButton()
    {
        EqualizerButton.Foreground = _equalizer.Enabled ? ActiveBrush : (Brush)FindResource("SubtextBrush");
        EqualizerButton.ToolTip = _equalizer.Enabled ? "Эквалайзер включён" : "Эквалайзер";
    }
}
