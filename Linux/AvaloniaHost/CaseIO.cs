// System.IO.File / System.IO.Directory as used by the scripts, with every path matched to
// the files on disk regardless of letter case (see PathCase). On Linux the script loader
// rewrites [System.IO.File]::X(...) and [System.IO.Directory]::X(...) to these classes.

using System.Collections.Generic;
using System.IO;
using System.Text;

namespace Emu68Imager.AvaloniaHost
{
    public static class CaseFile
    {
        static string R(string p) => PathCase.Resolve(p);

        public static bool Exists(string path) => File.Exists(R(path));
        public static byte[] ReadAllBytes(string path) => File.ReadAllBytes(R(path));
        public static string ReadAllText(string path) => File.ReadAllText(R(path));
        public static string ReadAllText(string path, Encoding encoding) => File.ReadAllText(R(path), encoding);
        public static string[] ReadAllLines(string path) => File.ReadAllLines(R(path));
        public static string[] ReadAllLines(string path, Encoding encoding) => File.ReadAllLines(R(path), encoding);
        public static IEnumerable<string> ReadLines(string path) => File.ReadLines(R(path));
        public static IEnumerable<string> ReadLines(string path, Encoding encoding) => File.ReadLines(R(path), encoding);
        public static void WriteAllBytes(string path, byte[] bytes) => File.WriteAllBytes(Prepare(path), bytes);
        public static void WriteAllText(string path, string contents) => File.WriteAllText(Prepare(path), contents);
        public static void WriteAllText(string path, string contents, Encoding encoding) => File.WriteAllText(Prepare(path), contents, encoding);
        public static void WriteAllLines(string path, IEnumerable<string> contents) => File.WriteAllLines(Prepare(path), contents);
        public static void WriteAllLines(string path, IEnumerable<string> contents, Encoding encoding) => File.WriteAllLines(Prepare(path), contents, encoding);
        public static void AppendAllText(string path, string contents) => File.AppendAllText(Prepare(path), contents);
        public static void AppendAllText(string path, string contents, Encoding encoding) => File.AppendAllText(Prepare(path), contents, encoding);
        public static FileStream OpenRead(string path) => File.OpenRead(R(path));
        public static FileStream OpenWrite(string path) => File.OpenWrite(Prepare(path));
        public static FileStream Open(string path, FileMode mode) => File.Open(Prepare(path), mode);
        public static FileStream Open(string path, FileMode mode, FileAccess access) => File.Open(Prepare(path), mode, access);
        public static FileStream Open(string path, FileMode mode, FileAccess access, FileShare share) => File.Open(Prepare(path), mode, access, share);
        public static void Copy(string source, string destination) => File.Copy(R(source), Prepare(destination));
        public static void Copy(string source, string destination, bool overwrite) => File.Copy(R(source), Prepare(destination), overwrite);
        public static void Move(string source, string destination) => File.Move(R(source), Prepare(destination));
        public static void Move(string source, string destination, bool overwrite) => File.Move(R(source), Prepare(destination), overwrite);
        public static void Delete(string path) => File.Delete(R(path));
        public static FileAttributes GetAttributes(string path) => File.GetAttributes(R(path));
        public static void SetAttributes(string path, FileAttributes attributes) => File.SetAttributes(R(path), attributes);
        public static System.DateTime GetLastWriteTime(string path) => File.GetLastWriteTime(R(path));
        public static void SetLastWriteTime(string path, System.DateTime time) => File.SetLastWriteTime(R(path), time);
        public static void SetLastWriteTimeUtc(string path, System.DateTime time) => File.SetLastWriteTimeUtc(R(path), time);

        /// <summary>A file about to be written: an existing file or folders are reused whatever their case.</summary>
        static string Prepare(string path)
        {
            var resolved = R(path);
            var parent = Path.GetDirectoryName(Path.GetFullPath(resolved));
            if (!string.IsNullOrEmpty(parent) && !Directory.Exists(parent)) Directory.CreateDirectory(parent);
            return resolved;
        }
    }

    public static class CaseDirectory
    {
        static string R(string p) => PathCase.Resolve(p);

        public static bool Exists(string path) => Directory.Exists(R(path));
        public static DirectoryInfo CreateDirectory(string path) => Directory.CreateDirectory(R(path));
        public static void Delete(string path) => Directory.Delete(R(path));
        public static void Delete(string path, bool recursive) => Directory.Delete(R(path), recursive);
        public static void Move(string source, string destination) => Directory.Move(R(source), R(destination));
        public static string[] GetFiles(string path) => Directory.GetFiles(R(path));
        public static string[] GetFiles(string path, string pattern) => Directory.GetFiles(R(path), pattern, new EnumerationOptions { MatchCasing = MatchCasing.CaseInsensitive });
        public static string[] GetFiles(string path, string pattern, SearchOption option) => Directory.GetFiles(R(path), pattern, new EnumerationOptions { MatchCasing = MatchCasing.CaseInsensitive, RecurseSubdirectories = option == SearchOption.AllDirectories });
        public static string[] GetDirectories(string path) => Directory.GetDirectories(R(path));
        public static IEnumerable<string> EnumerateFiles(string path) => Directory.EnumerateFiles(R(path));
        public static IEnumerable<string> EnumerateFiles(string path, string pattern) => Directory.EnumerateFiles(R(path), pattern, new EnumerationOptions { MatchCasing = MatchCasing.CaseInsensitive });
        public static string GetCurrentDirectory() => Directory.GetCurrentDirectory();
        public static void SetCurrentDirectory(string path) => Directory.SetCurrentDirectory(R(path));
    }
}
