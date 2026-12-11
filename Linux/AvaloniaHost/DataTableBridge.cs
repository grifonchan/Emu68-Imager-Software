// Lets the scripts keep binding System.Data.DataTable views to DataGrids, as they do with WPF.
//
// WPF understands DataRowView through TypeDescriptor; Avalonia does not. Each row is wrapped
// in a RowItem that
//   * exposes columns through a string indexer, so XAML binds with {Binding [ColumnName]}
//   * is a DynamicObject, so PowerShell code like $grid.SelectedItem.PackageName keeps working
//   * writes edits (e.g. ticking a check box) straight back to the DataRow.

using System;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Data;
using System.Dynamic;
using Avalonia.Controls;
using Avalonia.Data;

namespace Emu68Imager.AvaloniaHost
{
    public sealed class RowItem : DynamicObject, INotifyPropertyChanged
    {
        public RowItem(DataRowView view) { View = view; }

        public DataRowView View { get; }
        public DataRow Row => View.Row;

        public event PropertyChangedEventHandler PropertyChanged;

        public object this[string column]
        {
            get
            {
                var v = View[column];
                return v == DBNull.Value ? null : v;
            }
            set
            {
                var col = Row.Table.Columns[column];
                object toStore = value ?? (object)DBNull.Value;
                if (col != null && value != null && col.DataType != value.GetType())
                {
                    try { toStore = Convert.ChangeType(value, col.DataType); } catch { }
                }
                View.BeginEdit();
                View[column] = toStore;
                View.EndEdit();
                Refresh();
            }
        }

        /// <summary>Row values by position; used for generated columns ("Cells[2]"), whose names may contain spaces.</summary>
        public object[] Cells => Array.ConvertAll(Row.ItemArray, v => v == DBNull.Value ? null : v);

        public void Refresh()
        {
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs("Item[]"));
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Cells)));
        }

        public override bool TryGetMember(GetMemberBinder binder, out object result)
        {
            if (Row.Table.Columns.Contains(binder.Name))
            {
                result = this[binder.Name];
                return true;
            }
            result = null;
            return false;
        }

        public override bool TrySetMember(SetMemberBinder binder, object value)
        {
            if (!Row.Table.Columns.Contains(binder.Name)) return false;
            this[binder.Name] = value;
            return true;
        }

        public override System.Collections.Generic.IEnumerable<string> GetDynamicMemberNames()
        {
            foreach (DataColumn c in Row.Table.Columns) yield return c.ColumnName;
        }

        public override string ToString() => string.Join(", ", Row.ItemArray);
    }

    /// <summary>Live list of RowItems that follows a DataView (rows added, removed, filtered, sorted).</summary>
    public sealed class DataViewCollection : ObservableCollection<RowItem>
    {
        public DataViewCollection(DataView view)
        {
            View = view;
            Rebuild();
            view.ListChanged += OnListChanged;
        }

        public DataView View { get; }

        void OnListChanged(object sender, ListChangedEventArgs e)
        {
            if (e.ListChangedType == ListChangedType.ItemChanged && e.NewIndex >= 0 && e.NewIndex < Count)
            {
                this[e.NewIndex].Refresh();
                return;
            }
            Rebuild();
        }

        void Rebuild()
        {
            ClearItems();
            foreach (DataRowView rv in View) Add(new RowItem(rv));
        }
    }

    public static class DataTableBridge
    {
        /// <summary>
        /// Binds a DataView/DataTable to an Avalonia DataGrid. When the grid has no columns declared
        /// (WPF AutoGenerateColumns), text columns are created from the table, skipping hidden ones.
        /// </summary>
        public static DataViewCollection Bind(DataGrid grid, object source)
        {
            var view = source switch
            {
                DataView v => v,
                DataTable t => t.DefaultView,
                _ => throw new ArgumentException("Expected a DataView or DataTable", nameof(source))
            };

            if (grid.Columns.Count == 0 || grid.AutoGenerateColumns)
            {
                grid.AutoGenerateColumns = false;
                grid.Columns.Clear();
                foreach (DataColumn c in view.Table.Columns)
                {
                    if (c.ColumnMapping == MappingType.Hidden) continue;
                    // A plain name binds two-way through the indexer; names with spaces or
                    // punctuation ("ADF Name") cannot go in a binding path, so bind by position.
                    var simple = System.Text.RegularExpressions.Regex.IsMatch(c.ColumnName, "^[A-Za-z_][A-Za-z0-9_]*$");
                    var binding = simple
                        ? new Binding($"[{c.ColumnName}]") { Mode = c.ReadOnly || grid.IsReadOnly ? BindingMode.OneWay : BindingMode.TwoWay }
                        : new Binding($"Cells[{c.Ordinal}]") { Mode = BindingMode.OneWay };
                    DataGridColumn column = c.DataType == typeof(bool)
                        ? new DataGridCheckBoxColumn { Binding = binding }
                        : new DataGridTextColumn { Binding = binding };
                    column.Header = c.ColumnName;
                    column.IsReadOnly = c.ReadOnly || !simple;
                    grid.Columns.Add(column);
                }
            }

            EnableSingleClickCheckBoxes(grid);

            var items = new DataViewCollection(view);
            grid.ItemsSource = items;
            return items;
        }

        static readonly System.Runtime.CompilerServices.ConditionalWeakTable<DataGrid, object> _singleClick = new();

        /// <summary>
        /// Avalonia's DataGrid needs a first click to select the cell and a second one to tick a
        /// check box; WPF users expect one click. Start editing on the first click, which also
        /// raises PreparingCellForEdit as the scripts expect, and let the click toggle the box.
        /// </summary>
        static void EnableSingleClickCheckBoxes(DataGrid grid)
        {
            if (_singleClick.TryGetValue(grid, out _)) return;
            _singleClick.Add(grid, new object());
            grid.CellPointerPressed += (_, e) =>
            {
                if (e.Column is not DataGridCheckBoxColumn column || column.IsReadOnly || grid.IsReadOnly) return;
                if (!e.PointerPressedEventArgs.GetCurrentPoint(grid).Properties.IsLeftButtonPressed) return;
                if (e.Row.DataContext is not RowItem item || column.Binding is not Binding binding) return;
                var path = binding.Path?.Trim() ?? string.Empty;
                if (!(path.StartsWith("[") && path.EndsWith("]"))) return;
                var name = path[1..^1];

                grid.SelectedItem = item;
                grid.CurrentColumn = column;
                // raises PreparingCellForEdit, which the scripts listen to
                grid.BeginEdit();
                var current = item[name] is bool b && b;
                item[name] = !current;
                grid.CommitEdit(DataGridEditingUnit.Row, true);
                e.PointerPressedEventArgs.Handled = true;
            };
        }
    }
}
