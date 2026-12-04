using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;

namespace SoundCloud.Windows;

public partial class EqualizerPanel : UserControl
{
    private readonly EqualizerSettings _settings;
    private readonly Dictionary<string, double[]> _presets = new()
    {
        ["Ровный"] = [0, 0, 0, 0, 0, 0],
        ["Больше баса"] = [6, 4, 1, 0, 0, 0],
        ["Вокал"] = [-2, -1, 1, 4, 3, 0],
        ["Электроника"] = [5, 3, -1, 0, 2, 4],
        ["Рок"] = [4, 2, -1, 1, 3, 3],
        ["Мягкий звук"] = [2, 1, 0, 0, -2, -4]
    };
    private bool _updating;
    public event EventHandler? SettingsChanged;

    internal EqualizerPanel(EqualizerSettings settings)
    {
        _settings = settings;
        _updating = true;
        InitializeComponent();
        RefreshPresets();
        EnabledToggle.IsChecked = settings.Enabled;
        Curve.SetGains(settings.Gains);
        _updating = false;
        Curve.GainsChanged += (_, _) =>
        {
            _settings.Gains = Curve.Gains;
            _settings.Enabled = true;
            _settings.Preset = "Ручная настройка";
            _updating = true;
            EnabledToggle.IsChecked = true;
            PresetBox.SelectedItem = _settings.Preset;
            _updating = false;
            Changed();
        };
        UpdateValues();
    }

    internal void UpdateStatus(string status)
    {
        StatusText.Text = !_settings.Enabled ? "Эквалайзер выключен"
            : status switch
            {
                "active" => "Обработка подключена",
                "restricted" => "Этот поток воспроизводится без эквалайзера.",
                "unsupported" => "Обработка звука недоступна в текущем браузере",
                "waiting" => "Для подключения нажми Play на странице SoundCloud.",
                _ => "Запусти трек, чтобы подключить обработку."
            };
    }

    private void RefreshPresets()
    {
        PresetBox.ItemsSource = new[] { "Ручная настройка" }.Concat(_presets.Keys).Concat(_settings.SavedPresets.Keys.Where(k => !_presets.ContainsKey(k))).ToArray();
        PresetBox.SelectedItem = _settings.Preset;
        if (PresetBox.SelectedIndex < 0) PresetBox.SelectedIndex = 0;
    }

    private void Enabled_Changed(object sender, RoutedEventArgs e)
    {
        if (_updating || _settings is null) return;
        _settings.Enabled = EnabledToggle.IsChecked == true;
        Changed();
    }

    private void Preset_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (_updating || PresetBox.SelectedItem is not string name) return;
        if (name == "Ручная настройка") { _settings.Preset = name; Changed(); return; }
        if (!_presets.TryGetValue(name, out var gains) && !_settings.SavedPresets.TryGetValue(name, out gains)) return;
        _settings.Gains = (double[])gains.Clone();
        _settings.Preset = name;
        _settings.Enabled = true;
        _updating = true;
        EnabledToggle.IsChecked = true;
        Curve.SetGains(gains);
        _updating = false;
        Changed();
    }

    private void ShowSave_Click(object sender, RoutedEventArgs e) { SaveRow.Visibility = Visibility.Visible; PresetName.Focus(); }

    private void SavePreset_Click(object sender, RoutedEventArgs e)
    {
        var name = PresetName.Text.Trim();
        if (name.Length == 0) { PresetName.Focus(); return; }
        if (name == "Ручная настройка" || _presets.ContainsKey(name))
        { StatusText.Text = "Выбери другое название для своего пресета"; return; }
        _settings.SavedPresets[name] = (double[])_settings.Gains.Clone();
        _settings.Preset = name;
        _updating = true;
        RefreshPresets();
        _updating = false;
        SaveRow.Visibility = Visibility.Collapsed;
        Changed();
    }

    private void Reset_Click(object sender, RoutedEventArgs e)
    {
        _settings.Gains = new double[6];
        _settings.Preset = "Ручная настройка";
        Curve.SetGains(_settings.Gains);
        _updating = true;
        PresetBox.SelectedIndex = 0;
        _updating = false;
        Changed();
    }

    private void Changed() { UpdateValues(); SettingsChanged?.Invoke(this, EventArgs.Empty); }
    private void UpdateValues() => BandValues.Text = string.Join("   /   ", _settings.Gains.Select(g => $"{g:+0.#;-0.#;0} dB"));
}
