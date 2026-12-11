// Emu68 Imager - Avalonia host for Linux.
//
// The Windows version of Emu68 Imager builds its UI by loading WPF XAML from
// PowerShell. WPF does not exist on Linux, so on Linux the same scripts load
// Avalonia XAML through this helper. Everything here is called from PowerShell
// on the script's own thread, which is also Avalonia's UI thread.

using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Dialogs;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.LogicalTree;
using Avalonia.Markup.Xaml;
using Avalonia.Markup.Xaml.Styling;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;
using Avalonia.VisualTree;

namespace Emu68Imager.AvaloniaHost
{
    public class App : Application
    {
        public override void Initialize()
        {
            RequestedThemeVariant = ThemeVariant.Light;
            Styles.Add(new FluentTheme());
            Styles.Add(new StyleInclude(new Uri("avares://Emu68Imager.AvaloniaHost/"))
            {
                Source = new Uri("avares://Avalonia.Controls.DataGrid/Themes/Fluent.xaml")
            });
        }
    }

    public static class UiHost
    {
        static bool _started;

        /// <summary>Extra styles (a .axaml file with a root &lt;Styles&gt;) loaded at start.</summary>
        public static string SharedStylesPath { get; set; }

        public static bool IsStarted => _started;

        public static void Start(string sharedStylesPath = null)
        {
            if (_started) return;

            var builder = AppBuilder.Configure<App>()
                .UsePlatformDetect()
                .WithInterFont()
                .LogToTrace();

            if (Environment.GetEnvironmentVariable("EMU68IMAGER_MANAGED_DIALOGS") == "1")
            {
                builder = builder.UseManagedSystemDialogs();
            }

            builder.SetupWithoutStarting();
            _started = true;

            // An error in a button handler must not close the imager (and lose the user's
            // settings): report it and keep going. Set EMU68IMAGER_CRASH_ON_ERROR=1 to stop instead.
            Dispatcher.UIThread.UnhandledException += (_, e) =>
            {
                if (Environment.GetEnvironmentVariable("EMU68IMAGER_CRASH_ON_ERROR") == "1") return;
                e.Handled = true;
                var message = e.Exception.GetBaseException().Message;
                Console.Error.WriteLine($"[ERROR]  {e.Exception}");
                AutoTest.Log($"unhandled error: {message}");
                Dispatcher.UIThread.Post(() => MessageBox(
                    $"Something went wrong:\n\n{message}\n\nThe details are in the terminal window. Please report them if this keeps happening.",
                    "Emu68 Imager - error", "OK", "Error"));
            };

            if (!string.IsNullOrEmpty(sharedStylesPath) && File.Exists(sharedStylesPath))
            {
                SharedStylesPath = sharedStylesPath;
                var styles = (IStyle)AvaloniaRuntimeXamlLoader.Load(
                    File.ReadAllText(sharedStylesPath), typeof(UiHost).Assembly, null,
                    new Uri(Path.GetFullPath(sharedStylesPath)), false);
                Application.Current.Styles.Add(styles);
            }
        }

        // ------------------------------------------------------------------ XAML

        public static object LoadXamlFile(string path)
        {
            var full = Path.GetFullPath(path);
            return LoadXaml(File.ReadAllText(full), full);
        }

        public static object LoadXaml(string xaml, string basePath = null)
        {
            var uri = basePath == null ? null : new Uri(Path.GetFullPath(basePath));
            return AvaloniaRuntimeXamlLoader.Load(xaml, typeof(UiHost).Assembly, null, uri, false);
        }

        /// <summary>Finds a named element below <paramref name="root"/> (name scope first, then logical and visual trees).</summary>
        public static object FindByName(object root, string name)
        {
            if (root is not StyledElement element || string.IsNullOrEmpty(name)) return null;

            var scope = NameScope.GetNameScope(element);
            var found = scope?.Find(name);
            if (found != null) return found;

            if (element.Name == name) return element;

            foreach (var d in element.GetLogicalDescendants())
            {
                if (d is StyledElement se && se.Name == name) return se;
            }

            if (element is Visual v)
            {
                foreach (var d in v.GetVisualDescendants())
                {
                    if (d is StyledElement se && se.Name == name) return se;
                }
            }

