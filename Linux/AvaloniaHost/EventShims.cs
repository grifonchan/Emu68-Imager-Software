// Event helpers used by the PowerShell compatibility layer (Assets/Functions/Linux).
//
// The scripts subscribe to WPF events (Checked, MouseLeftButtonDown, RequestNavigate, ...).
// Avalonia names or shapes some of these differently. The compatibility layer maps the WPF
// add_X calls onto these helpers; PowerShell converts the script's handler block into the
// typed delegate, so $this and $_ keep meaning sender and event args inside the handler.

using System;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Interactivity;

namespace Emu68Imager.AvaloniaHost
{
    public class NavigateEventArgs : RoutedEventArgs
    {
        public Uri Uri { get; init; }
    }

    public static class EventShims
    {
        // ------------------------------------------------------- toggle buttons

        public static void AddChecked(ToggleButton button, EventHandler<RoutedEventArgs> handler)
        {
            button.IsCheckedChanged += (s, e) => { if (button.IsChecked == true) handler(s, e); };
        }

        public static void AddUnchecked(ToggleButton button, EventHandler<RoutedEventArgs> handler)
        {
            button.IsCheckedChanged += (s, e) => { if (button.IsChecked == false) handler(s, e); };
        }

        // ------------------------------------------------------------- keyboard

        /// <summary>KeyDown including keys the control already handled (TextBox eats Enter otherwise).</summary>
        public static void AddKeyDown(InputElement element, EventHandler<KeyEventArgs> handler)
        {
            element.AddHandler(InputElement.KeyDownEvent, handler, RoutingStrategies.Bubble, handledEventsToo: true);
        }

        // ---------------------------------------------------------------- mouse

        public static void AddMouseLeftButtonDown(InputElement element, EventHandler<PointerPressedEventArgs> handler)
        {
            // Like WPF: a press that a control already handled (check box, button, text box) does
            // not reach the parents' handlers. The scripts rely on that: the main window's handler
            // refreshes the whole UI, which would cancel the click on the control.
            element.AddHandler(InputElement.PointerPressedEvent, (s, e) =>
            {
                if (e.GetCurrentPoint(element).Properties.IsLeftButtonPressed) handler(s, e);
            }, RoutingStrategies.Bubble, handledEventsToo: false);
        }

        public static void AddMouseLeftButtonUp(InputElement element, EventHandler<PointerReleasedEventArgs> handler)
        {
            element.AddHandler(InputElement.PointerReleasedEvent, (s, e) =>
            {
                if (e.InitialPressMouseButton == MouseButton.Left) handler(s, e);
            }, RoutingStrategies.Bubble, handledEventsToo: false);
        }

        public static void AddMouseMove(InputElement element, EventHandler<PointerEventArgs> handler)
        {
            element.AddHandler(InputElement.PointerMovedEvent, handler, RoutingStrategies.Bubble, handledEventsToo: true);
        }

        // ------------------------------------------------------------ hyperlink

        /// <summary>Link buttons (Classes="hyperlink") carry the URL in Tag; raise a WPF-like RequestNavigate.</summary>
        public static void AddRequestNavigate(Button button, EventHandler<NavigateEventArgs> handler)
        {
            button.Click += (s, e) =>
            {
                var url = button.Tag?.ToString();
                if (string.IsNullOrWhiteSpace(url)) return;
                var args = new NavigateEventArgs { Uri = new Uri(url) };
                handler(s, args);
            };
        }

        // ------------------------------------------------------------- combobox

        /// <summary>
        /// WPF raises SelectionChanged once the new selection is committed, and the scripts
        /// change the same list inside their handlers (Items.Clear(), new SelectedItem).
        /// Avalonia raises it while the selection is still being updated, where that throws,
        /// so the handler runs right after the change completes instead.
        /// </summary>
        public static void AddSelectionChangedDeferred(SelectingItemsControl control, EventHandler<SelectionChangedEventArgs> handler)
        {
            bool running = false, pending = false;
            control.SelectionChanged += (s, e) =>
            {
                // Changes the handler itself makes to this list (clearing and refilling it) do not
                // call it again, and several changes in a row call it once.
                if (running || pending) return;
                pending = true;
                Avalonia.Threading.Dispatcher.UIThread.Post(() =>
                {
                    pending = false;
                    running = true;
                    try { handler(s, e); }
                    finally
                    {
                        // events raised by the handler's own changes are still queued: let them pass first
                        Avalonia.Threading.Dispatcher.UIThread.Post(() => running = false, Avalonia.Threading.DispatcherPriority.Background);
                    }
                }, Avalonia.Threading.DispatcherPriority.Normal);
            };
        }

        // ------------------------------------------------------------- datagrid

        /// <summary>
        /// PreparingCellForEdit, also raised when one of the grid's check boxes (template columns
        /// made by wpf2avalonia from WPF check box columns) is clicked; its row becomes the
        /// selected item first, as in WPF where the click selects the row.
        /// </summary>
        public static void AddPreparingCellForEdit(DataGrid grid, EventHandler<EventArgs> handler)
        {
            grid.PreparingCellForEdit += (s, e) => handler(s, e);
            grid.AddHandler(Button.ClickEvent, (s, e) =>
            {
                if (e.Source is CheckBox box && box.Classes.Contains("gridcheck"))
                {
                    grid.SelectedItem = box.DataContext;
                    handler(grid, EventArgs.Empty);
                }
            }, RoutingStrategies.Bubble, handledEventsToo: true);
        }

        public static void AddSelectedCellsChanged(DataGrid grid, EventHandler<SelectionChangedEventArgs> handler)
        {
            grid.SelectionChanged += handler;
        }

        // ------------------------------------------------ pointer position tracking

        static Window _tracked;
        public static double PointerX { get; private set; }
        public static double PointerY { get; private set; }
        public static bool LeftButtonPressed { get; private set; }

        /// <summary>
        /// Remembers the last pointer position inside <paramref name="window"/> (client coordinates)
        /// and the left button state; replaces [System.Windows.Forms.Cursor]::Position on Linux.
        /// </summary>
        public static void TrackPointer(Window window)
        {
            if (ReferenceEquals(_tracked, window)) return;
            _tracked = window;

            void Update(PointerEventArgs e)
            {
                var p = e.GetPosition(window);
                PointerX = p.X;
                PointerY = p.Y;
                LeftButtonPressed = e.GetCurrentPoint(window).Properties.IsLeftButtonPressed;
            }

            window.AddHandler(InputElement.PointerMovedEvent, (_, e) => Update(e), RoutingStrategies.Tunnel, true);
            window.AddHandler(InputElement.PointerPressedEvent, (_, e) => Update(e), RoutingStrategies.Tunnel, true);
            window.AddHandler(InputElement.PointerReleasedEvent, (_, e) => Update(e), RoutingStrategies.Tunnel, true);
        }
    }
}
