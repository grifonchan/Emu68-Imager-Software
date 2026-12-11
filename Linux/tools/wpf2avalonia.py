#!/usr/bin/env python3
"""
Convert the WPF XAML files of Emu68 Imager (Assets/WPF) into Avalonia XAML (Assets/Avalonia).

Run from the repository root:

    python3 Linux/tools/wpf2avalonia.py

The output is committed to the repository, so this only needs to run again when an upstream
WPF file changes. Hand edits belong in the overrides of this script, not in the generated
files, so that a re-run keeps them.

The conversion covers what the Emu68 Imager files actually use; it is not a general converter.
"""

import pathlib
import re
import sys
import xml.etree.ElementTree as ET

WPF_NS = "http://schemas.microsoft.com/winfx/2006/xaml/presentation"
X_NS = "http://schemas.microsoft.com/winfx/2006/xaml"
AV_NS = "https://github.com/avaloniaui"
DROP_NS = {
    "http://schemas.microsoft.com/expression/blend/2008",
    "http://schemas.openxmlformats.org/markup-compatibility/2006",
}

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "Assets" / "WPF"
DST = ROOT / "Assets" / "Avalonia"

# Attributes that have no Avalonia equivalent and do not matter for this app.
DROP_ATTRS_ANY = {
    "SnapsToDevicePixels", "SelectionOpacity", "AutoToolTipPlacement", "CanUserAddRows",
    "RecognizesAccessKey", "ContentSource", "WindowStyle", "Style", "AlternatingRowBackground",
}
# Enum-valued attributes: Avalonia parses enum names case-sensitively, WPF does not.
ENUM_ATTRS = {
    "HorizontalAlignment", "VerticalAlignment", "HorizontalContentAlignment",
    "VerticalContentAlignment", "TextAlignment", "TextWrapping", "Orientation",
    "FontWeight", "TileMode", "TickPlacement", "GridLinesVisibility", "SelectionMode",
    "WindowStartupLocation", "HeadersVisibility",
}
DROP_ATTRS_BY_TAG = {
    "Window": {"Left", "Top", "ScrollViewer.VerticalScrollBarVisibility", "Class", "HorizontalAlignment", "VerticalAlignment"},
}
# Elements removed entirely (WPF-only resources, templates, triggers).
DROP_ELEMENTS = {
    "Style", "BorderGapMaskConverter", "DataGrid.Resources", "DataGrid.RowStyle",
    "DataGridTextColumn.ElementStyle", "DataGridCheckBoxColumn.HeaderTemplate",
    "Window.Resources.__template__",
}
RENAME_TAGS = {
    "GroupBox": "HeaderedContentControl",
}


def local(name):
    return name.split("}", 1)[1] if name.startswith("{") else name


def ns_of(name):
    return name[1:].split("}", 1)[0] if name.startswith("{") else None


def percent_point(value):
    # WPF RenderTransformOrigin "0.5,0.5" is relative; Avalonia needs "50%,50%".
    parts = [p.strip() for p in value.split(",")]
    try:
        return ",".join(f"{float(p) * 100:g}%" for p in parts)
    except ValueError:
        return value


def rect_value(value, units):
    if units == "Absolute":
        return value
    parts = [p.strip() for p in value.split(",")]
    try:
        return ",".join(f"{float(p) * 100:g}%" for p in parts)
    except ValueError:
        return value


def convert_binding(value):
    # {Binding Name, Mode=OneWay} -> {Binding [Name], Mode=OneWay}  (rows are RowItem indexers)
    m = re.match(r"^\{Binding\s+([A-Za-z_][A-Za-z0-9_]*)\s*(,.*)?\}$", value.strip())
    if not m:
        return value
    rest = m.group(2) or ""
    rest = re.sub(r"\s*,\s*", ", ", rest)
    return "{Binding [" + m.group(1) + "]" + rest + "}"


