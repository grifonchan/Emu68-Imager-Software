// Minimal stand-ins for the few WPF value types the scripts create directly, so the shared
// scripts run unchanged on Linux. Only what Emu68 Imager uses is implemented.

namespace System.Windows
{
    /// <summary>
    /// WPF Thickness. The scripts write  $control.Margin = [System.Windows.Thickness]"10,0,0,0";
    /// PowerShell converts the string with Parse() and then this to Avalonia.Thickness through
    /// the implicit operator when it is assigned to an Avalonia property.
    /// </summary>
    public readonly struct Thickness
    {
        public Thickness(double uniform) : this(uniform, uniform, uniform, uniform) { }

        public Thickness(double left, double top, double right, double bottom)
        {
            Left = left; Top = top; Right = right; Bottom = bottom;
        }

        public double Left { get; }
        public double Top { get; }
        public double Right { get; }
        public double Bottom { get; }

        public static Thickness Parse(string s)
        {
            var t = Avalonia.Thickness.Parse(s);
            return new Thickness(t.Left, t.Top, t.Right, t.Bottom);
        }

        public static implicit operator Avalonia.Thickness(Thickness t) => new(t.Left, t.Top, t.Right, t.Bottom);
        public static implicit operator Thickness(Avalonia.Thickness t) => new(t.Left, t.Top, t.Right, t.Bottom);

        public override string ToString() => $"{Left},{Top},{Right},{Bottom}";
    }
}

namespace System.Windows
{
    public enum MessageBoxResult { None = 0, OK = 1, Cancel = 2, Yes = 6, No = 7 }

    /// <summary>WPF MessageBox.Show(text, caption, button, icon) with the numeric button/icon codes the scripts pass.</summary>
    public static class MessageBox
    {
        public static MessageBoxResult Show(string text, string caption, int button, int icon)
        {
            var buttons = button switch
            {
                1 => "OK,Cancel",
                3 => "Yes,No,Cancel",
                4 => "Yes,No",
                _ => "OK"
            };
            var kind = icon switch
            {
                16 => "Error",
                48 => "Warning",
                32 => "Question",
                _ => "Information"
            };
            var pressed = Emu68Imager.AvaloniaHost.UiHost.MessageBox(text, caption, buttons, kind);
            return pressed switch
            {
                "OK" => MessageBoxResult.OK,
                "Cancel" => MessageBoxResult.Cancel,
                "Yes" => MessageBoxResult.Yes,
                "No" => MessageBoxResult.No,
                // window closed with the title bar button: the "cancel-like" answer
                _ => button == 0 ? MessageBoxResult.OK : (button == 4 ? MessageBoxResult.No : MessageBoxResult.Cancel)
            };
        }

        public static MessageBoxResult Show(string text, string caption) => Show(text, caption, 0, 0);
        public static MessageBoxResult Show(string text) => Show(text, "Emu68 Imager", 0, 0);
    }
}

namespace System.Windows.Controls
{
    /// <summary>New-Object System.Windows.Controls.Grid on Linux gives an Avalonia Grid.</summary>
    public class Grid : Avalonia.Controls.Grid
    {
        protected override Type StyleKeyOverride => typeof(Avalonia.Controls.Grid);
    }
}

namespace System.Windows.Shapes
{
    public class Rectangle : Avalonia.Controls.Shapes.Rectangle
    {
        protected override Type StyleKeyOverride => typeof(Avalonia.Controls.Shapes.Rectangle);
    }
}

namespace System.Windows.Documents
{
    using Avalonia.Controls;
    using Avalonia.Controls.Documents;
    using Avalonia.Interactivity;

    public class RequestNavigateEventArgs : RoutedEventArgs
    {
        public Uri Uri { get; init; }
    }

    /// <summary>
    /// WPF Hyperlink built in code ($l = [System.Windows.Documents.Hyperlink]::new();
    /// $l.NavigateUri = ...; $l.Inlines.Add("text"); $l.add_RequestNavigate({...});
    /// $textBlock.Inlines.Add($l)). Rendered as a link-styled button inside the text.
    /// </summary>
    public class Hyperlink : InlineUIContainer
    {
        readonly Button _button;

        public Hyperlink()
        {
            _button = new Button();
            _button.Classes.Add("hyperlink");
            _button.Click += (s, e) =>
            {
                if (NavigateUri != null)
                    RequestNavigate?.Invoke(this, new RequestNavigateEventArgs { Uri = NavigateUri });
            };
            Child = _button;
            Inlines = new HyperlinkText(this);
        }

        public Uri NavigateUri { get; set; }

        public HyperlinkText Inlines { get; }

        public event EventHandler<RequestNavigateEventArgs> RequestNavigate;

        internal void SetText(string text) => _button.Content = text;

        public sealed class HyperlinkText
        {
            readonly Hyperlink _owner;
            string _text = string.Empty;
            internal HyperlinkText(Hyperlink owner) { _owner = owner; }
            public void Add(object text) { _text += text?.ToString(); _owner.SetText(_text); }
            public void Clear() { _text = string.Empty; _owner.SetText(_text); }
        }
    }
}
