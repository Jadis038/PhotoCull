using System.IO;

namespace YingShai.Core;

public enum OutputDirKind
{
    DefaultSubfolder,  // <sourceFolder>\筛选
    MultiCamParent,    // <parentOfSourceFolder>\筛选
    Custom,            // 用户指定的自定义目录（直接存入，不再套一层「筛选」）
    MissingParent      // 多机位模式开启且无自定义目录，但 sourceFolder 位于盘符/共享根目录无上一级目录
}

public readonly record struct OutputDirResolution(
    string? OutputPath,
    OutputDirKind Kind,
    bool NeedsCustomSelection,
    bool IsSameAsSource);

/// <summary>
/// 全局路径约定。用户数据全部放在 %LOCALAPPDATA%\影·筛\ 下（中文目录，Windows 完全支持）。
/// 图片目录里只会出现一个「筛选」子目录，绝不写数据库文件。
/// </summary>
public static class AppPaths
{
    /// <summary>筛选输出子目录名（在图片目录内创建）。</summary>
    public const string FilterFolderName = "筛选";

    /// <summary>
    /// %LOCALAPPDATA%\影·筛
    /// 可用环境变量 YING_SHAI_DATA 覆盖（便携模式 / 自动化测试 / 沙箱环境用；默认不用）。
    /// </summary>
    public static string Root { get; } = ResolveRoot();

    private static string ResolveRoot()
    {
        var overridden = Environment.GetEnvironmentVariable("YING_SHAI_DATA");
        if (!string.IsNullOrWhiteSpace(overridden)) return overridden;
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "影·筛");
    }

    /// <summary>索引（SQLite）与设置所在目录。</summary>
    public static string StateDir => Path.Combine(Root, "state");

    /// <summary>缩略图磁盘缓存。</summary>
    public static string CacheDir => Path.Combine(Root, "cache");

    /// <summary>日志与崩溃转储。</summary>
    public static string LogDir => Path.Combine(Root, "logs");

    public static string SettingsFile => Path.Combine(Root, "settings.json");

    /// <summary>全局索引库（每文件夹一张表，按文件夹路径哈希分表）。</summary>
    public static string IndexDbPath => Path.Combine(StateDir, "index.db");

    public static void EnsureDirectories()
    {
        Directory.CreateDirectory(Root);
        Directory.CreateDirectory(StateDir);
        Directory.CreateDirectory(CacheDir);
        Directory.CreateDirectory(LogDir);
    }

    /// <summary>把任意路径变成 Win32 长路径形式（&gt;260 字符时加 \\?\ 前缀）。</summary>
    public static string ToLongPath(string path)
    {
        if (string.IsNullOrEmpty(path)) return path;
        if (path.StartsWith(@"\\?\", StringComparison.Ordinal)) return path;
        if (path.StartsWith(@"\\", StringComparison.Ordinal)) return @"\\?\UNC\" + path.Substring(2);
        if (path.Length >= 240 && Path.IsPathFullyQualified(path)) return @"\\?\" + path;
        return path;
    }

    /// <summary>相对路径显示用的短名。</summary>
    public static string SafeFileName(string path)
    {
        try { return Path.GetFileName(path); } catch { return path; }
    }

    /// <summary>标准化目录路径（保留根目录末尾反斜杠，其余去除末尾斜杠）。</summary>
    public static string NormalizeDirPath(string path)
    {
        string full = Path.GetFullPath(path);
        string? root = Path.GetPathRoot(full);
        if (!string.IsNullOrEmpty(root) &&
            string.Equals(full.TrimEnd('\\', '/'), root.TrimEnd('\\', '/'), StringComparison.OrdinalIgnoreCase))
            return root;
        return full.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
    }

    /// <summary>
    /// 安全获取目录的上一级目录。若为盘符根目录（如 F:\）或 UNC 共享根（如 \\server\share）则返回 null。
    /// 避免直接对 "F:" 调用 Directory.GetParent 产生相对路径误判。
    /// </summary>
    public static string? TryGetParentDirectory(string folderPath)
    {
        if (string.IsNullOrWhiteSpace(folderPath)) return null;
        try
        {
            string full = Path.GetFullPath(folderPath);
            string? root = Path.GetPathRoot(full);
            if (string.IsNullOrEmpty(root)) return null;
            string fullTrim = full.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            string rootTrim = root.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            if (string.Equals(fullTrim, rootTrim, StringComparison.OrdinalIgnoreCase))
                return null;
            return Directory.GetParent(fullTrim)?.FullName;
        }
        catch { return null; }
    }

    /// <summary>统一解析成片存放目录（自定义目录 > 多机位父级「筛选」 > 默认子目录「筛选」）。</summary>
    public static OutputDirResolution ResolveOutputDir(string? sourceFolder, Settings.AppSettings settings)
    {
        if (!string.IsNullOrWhiteSpace(settings.CustomOutputDir))
        {
            string custom = NormalizeDirPath(settings.CustomOutputDir);
            bool same = !string.IsNullOrWhiteSpace(sourceFolder) &&
                        string.Equals(custom, NormalizeDirPath(sourceFolder), StringComparison.OrdinalIgnoreCase);
            return new OutputDirResolution(custom, OutputDirKind.Custom, NeedsCustomSelection: false, IsSameAsSource: same);
        }

        if (settings.MultiCamMode)
        {
            if (string.IsNullOrWhiteSpace(sourceFolder))
                return new OutputDirResolution(null, OutputDirKind.MultiCamParent, NeedsCustomSelection: false, IsSameAsSource: false);
            string? parent = TryGetParentDirectory(sourceFolder);
            if (parent == null)
                return new OutputDirResolution(null, OutputDirKind.MissingParent, NeedsCustomSelection: true, IsSameAsSource: false);
            return new OutputDirResolution(Path.Combine(parent, FilterFolderName), OutputDirKind.MultiCamParent, NeedsCustomSelection: false, IsSameAsSource: false);
        }

        if (string.IsNullOrWhiteSpace(sourceFolder))
            return new OutputDirResolution(null, OutputDirKind.DefaultSubfolder, NeedsCustomSelection: false, IsSameAsSource: false);
        return new OutputDirResolution(Path.Combine(Path.GetFullPath(sourceFolder), FilterFolderName), OutputDirKind.DefaultSubfolder, NeedsCustomSelection: false, IsSameAsSource: false);
    }
}