class Converter:
    def __init__(self, path):
        self.path = path
        self.warnings = []

    def convert_attrs(self, el, tag):
        new = {}
        attrs = list(el.attrib.items())
        names = {local(k) for k, _ in attrs}
        for key, value in attrs:
            ns = ns_of(key)
            name = local(key)
            if ns in DROP_NS:
                continue
            if ns == X_NS:
                if name == "Class":
                    continue
                if name == "Name" and tag in ("ColumnDefinition", "RowDefinition"):
                    continue
                new[f"{{{X_NS}}}{name}"] = value
                continue
            if name in DROP_ATTRS_ANY or name in DROP_ATTRS_BY_TAG.get(tag, ()):
                continue
            if name in ENUM_ATTRS and value[:1].islower():
                value = value[:1].upper() + value[1:]

            if name == "Visibility":
                v = value.strip().lower()
                if v == "collapsed" or tag.startswith("DataGrid"):
                    new["IsVisible"] = "False"
                elif v == "hidden":
                    new["Classes"] = (new.get("Classes", "") + " wpfhidden").strip()
                continue
            if name == "ResizeMode":
                if value in ("NoResize", "CanMinimize"):
                    new["CanResize"] = "False"
                continue
            if name == "ToolTip":
                new["ToolTip.Tip"] = value
                continue
            if name in ("VerticalScrollBarVisibility", "HorizontalScrollBarVisibility") and tag in ("TextBox", "ListBox"):
                new[f"ScrollViewer.{name}"] = value
                continue
            if name == "RenderTransformOrigin":
                new[name] = percent_point(value)
                continue
            if name == "Binding" and tag.startswith("DataGrid"):
                new[name] = convert_binding(value)
                continue
            if tag == "VisualBrush":
                if name == "Viewport":
                    new["DestinationRect"] = rect_value(value, el.attrib.get("ViewportUnits", "RelativeToBoundingBox"))
                    continue
                if name == "Viewbox":
                    new["SourceRect"] = rect_value(value, el.attrib.get("ViewboxUnits", "RelativeToBoundingBox"))
                    continue
                if name in ("ViewportUnits", "ViewboxUnits"):
                    continue
            if name == "WindowStartupLocation" and value == "CenterOwner":
                new[name] = "CenterOwner"
                continue
            if name == "GridLinesVisibility" and value == "Horizontal":
                new[name] = "Horizontal"
                continue
            if name == "TextWrapping" and tag in ("Button", "CheckBox", "RadioButton", "Label"):
                continue
            new[name] = value

        if tag in ("CheckBox", "RadioButton"):
            # A tiny WPF check box (e.g. 15x15) shows only its box: WPF clips the caption.
            # Avalonia clips the box instead, so drop the size and the hidden caption.
            try:
                if float(new.get("Width", "1000")) < 30:
                    new.pop("Width", None)
                    new.pop("Height", None)
                    new.pop("Content", None)  # WPF clipped it away; a label sits next to it
            except ValueError:
                pass
        if tag == "TextBox":
            hca = el.attrib.get("HorizontalContentAlignment")
            if hca in ("Center", "Right") and "TextAlignment" not in names:
                new["TextAlignment"] = hca
        if tag in ("Button", "Path", "Rectangle", "Canvas") and "RenderTransformOrigin" not in names:
            # WPF transforms around the top-left corner by default, Avalonia around the centre.
            has_transform = any(local(c.tag).endswith(".RenderTransform") for c in el)
            if has_transform:
                new["RenderTransformOrigin"] = "0%,0%"
        return new

    def convert_hyperlink(self, el):
        """<Hyperlink NavigateUri=".." x:Name="n">text</Hyperlink> -> InlineUIContainer + link Button."""
        container = ET.Element(f"{{{AV_NS}}}InlineUIContainer")
        button = ET.SubElement(container, f"{{{AV_NS}}}Button")
        button.set("Classes", "hyperlink")
        uri = el.attrib.get("NavigateUri", "")
        button.set("Tag", uri)
        for key, value in el.attrib.items():
            if local(key) == "Name":
                button.set(f"{{{X_NS}}}Name", value)
            if local(key) in ("FontSize", "FontWeight", "Foreground"):
                button.set(local(key), value)
        text = "".join(el.itertext()).strip()
        button.set("Content", text or uri)
        container.tail = el.tail
        return container

    def convert_checkbox_column(self, el):
        """Editable DataGridCheckBoxColumn -> template column holding a real CheckBox.
        Avalonia's check box column needs one click to select the cell and another to tick it;
        a plain CheckBox ticks on the first click like WPF users expect."""
        attrs = self.convert_attrs(el, "DataGridCheckBoxColumn")
        binding = attrs.pop("Binding")
        attrs.pop("IsReadOnly", None)
        col = ET.Element(f"{{{AV_NS}}}DataGridTemplateColumn", attrs)
        tmpl = ET.SubElement(col, f"{{{AV_NS}}}DataGridTemplateColumn.CellTemplate")
        dt = ET.SubElement(tmpl, f"{{{AV_NS}}}DataTemplate")
        cb = ET.SubElement(dt, f"{{{AV_NS}}}CheckBox")
        cb.set("Classes", "gridcheck")
        cb.set("HorizontalAlignment", "Center")
        cb.set("IsChecked", binding.rstrip("}") + ", Mode=TwoWay}" if "Mode=" not in binding else binding)
        col.tail = el.tail
        return col

    def convert(self, el, parent_tag=None):
        tag = local(el.tag)
        if tag in DROP_ELEMENTS:
            return None
        if tag == "DataGridCheckBoxColumn" and "Mode=OneWay" not in el.attrib.get("Binding", "") and el.attrib.get("Binding"):
            return self.convert_checkbox_column(el)
        if tag == "Hyperlink":
            return self.convert_hyperlink(el)

        new_tag = RENAME_TAGS.get(tag, tag)
        if "." in tag:
            owner, prop = tag.split(".", 1)
            new_tag = f"{RENAME_TAGS.get(owner, owner)}.{prop}"

        new = ET.Element(f"{{{AV_NS}}}{new_tag}", self.convert_attrs(el, tag))
        if tag == "Canvas" and parent_tag == "VisualBrush.Visual":
            # Avalonia renders a VisualBrush's visual at its own size; a Canvas has none by
            # default, so the hatch tiles would be empty. Size it like the 10x10 tile.
            new.set("Width", new.get("Width", "10"))
            new.set("Height", new.get("Height", "10"))
        if tag == "GroupBox":
            new.set("Classes", (new.get("Classes", "") + " groupbox").strip())
        new.text = el.text
        new.tail = el.tail

        for child in el:
            converted = self.convert(child, tag)
            if converted is None:
                # keep surrounding whitespace sane
                continue
            new.append(converted)

        # Window.Resources: keep only resources Avalonia can use (the hatched VisualBrushes).
        if new_tag == "Window.Resources" and len(new) == 0:
            return None
        return new


