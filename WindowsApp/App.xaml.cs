using System;
using System.IO;
using Microsoft.Win32;

namespace SoundCloud.Windows;

public partial class App : System.Windows.Application
{
    protected override void OnStartup(System.Windows.StartupEventArgs e)
    {
        base.OnStartup(e);
        RegisterCommandUrl();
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
}