            // Inlines inside TextBlocks are not part of either tree.
            foreach (var tb in AllTextBlocks(element))
            {
                if (tb.Inlines == null) continue;
                foreach (var inline in tb.Inlines)
                {
                    if (inline is Avalonia.Controls.Documents.InlineUIContainer c &&
                        c.Child is StyledElement child && child.Name == name)
                        return child;
                    if (inline.Name == name) return inline;
                }
            }

            return null;
        }

        static IEnumerable<TextBlock> AllTextBlocks(StyledElement root)
        {
            if (root is TextBlock self) yield return self;
            foreach (var d in root.GetLogicalDescendants().OfType<TextBlock>()) yield return d;
        }

        // ------------------------------------------------------------- dispatch

        /// <summary>Runs pending UI work (layout, render, input). Equivalent of WPF's DoEvents trick.</summary>
        public static void DoEvents()
        {
            if (!_started) return;
            Dispatcher.UIThread.RunJobs();
        }

        /// <summary>Runs the UI loop for a short time (window close, repaint), then returns.</summary>
        public static void Pump(TimeSpan duration)
        {
            if (!_started) return;
            using var cts = new CancellationTokenSource();
            var timer = new DispatcherTimer { Interval = duration };
            timer.Tick += (_, _) => { timer.Stop(); cts.Cancel(); };
            timer.Start();
            Dispatcher.UIThread.MainLoop(cts.Token);
        }

        /// <summary>Runs the UI loop until <paramref name="task"/> completes, then returns its result.</summary>
        public static T Wait<T>(Task<T> task)
        {
            WaitTask(task);
            return task.GetAwaiter().GetResult();
        }

        public static void WaitTask(Task task)
        {
            if (task.IsCompleted) return;
            using var cts = new CancellationTokenSource();
            task.ContinueWith(_ => Dispatcher.UIThread.Post(() => cts.Cancel()), TaskScheduler.Default);
            Dispatcher.UIThread.MainLoop(cts.Token);
        }

        static readonly Stack<Window> _modalStack = new();

        // EMU68IMAGER_DEBUG_INPUT=1: print what the mouse does to the terminal (for bug reports)
        static readonly bool InputDebug = Environment.GetEnvironmentVariable("EMU68IMAGER_DEBUG_INPUT") == "1";
        static bool _inputDebugClassHandlers;

        static string DescribeElement(object o)
        {
            var parts = new List<string>();
            var cur = o as StyledElement;
            for (int i = 0; cur != null && i < 5; i++, cur = cur.Parent as StyledElement)
                parts.Add(string.IsNullOrEmpty(cur.Name) ? cur.GetType().Name : $"{cur.GetType().Name}#{cur.Name}");
            return parts.Count == 0 ? (o?.ToString() ?? "(nothing)") : string.Join(" < ", parts);
        }

        static void AttachInputDebug(Window window)
        {
            if (!InputDebug) return;
            if (!_inputDebugClassHandlers)
            {
                _inputDebugClassHandlers = true;
                ToggleButton.IsCheckedProperty.Changed.AddClassHandler<ToggleButton>((t, _) =>
                    Console.Error.WriteLine($"[input] {DescribeElement(t)} IsChecked -> {t.IsChecked}"));
            }
            var title = window.Title;
            window.AddHandler(InputElement.PointerPressedEvent, (object _, PointerPressedEventArgs e) =>
                Console.Error.WriteLine($"[input] '{title}' pressed at {e.GetPosition(window)} on {DescribeElement(e.Source)} (captured: {DescribeElement(e.Pointer.Captured)}, pointer {e.Pointer.Type})"),
                RoutingStrategies.Tunnel, true);
            window.AddHandler(InputElement.PointerReleasedEvent, (object _, PointerReleasedEventArgs e) =>
                Console.Error.WriteLine($"[input] '{title}' released at {e.GetPosition(window)} on {DescribeElement(e.Source)}"),
                RoutingStrategies.Tunnel, true);
            window.AddHandler(Button.ClickEvent, (object _, RoutedEventArgs e) =>
                Console.Error.WriteLine($"[input] '{title}' click on {DescribeElement(e.Source)}"),
                RoutingStrategies.Bubble, true);
            Console.Error.WriteLine($"[input] window '{title}' scaling {window.RenderScaling}");
        }

        public static int ModalDepth => _modalStack.Count;
        public static int LoopDepth { get; private set; }