def fix_root_namespaces(text):
    # ElementTree writes ns0/ns1 prefixes; rewrite to the conventional default + x: prefixes.
    text = text.replace(f'xmlns:ns0="{AV_NS}"', f'xmlns="{AV_NS}"')
    text = text.replace(f'xmlns:ns1="{X_NS}"', f'xmlns:x="{X_NS}"')
    text = re.sub(r"<(/?)ns0:", r"<\1", text)
    text = text.replace("ns1:", "x:")
    return text


def main():
    ET.register_namespace("", AV_NS)
    ET.register_namespace("x", X_NS)
    count = 0
    for src in sorted(SRC.rglob("*.xaml")):
        rel = src.relative_to(SRC)
        dst = DST / rel.with_suffix(".axaml")
        dst.parent.mkdir(parents=True, exist_ok=True)

        raw = src.read_text(encoding="utf-8-sig")
        tree = ET.ElementTree(ET.fromstring(raw))
        conv = Converter(src)
        root = conv.convert(tree.getroot())
        ET.indent(root, space="    ")
        body = ET.tostring(root, encoding="unicode")
        body = fix_root_namespaces(body)
        header = (
            "<!-- GENERATED by Linux/tools/wpf2avalonia.py from "
            f"Assets/WPF/{rel.as_posix()} - do not edit by hand. -->\n"
        )
        dst.write_text(header + body + "\n", encoding="utf-8")
        for w in conv.warnings:
            print(f"{rel}: {w}", file=sys.stderr)
        count += 1
        print(f"{rel} -> {dst.relative_to(ROOT)}")
    print(f"{count} files converted")


if __name__ == "__main__":
    main()
