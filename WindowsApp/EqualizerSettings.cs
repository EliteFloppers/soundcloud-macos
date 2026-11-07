using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;

namespace SoundCloud.Windows;

internal sealed class EqualizerSettings
{
    public bool Enabled { get; set; }
    public double[] Gains { get; set; } = new double[6];
    public string Preset { get; set; } = "Ручная настройка";
    public Dictionary<string, double[]> SavedPresets { get; set; } = new();
    private static string FilePath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SoundCloud", "equalizer.json");

    internal static EqualizerSettings Load()
    {
        try
        {
            var settings = JsonSerializer.Deserialize<EqualizerSettings>(File.ReadAllText(FilePath)) ?? new();
            settings.Gains = Sanitize(settings.Gains);
            settings.SavedPresets ??= new();
            foreach (var key in settings.SavedPresets.Keys.ToArray())
                settings.SavedPresets[key] = Sanitize(settings.SavedPresets[key]);
            return settings;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException) { return new(); }
    }

    internal static double[] Sanitize(double[]? values) => Enumerable.Range(0, 6)
        .Select(i => values is not null && i < values.Length && double.IsFinite(values[i]) ? Math.Clamp(values[i], -12, 12) : 0).ToArray();

    internal bool Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            var temporary = FilePath + ".tmp";
            File.WriteAllText(temporary, JsonSerializer.Serialize(this));
            File.Move(temporary, FilePath, true);
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { return false; }
    }
}