        public static Window CurrentWindow =>
            _modalStack.Count > 0 ? _modalStack.Peek() : null;

        /// <summary>Shows <paramref name="window"/> and blocks (running the UI loop) until it is closed, like WPF ShowDialog().</summary>
        public static object ShowBlocking(Window window)
        {
            Start();
            var owner = CurrentWindow;
            using var cts = new CancellationTokenSource();
            EventHandler closed = null;
            closed = (_, _) =>
            {
                window.Closed -= closed;
                Dispatcher.UIThread.Post(() => cts.Cancel());
            };
            window.Closed += closed;

            _modalStack.Push(window);
            try
            {
                if (owner != null && owner.IsVisible)
                {
                    // Modal on top of the owner. ShowDialog returns a task; we pump until the window closes.
                    _ = window.ShowDialog(owner);
                }
                else
                {
                    window.Show();
                }
                window.Activate();
                AutoTest.Attach(window);
                AttachInputDebug(window);
                LoopDepth++;
                try { Dispatcher.UIThread.MainLoop(cts.Token); }
                finally { LoopDepth--; }
                // Let the platform actually take the closed window off the screen before the
                // scripts carry on (e.g. the image creation that follows the main window).
                Pump(TimeSpan.FromMilliseconds(200));
            }
            finally
            {
                _modalStack.Pop();
            }

            return window.Tag;
        }

        // --------------------------------------------------------------- dialogs

        static TopLevel DialogOwner(out Window temporary)
        {
            temporary = null;
            var current = CurrentWindow;
            if (current != null && current.IsVisible) return current;

            // No window open yet (e.g. a dialog before the main window): make a tiny one.
            temporary = new Window
            {
                Width = 1,
                Height = 1,
                SystemDecorations = SystemDecorations.None,
                ShowInTaskbar = false,
                Opacity = 0,
                WindowStartupLocation = WindowStartupLocation.CenterScreen
            };
            temporary.Show();
            return temporary;
        }

        static List<FilePickerFileType> ParseFilter(string filter)
        {
            // WinForms style: "Image files (*.img;*.hdf)|*.img;*.hdf|All files (*.*)|*.*"
            var list = new List<FilePickerFileType>();
            if (string.IsNullOrWhiteSpace(filter)) return list;
            var parts = filter.Split('|');
            for (int i = 0; i + 1 < parts.Length; i += 2)
            {
                var patterns = parts[i + 1].Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
                list.Add(new FilePickerFileType(parts[i]) { Patterns = patterns });
            }
            return list;
        }

        static async Task<IStorageFolder> FolderOrNull(IStorageProvider sp, string dir)
        {
            if (string.IsNullOrWhiteSpace(dir) || !Directory.Exists(dir)) return null;
            try { return await sp.TryGetFolderFromPathAsync(Path.GetFullPath(dir)); }
            catch { return null; }
        }

        public static string OpenFile(string title, string initialDirectory, string filter)
        {
            Start();
            var owner = DialogOwner(out var tmp);
            try
            {
                var sp = owner.StorageProvider;
                var start = Wait(FolderOrNull(sp, initialDirectory));
                var result = Wait(sp.OpenFilePickerAsync(new FilePickerOpenOptions
                {
                    Title = title,
                    AllowMultiple = false,
                    SuggestedStartLocation = start,
                    FileTypeFilter = ParseFilter(filter)
                }));
                return result?.FirstOrDefault()?.TryGetLocalPath();
            }
            finally { tmp?.Close(); }
        }

        public static string SaveFile(string title, string initialDirectory, string filter, string defaultExtension, string suggestedName)
        {
            Start();
            var owner = DialogOwner(out var tmp);
            try
            {
                var sp = owner.StorageProvider;
                var start = Wait(FolderOrNull(sp, initialDirectory));
                var result = Wait(sp.SaveFilePickerAsync(new FilePickerSaveOptions
                {
                    Title = title,
                    SuggestedStartLocation = start,
                    SuggestedFileName = suggestedName,
                    DefaultExtension = defaultExtension,
                    FileTypeChoices = ParseFilter(filter),
                    ShowOverwritePrompt = true
                }));
                return result?.TryGetLocalPath();
            }
            finally { tmp?.Close(); }
        }

