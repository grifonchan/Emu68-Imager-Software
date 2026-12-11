// Unattended UI driver for CI: when EMU68IMAGER_AUTOTEST_DIR is set, every window that the
// imager shows is screenshotted into that folder and driven by a small script given in
// EMU68IMAGER_AUTOTEST_STEPS, e.g.
//
//   Disclaimer and Start Mode=click:Button_Acknowledge_Advanced;Emu68 Imager=wait,shot,click:Button_SetupDisk,shot,close
//
// Windows not listed are screenshotted and closed after a few seconds so nothing hangs.
// It does nothing unless the variable is set.

using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Threading;

namespace Emu68Imager.AvaloniaHost
{
    public static class AutoTest
    {
        static readonly string Dir = Environment.GetEnvironmentVariable("EMU68IMAGER_AUTOTEST_DIR");
        static int _counter;
        static Dictionary<string, Queue<string>> _steps;

        public static bool Enabled => !string.IsNullOrEmpty(Dir);

        static Dictionary<string, Queue<string>> Steps
        {
            get
            {
                if (_steps != null) return _steps;
                _steps = new Dictionary<string, Queue<string>>(StringComparer.OrdinalIgnoreCase);
                var raw = Environment.GetEnvironmentVariable("EMU68IMAGER_AUTOTEST_STEPS") ?? string.Empty;
                foreach (var part in raw.Split(';', StringSplitOptions.RemoveEmptyEntries))
                {
                    var eq = part.IndexOf('=');
                    if (eq <= 0) continue;
                    _steps[part[..eq].Trim()] = new Queue<string>(part[(eq + 1)..].Split(',', StringSplitOptions.RemoveEmptyEntries).Select(s => s.Trim()));
                }
                return _steps;
            }
        }

        public static void Log(string message)
        {
            if (!Enabled) return;
            Directory.CreateDirectory(Dir);
            File.AppendAllText(Path.Combine(Dir, "autotest.log"), $"{DateTime.Now:HH:mm:ss} {message}{Environment.NewLine}");
        }

        public static void Shot(Window w, string label)
        {
            try
            {
                Directory.CreateDirectory(Dir);
                var safe = new string((label ?? "window").Select(c => char.IsLetterOrDigit(c) ? c : '_').ToArray());
                var file = Path.Combine(Dir, $"{++_counter:D2}_{safe}.png");
                UiHost.SaveScreenshot(w, file);
                Log($"screenshot {file}");
            }
            catch (Exception e) { Log($"screenshot failed: {e.Message}"); }
        }

        /// <summary>Called by UiHost when a blocking window has been shown.</summary>
        internal static void Attach(Window window)
        {
            if (!Enabled) return;
            var title = window.Title ?? string.Empty;
            Log($"window shown: '{title}'");
            Queue<string> queue = Steps.TryGetValue(title, out var q) ? q : new Queue<string>(new[] { "wait", "shot", "close" });

            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
            timer.Tick += (_, _) =>
            {
                if (!window.IsVisible || queue.Count == 0) { timer.Stop(); return; }
                var step = queue.Dequeue();
                try { Run(window, title, step); }
                catch (Exception e) { Log($"step '{step}' failed: {e.GetBaseException().Message}"); }
                if (step == "close") timer.Stop();
            };
            timer.Start();
        }

        static void Run(Window window, string title, string step)
        {
            Log($"[{title}] {step}");
            if (step == "wait") return;
            if (step == "shot") { Shot(window, title); return; }
            if (step == "close") { Shot(window, title + "_final"); window.Close(); return; }
            if (step.StartsWith("click:"))
            {
                var name = step[6..];
                if (UiHost.FindByName(window, name) is Button b)
                {
                    b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                }
                else Log($"button '{name}' not found");
            }
        }
    }
}
