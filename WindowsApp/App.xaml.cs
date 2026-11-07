using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Security;
using Microsoft.Win32;

namespace SoundCloud.Windows;

public partial class App : System.Windows.Application
{
    protected override void OnStartup(System.Windows.StartupEventArgs e)
    {
        base.OnStartup(e);
        RegisterCommandUrl();
        CreateStartMenuShortcut();
        var window = new MainWindow();
        MainWindow = window;
        window.Show();
        window.HandleStartupArguments(e.Args);
    }

    private static void RegisterCommandUrl()
    {
        try
        {
            var executable = Environment.ProcessPath;
            if (string.IsNullOrWhiteSpace(executable)
                || !string.Equals(Path.GetFileNameWithoutExtension(executable), "SoundCloud", StringComparison.OrdinalIgnoreCase))
                return;

            using var protocol = Registry.CurrentUser.CreateSubKey(@"Software\Classes\scd");
            if (protocol is null) return;
            protocol.SetValue("", "URL: SoundCloud Desktop commands");
            protocol.SetValue("URL Protocol", "");
            using var command = protocol.CreateSubKey(@"Shell\Open\Command");
            command?.SetValue("", $"\"{executable}\" \"%1\"");
        }
        catch (UnauthorizedAccessException)
        {
            // Command URLs remain optional if the current-user registry is locked down.
        }
        catch (System.Security.SecurityException)
        {
        }
        catch (IOException)
        {
        }
    }

    private static void CreateStartMenuShortcut()
    {
        var executable = Environment.ProcessPath;
        if (string.IsNullOrWhiteSpace(executable)
            || !string.Equals(Path.GetFileNameWithoutExtension(executable), "SoundCloud", StringComparison.OrdinalIgnoreCase))
            return;

        object? shellObject = null;
        object? shortcutObject = null;
        try
        {
            var startMenu = Environment.GetFolderPath(Environment.SpecialFolder.StartMenu);
            if (string.IsNullOrWhiteSpace(startMenu)) return;

            var programsDirectory = Path.Combine(startMenu, "Programs");
            Directory.CreateDirectory(programsDirectory);
            var shortcutPath = Path.Combine(programsDirectory, "SoundCloud.lnk");

            var shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType is null) return;
            shellObject = Activator.CreateInstance(shellType);
            if (shellObject is null) return;

            dynamic shell = shellObject;
            shortcutObject = shell.CreateShortcut(shortcutPath);
            if (shortcutObject is null) return;
            dynamic shortcut = shortcutObject;
            shortcut.TargetPath = executable;
            shortcut.WorkingDirectory = Path.GetDirectoryName(executable) ?? "";
            shortcut.Description = "SoundCloud desktop player";
            shortcut.IconLocation = $"{executable},0";
            shortcut.Save();
        }
        catch (Exception ex) when (ex is COMException or UnauthorizedAccessException or SecurityException or IOException)
        {
            // The player still launches if Windows blocks Start Menu shortcut creation.
        }
        finally
        {
            if (shortcutObject is not null && Marshal.IsComObject(shortcutObject))
                Marshal.FinalReleaseComObject(shortcutObject);
            if (shellObject is not null && Marshal.IsComObject(shellObject))
                Marshal.FinalReleaseComObject(shellObject);
        }
    }
}