        public static string PickFolder(string title, string initialDirectory)
        {
            Start();
            var owner = DialogOwner(out var tmp);
            try
            {
                var sp = owner.StorageProvider;
                var start = Wait(FolderOrNull(sp, initialDirectory));
                var result = Wait(sp.OpenFolderPickerAsync(new FolderPickerOpenOptions
                {
                    Title = title,
                    AllowMultiple = false,
                    SuggestedStartLocation = start
                }));
                return result?.FirstOrDefault()?.TryGetLocalPath();
            }
            finally { tmp?.Close(); }
        }

        /// <summary>
        /// Simple message box. <paramref name="buttons"/> is a comma separated list of button
        /// captions (e.g. "OK" or "Yes,No"). Returns the caption of the button pressed, or
        /// null if the window was closed.
        /// </summary>
        public static string MessageBox(string text, string title, string buttons, string kind = "Information")
        {
            Start();
            var captions = (string.IsNullOrWhiteSpace(buttons) ? "OK" : buttons)
                .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

            var window = new Window
            {
                Title = title ?? "Emu68 Imager",
                SizeToContent = SizeToContent.WidthAndHeight,
                CanResize = false,
                WindowStartupLocation = WindowStartupLocation.CenterScreen,
                MinWidth = 360,
                MaxWidth = 900,
                Topmost = true
            };

            var accent = kind switch
            {
                "Error" => Brushes.Firebrick,
                "Warning" => Brushes.DarkOrange,
                _ => Brushes.SteelBlue
            };

            var buttonRow = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Right,
                Spacing = 8,
                Margin = new Thickness(0, 16, 0, 0)
            };

            foreach (var caption in captions)
            {
                var b = new Button { Content = caption, MinWidth = 80, HorizontalContentAlignment = HorizontalAlignment.Center };
                b.Click += (_, _) => { window.Tag = caption; window.Close(); };
                buttonRow.Children.Add(b);
            }

            window.Content = new Border
            {
                BorderBrush = accent,
                BorderThickness = new Thickness(6, 0, 0, 0),
                Padding = new Thickness(20),
                Child = new StackPanel
                {
                    Children =
                    {
                        new SelectableTextBlock { Text = text ?? string.Empty, TextWrapping = TextWrapping.Wrap, MaxWidth = 840 },
                        buttonRow
                    }
                }
            };

            return ShowBlocking(window) as string;
        }

        // ---------------------------------------------------------------- misc

        public static IBrush ParseBrush(object value)
        {
            switch (value)
            {
                case null: return null;
                case IBrush b: return b;
                case Color c: return new SolidColorBrush(c);
                default:
                    var s = value.ToString();
                    if (string.IsNullOrWhiteSpace(s)) return null;
                    return Brush.Parse(s);
            }
        }

        public static Thickness ParseThickness(object value)
        {
            switch (value)
            {
                case Thickness t: return t;
                case null: return default;
                case double d: return new Thickness(d);
                case int i: return new Thickness(i);
            }
            // WPF System.Windows.Thickness never exists here, but the scripts may pass "l,t,r,b".
            return Thickness.Parse(value.ToString());
        }

        /// <summary>Renders a window (or control) to a PNG; used by the automated tests.</summary>
        public static void SaveScreenshot(Control control, string path)
        {
            Start();
            if (control is Window w && !w.IsVisible)
            {
                w.Show();
            }
            DoEvents();
            var size = control.Bounds.Size;
            if (size.Width < 1 || size.Height < 1)
            {
                var desired = new Size(
                    double.IsNaN(control.Width) ? 1000 : control.Width,
                    double.IsNaN(control.Height) ? 800 : control.Height);
                control.Measure(desired);
                control.Arrange(new Rect(desired));
                size = control.Bounds.Size;
            }
            var pixelSize = new PixelSize(Math.Max(1, (int)Math.Ceiling(size.Width)), Math.Max(1, (int)Math.Ceiling(size.Height)));
            using var bitmap = new Avalonia.Media.Imaging.RenderTargetBitmap(pixelSize, new Vector(96, 96));
            bitmap.Render(control);
            bitmap.Save(path);
        }

        /// <summary>Sets an attached tooltip (WPF: element.ToolTip = "...").</summary>
        public static void SetToolTip(Control control, object tip) => ToolTip.SetTip(control, tip);
        public static object GetToolTip(Control control) => ToolTip.GetTip(control);
    }
}
