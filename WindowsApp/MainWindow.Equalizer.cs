using System;
using System.Text.Json;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Web.WebView2.Core;

namespace SoundCloud.Windows;

public partial class MainWindow
{
    private readonly EqualizerSettings _equalizer = EqualizerSettings.Load();
    private readonly DispatcherTimer _equalizerApply = new() { Interval = TimeSpan.FromMilliseconds(33) };
    private readonly DispatcherTimer _equalizerSave = new() { Interval = TimeSpan.FromMilliseconds(250) };
    private EqualizerPanel _equalizerPanel = null!;
    private string _equalizerStatus = "ready";

    private void InitializeEqualizerPopup()
    {
        _equalizerPanel = new EqualizerPanel(_equalizer);
        _equalizerPanel.SettingsChanged += EqualizerSettingsChanged;
        _equalizerApply.Tick += async (_, _) =>
        {
            _equalizerApply.Stop();
            await ApplyEqualizerAsync();
        };
        _equalizerSave.Tick += (_, _) => SaveEqualizer();
        Closed += (_, _) =>
        {
            _equalizerApply.Stop();
            if (_equalizerSave.IsEnabled) SaveEqualizer();
        };
        // The preset dropdown owns mouse capture while it is open.
        _equalizerPanel.PresetBox.DropDownOpened += (_, _) => EqualizerPopup.StaysOpen = true;
        _equalizerPanel.PresetBox.DropDownClosed += (_, _) =>
            Dispatcher.BeginInvoke(DispatcherPriority.Input, () => EqualizerPopup.StaysOpen = false);
        EqualizerPopup.Closed += (_, _) => _equalizerPanel.PresetBox.IsDropDownOpen = false;
        _equalizerPanel.PreviewKeyDown += (_, args) =>
        {
            if (args.Key != Key.Escape || _equalizerPanel.PresetBox.IsDropDownOpen) return;
            EqualizerPopup.SetCurrentValue(Popup.IsOpenProperty, false);
            EqualizerButton.Focus();
            args.Handled = true;
        };
        EqualizerPopup.Child = _equalizerPanel;
        EqualizerPopup.PlacementTarget = EqualizerButton;
        EqualizerButton.SetBinding(ToggleButton.IsCheckedProperty, new Binding(nameof(Popup.IsOpen))
        {
            Source = EqualizerPopup,
            Mode = BindingMode.TwoWay
        });
        EqualizerPopup.CustomPopupPlacementCallback = (popupSize, targetSize, _) =>
        [
            new CustomPopupPlacement(new Point(targetSize.Width - popupSize.Width, -popupSize.Height - 8), PopupPrimaryAxis.Horizontal)
        ];
        LocationChanged += (_, _) => EqualizerPopup.SetCurrentValue(Popup.IsOpenProperty, false);
        SizeChanged += (_, _) => EqualizerPopup.SetCurrentValue(Popup.IsOpenProperty, false);
        Deactivated += (_, _) => EqualizerPopup.SetCurrentValue(Popup.IsOpenProperty, false);
    }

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
                if (root.ValueKind == JsonValueKind.Object
                    && root.TryGetProperty("type", out var type) && type.ValueKind == JsonValueKind.String && type.GetString() == "equalizer"
                    && root.TryGetProperty("status", out var status) && status.ValueKind == JsonValueKind.String)
                {
                    _equalizerStatus = status.GetString() ?? "ready";
                    _equalizerPanel.UpdateStatus(_equalizerStatus);
                }
            }
            catch (JsonException) { }
        };
        UpdateEqualizerButton();
    }

    private void EqualizerPopup_Opened(object? sender, EventArgs e)
    {
        _equalizerPanel.UpdateStatus(_equalizerStatus);
        _equalizerPanel.MoveFocus(new TraversalRequest(FocusNavigationDirection.First));
    }

    private void EqualizerSettingsChanged(object? sender, EventArgs e)
    {
        UpdateEqualizerButton();
        _equalizerPanel.UpdateStatus(_equalizerStatus);
        _equalizerApply.Start();
        _equalizerSave.Stop();
        _equalizerSave.Start();
    }

    private void SaveEqualizer()
    {
        _equalizerSave.Stop();
        if (!_equalizer.Save()) _equalizerPanel.StatusText.Text = "Не удалось сохранить настройки на диск";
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
