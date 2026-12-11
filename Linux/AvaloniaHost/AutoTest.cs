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
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia;
using Avalonia.VisualTree;
using Avalonia.LogicalTree;
using Avalonia.Interactivity;
using Avalonia.Threading;

namespace Emu68Imager.AvaloniaHost
{
    public static class AutoTest
    {
        static string Dir => Environment.GetEnvironmentVariable("EMU68IMAGER_AUTOTEST_DIR");
        static int _counter;
        static Dictionary<string, Queue<string>> _steps;
        static string _stepsSource;
        static readonly HashSet<ToggleButton> _watched = new();

        public static bool Enabled => !string.IsNullOrEmpty(Dir);

        static Dictionary<string, Queue<string>> Steps
        {
            get
            {
                var raw = Environment.GetEnvironmentVariable("EMU68IMAGER_AUTOTEST_STEPS") ?? string.Empty;
                if (_steps != null && raw == _stepsSource) return _steps;
                _stepsSource = raw;
                _steps = new Dictionary<string, Queue<string>>(StringComparer.OrdinalIgnoreCase);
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

        static bool _tooltipsWatched;

        /// <summary>Called by UiHost when a blocking window has been shown.</summary>
        internal static void Attach(Window window)
        {
            if (!Enabled) return;
            if (!_tooltipsWatched)
            {
                _tooltipsWatched = true;
                ToolTip.IsOpenProperty.Changed.AddClassHandler<Control>((c, e) =>
                    Log($"  tooltip {(ToolTip.GetIsOpen(c) ? "OPEN" : "closed")} on {Describe(c)} (attached={c.IsAttachedToVisualTree()})"));
            }
            var title = window.Title ?? string.Empty;
            Log($"window shown: '{title}'");
            window.AddHandler(InputElement.PointerPressedEvent, (object sender, PointerPressedEventArgs e) =>
                Log($"  [{title}] pressed t={e.Timestamp} clicks={e.ClickCount} source {Describe(e.Source as IInputElement)} captured {Describe(e.Pointer.Captured)} handled {e.Handled}"),
                Avalonia.Interactivity.RoutingStrategies.Tunnel, true);
            window.AddHandler(InputElement.PointerReleasedEvent, (object sender, PointerReleasedEventArgs e) =>
                Log($"  [{title}] released t={e.Timestamp} source {Describe(e.Source as IInputElement)} captured {Describe(e.Pointer.Captured)} handled {e.Handled}"),
                Avalonia.Interactivity.RoutingStrategies.Tunnel, true);
            window.AddHandler(InputElement.PointerReleasedEvent, (object sender, PointerReleasedEventArgs e) =>
                Log($"  [{title}] released (bubble end) handled {e.Handled}"),
                Avalonia.Interactivity.RoutingStrategies.Bubble, true);
            Queue<string> queue = Steps.TryGetValue(title, out var q) ? q : new Queue<string>(new[] { "wait", "shot", "close" });

            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
            timer.Tick += (_, _) =>
            {
                if (!window.IsVisible || queue.Count == 0) { timer.Stop(); return; }
                var step = queue.Dequeue();
                // a step can open a dialog (nested loop): no further steps for this window meanwhile
                timer.Stop();
                try { Run(window, title, step); }
                catch (Exception e) { Log($"step '{step}' failed: {e.GetBaseException().Message}"); }
                if (step != "close" && window.IsVisible) timer.Start();
            };
            timer.Start();
        }

        static string Describe(IInputElement e)
        {
            if (e is not StyledElement se) return e?.ToString() ?? "(nothing)";
            var chain = new System.Text.StringBuilder();
            StyledElement cur = se;
            for (int i = 0; cur != null && i < 6; i++, cur = cur.Parent as StyledElement)
                chain.Append($"{cur.GetType().Name}#{cur.Name} < ");
            return chain.ToString();
        }

        static void Run(Window window, string title, string step)
        {
            Log($"[{title}] {step}");
            if (step == "wait") return;
            if (step == "shot") { Shot(window, title); return; }
            if (step == "close") { Shot(window, title + "_final"); window.Close(); return; }
            if (step.StartsWith("xclick:"))
            {
                // real mouse click through the X server (xdotool), to test hit testing
                var name = step[7..];
                if (UiHost.FindByName(window, name) is Control c)
                {
                    var local = c is ToggleButton ? new Avalonia.Point(8, c.Bounds.Height / 2) : new Avalonia.Point(c.Bounds.Width / 2, c.Bounds.Height / 2);
                    var p = c.PointToScreen(local);
                    Log($"xclick {name} at {p.X},{p.Y} (visible={c.IsEffectivelyVisible}, enabled={c.IsEffectivelyEnabled}, hit={c.IsHitTestVisible})");
                    var hit = window.InputHitTest(c.TranslatePoint(local, window) ?? default);
                    Log($"  element under the pointer: {Describe(hit)}");
                    var popups = window.GetLogicalDescendants().OfType<Avalonia.Controls.Primitives.Popup>().Where(x => x.IsOpen).Select(x => x.Parent?.GetType().Name + "#" + (x.Parent as StyledElement)?.Name).ToList();
                    Log($"  open popups: {(popups.Count == 0 ? "none" : string.Join(", ", popups))}; focused: {Describe(TopLevel.GetTopLevel(window)?.FocusManager?.GetFocusedElement())}");
                    if (c is ToggleButton tb && !_watched.Contains(tb))
                    {
                        _watched.Add(tb);
                        tb.IsCheckedChanged += (_, _) => Log($"  {name} IsCheckedChanged -> {tb.IsChecked}\n{Environment.StackTrace.Split('\n').Take(25).Aggregate((a, b) => a + "\n" + b)}");
                    }
                    Log($"  modal depth {UiHost.ModalDepth}, main loop depth {UiHost.LoopDepth}");
                    {
                        var psi = new System.Diagnostics.ProcessStartInfo("xdotool", $"mousemove --sync {p.X} {p.Y} click 1") { UseShellExecute = false };
                        System.Diagnostics.Process.Start(psi)?.WaitForExit(5000);
                        for (int i = 0; i < 20; i++) { UiHost.DoEvents(); System.Threading.Thread.Sleep(25); }
                    }
                }
                else Log($"control '{name}' not found");
                return;
            }
            if (step.StartsWith("xmove:"))
            {
                var parts = step[6..].Split(':');
                var p = window.PointToScreen(new Avalonia.Point(double.Parse(parts[0], System.Globalization.CultureInfo.InvariantCulture), double.Parse(parts[1], System.Globalization.CultureInfo.InvariantCulture)));
                var psi = new System.Diagnostics.ProcessStartInfo("xdotool", $"mousemove --sync {p.X} {p.Y}") { UseShellExecute = false };
                System.Diagnostics.Process.Start(psi)?.WaitForExit(5000);
                Log($"moved pointer to {p.X},{p.Y}");
                return;
            }
            if (step.StartsWith("xclickat:"))
            {
                // real mouse click at window coordinates "x:y"
                var parts = step[9..].Split(':');
                var local = new Avalonia.Point(double.Parse(parts[0], System.Globalization.CultureInfo.InvariantCulture), double.Parse(parts[1], System.Globalization.CultureInfo.InvariantCulture));
                var p = window.PointToScreen(local);
                Log($"xclickat {local} -> screen {p.X},{p.Y}; under pointer: {Describe(window.InputHitTest(local))}");
                var psi = new System.Diagnostics.ProcessStartInfo("xdotool", $"mousemove --sync {p.X} {p.Y} click 1") { UseShellExecute = false };
                System.Diagnostics.Process.Start(psi)?.WaitForExit(5000);
                return;
            }
            if (step.StartsWith("xclickgrid:"))
            {
                // real mouse click on a DataGrid cell: "xclickgrid:GridName:row:column"
                var parts = step[11..].Split(':');
                if (UiHost.FindByName(window, parts[0]) is DataGrid grid)
                {
                    int row = int.Parse(parts[1]), col = int.Parse(parts[2]);
                    var rows = grid.GetVisualDescendants().OfType<DataGridRow>().OrderBy(r => r.Bounds.Y).ToList();
                    if (row < rows.Count)
                    {
                        var cells = rows[row].GetVisualDescendants().OfType<DataGridCell>().Where(c => c.IsVisible).OrderBy(c => c.Bounds.X).ToList();
                        if (col < cells.Count)
                        {
                            var cell = cells[col];
                            var centre = new Avalonia.Point(cell.Bounds.Width / 2, cell.Bounds.Height / 2);
                            var p = cell.PointToScreen(centre);
                            Log($"xclickgrid {parts[0]} row {row} col {col} -> {p.X},{p.Y}; under pointer: {Describe(window.InputHitTest(cell.TranslatePoint(centre, window) ?? default))}");
                            var psi = new System.Diagnostics.ProcessStartInfo("xdotool", $"mousemove --sync {p.X} {p.Y} click 1") { UseShellExecute = false };
                            System.Diagnostics.Process.Start(psi)?.WaitForExit(5000);
                            return;
                        }
                    }
                    Log($"cell {row},{col} not found ({rows.Count} rows)");
                }
                else Log($"grid '{parts[0]}' not found");
                return;
            }
            if (step.StartsWith("select:"))
            {
                // select:ComboName:item text
                var parts = step[7..].Split(':', 2);
                if (UiHost.FindByName(window, parts[0]) is ComboBox combo)
                {
                    var item = combo.Items.Cast<object>().FirstOrDefault(i => string.Equals(i?.ToString(), parts[1], StringComparison.OrdinalIgnoreCase));
                    Log(item == null ? $"'{parts[1]}' not in {parts[0]} ({string.Join(" | ", combo.Items.Cast<object>())})" : $"select {parts[1]} in {parts[0]}");
                    if (item != null) combo.SelectedItem = item;
                }
                else Log($"combo '{parts[0]}' not found");
                return;
            }
            if (step.StartsWith("type:"))
            {
                // type:TextBoxName:text
                var parts = step[5..].Split(':', 2);
                if (UiHost.FindByName(window, parts[0]) is TextBox box) { box.Text = parts[1]; Log($"typed '{parts[1]}' in {parts[0]}"); }
                else Log($"text box '{parts[0]}' not found");
                return;
            }
            if (step.StartsWith("state:"))
            {
                var name = step[6..];
                var c = UiHost.FindByName(window, name);
                Log(c is ToggleButton t ? $"{name}.IsChecked = {t.IsChecked}" : $"{name} = {c}");
                return;
            }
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
