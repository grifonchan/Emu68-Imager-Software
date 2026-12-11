// Windows and AmigaOS ignore letter case in file names; Linux does not. The input spreadsheet
// and the extracted Amiga disks often disagree on case ("Storage/DosDrivers" in the sheet,
// "Storage/DOSDrivers" on the disk), so on Linux paths inside the imager's own folders are
// matched to existing entries regardless of case.

using System;
using System.IO;
using System.Linq;

namespace Emu68Imager.AvaloniaHost
{
    public static class PathCase
    {
        static readonly EnumerationOptions IgnoreCase = new()
        {
            MatchCasing = MatchCasing.CaseInsensitive,
            RecurseSubdirectories = false,
            IgnoreInaccessible = true,
            AttributesToSkip = 0
        };

        static readonly char[] Wildcards = { '*', '?', '[' };

        /// <summary>
        /// Merges folders and files whose names differ only in letter case below
        /// <paramref name="folder"/> (an Amiga drive being prepared): AmigaOS would see them as
        /// the same entry. The most recently written file wins, as an overwrite would on Windows.
        /// Returns the number of entries merged.
        /// </summary>
        public static int MergeCaseDuplicates(string folder)
        {
            if (!Directory.Exists(folder)) return 0;
            int merged = 0;
            var dirs = Directory.GetDirectories(folder);
            foreach (var group in dirs.GroupBy(d => Path.GetFileName(d).ToUpperInvariant()).Where(g => g.Count() > 1))
            {
                var keep = group.OrderByDescending(d => Directory.GetFileSystemEntries(d).Length).First();
                foreach (var other in group.Where(d => d != keep))
                {
                    MoveInto(other, keep);
                    merged++;
                }
            }
            var files = Directory.GetFiles(folder);
            foreach (var group in files.GroupBy(f => Path.GetFileName(f).ToUpperInvariant()).Where(g => g.Count() > 1))
            {
                var newest = group.OrderByDescending(File.GetLastWriteTimeUtc).First();
                foreach (var other in group.Where(f => f != newest)) { File.Delete(other); merged++; }
            }
            foreach (var d in Directory.GetDirectories(folder)) merged += MergeCaseDuplicates(d);
            return merged;
        }

        static void MoveInto(string source, string target)
        {
            foreach (var entry in Directory.GetFileSystemEntries(source))
            {
                var name = Path.GetFileName(entry);
                var existing = Directory.EnumerateFileSystemEntries(target, name, IgnoreCase).FirstOrDefault();
                if (Directory.Exists(entry))
                {
                    if (existing != null && Directory.Exists(existing)) MoveInto(entry, existing);
                    else Directory.Move(entry, Path.Combine(target, name));
                }
                else
                {
                    if (existing != null && File.Exists(existing))
                    {
                        if (File.GetLastWriteTimeUtc(entry) >= File.GetLastWriteTimeUtc(existing)) { File.Delete(existing); File.Move(entry, Path.Combine(target, name)); }
                        else File.Delete(entry);
                    }
                    else File.Move(entry, Path.Combine(target, name));
                }
            }
            Directory.Delete(source, true);
        }

        /// <summary>Root below which paths are matched case-insensitively (the imager folder).</summary>
        public static string Root { get; set; }

        /// <summary>
        /// Returns <paramref name="path"/> with every existing component spelled as on disk.
        /// Components that do not exist yet are kept as given. Paths outside <see cref="Root"/>
        /// are returned unchanged.
        /// </summary>
        public static string Resolve(string path)
        {
            if (string.IsNullOrEmpty(path)) return path;
            if (path.IndexOfAny(Wildcards) >= 0)
            {
                // wildcard in the last component only ("folder/*", "x/*.info"): resolve the folder
                var slash = path.TrimEnd('/').LastIndexOf('/');
                if (slash <= 0 || path.Substring(0, slash).IndexOfAny(Wildcards) >= 0) return path;
                return Resolve(path.Substring(0, slash)) + path.Substring(slash);
            }
            string full;
            try { full = Path.GetFullPath(path); } catch { return path; }
            if (File.Exists(full) || Directory.Exists(full)) return path;
            if (string.IsNullOrEmpty(Root) || !full.StartsWith(Root.TrimEnd('/') + "/", StringComparison.Ordinal)) return path;

            var current = Root.TrimEnd('/');
            var rest = full.Substring(current.Length).Split('/', StringSplitOptions.RemoveEmptyEntries);
            for (int i = 0; i < rest.Length; i++)
            {
                var exact = Path.Combine(current, rest[i]);
                if (Directory.Exists(exact) || File.Exists(exact)) { current = exact; continue; }
                string match = null;
                if (Directory.Exists(current))
                {
                    try { match = Directory.EnumerateFileSystemEntries(current, rest[i], IgnoreCase).FirstOrDefault(); }
                    catch { match = null; }
                }
                if (match == null)
                {
                    current = Path.Combine(new[] { current }.Concat(rest.Skip(i)).ToArray());
                    break;
                }
                current = match;
            }
            return current;
        }
    }
}
