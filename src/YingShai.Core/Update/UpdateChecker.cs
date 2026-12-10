using System.Net.Http.Json;
using System.Text.Json;

namespace YingShai.Core.Update;

/// <summary>GitHub Releases 检测到的最新版本信息。</summary>
public sealed class UpdateInfo
{
    public Version? LatestVersion { get; init; }
    public string? TagName { get; init; }
    public string? Notes { get; init; }
    public string? MsiUrl { get; init; }

    /// <summary>本次信息来自哪个源（"镜像" / "直连"），便于日志与排错。</summary>
    public string? Source { get; init; }

    /// <summary>当前运行程序的版本（Core 与 App 同版本号）。</summary>
    public static Version CurrentVersion { get; } =
        new(typeof(UpdateChecker).Assembly.GetName().Version?.ToString(3) ?? "0.0.0");

    public bool HasUpdate => LatestVersion != null && LatestVersion > CurrentVersion;
}

/// <summary>
/// 更新检查（用户确认的新顺序）：
///   默认走镜像（ghproxy.net 代理 raw.githubusercontent 的 latest.json）；
///   检测到 VPN 环境 → 直接走 GitHub（API / raw 直连）；
///   镜像失败 → 再用 GitHub 直连兜底。
/// 任何网络失败都静默返回 null，绝不影响启动。
/// </summary>
public static class UpdateChecker
{
    public const string RepoOwner = "Jadis038";
    public const string RepoName = "PhotoCull";
    public const string RepoUrl = $"https://github.com/{RepoOwner}/{RepoName}";

    private const string MirrorPrefix = "https://ghproxy.net/";

    private static readonly HttpClient Http = CreateClient();

    private static HttpClient CreateClient()
    {
        var c = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        c.DefaultRequestHeaders.UserAgent.ParseAdd("YingShai-Updater/1.0");   // GitHub API 必须带 UA
        return c;
    }

    public static Version CurrentVersion { get; } =
        new(typeof(UpdateChecker).Assembly.GetName().Version?.ToString(3) ?? "0.0.0");

    /// <summary>本次检测是否走了 VPN 优先直连（供 UI/测试展示）。</summary>
    public static bool VpnDetected { get; private set; }

    public static async Task<UpdateInfo?> CheckLatestAsync(CancellationToken ct = default)
    {
        bool vpn = VpnDetector.IsVpnActive();
        VpnDetected = vpn;
        if (vpn)
        {
            // VPN 环境：GitHub 直连优先
            try { var info = await FromApiAsync(ct); if (info != null) return info; } catch { }
            try { var info = await FromJsonAsync(ct); if (info != null) return info; } catch { }
            return null;
        }
        // 默认镜像优先
        try { var info = await FromJsonAsync(ct); if (info != null) return info; } catch { }
        try { var info = await FromApiAsync(ct); if (info != null) return info; } catch { }
        return null;
    }

    /// <summary>GitHub Releases API（直连）。</summary>
    private static async Task<UpdateInfo?> FromApiAsync(CancellationToken ct)
    {
        using var resp = await Http.GetAsync($"https://api.github.com/repos/{RepoOwner}/{RepoName}/releases/latest", ct);
        resp.EnsureSuccessStatusCode();
        var json = await resp.Content.ReadFromJsonAsync<JsonElement>(cancellationToken: ct);
        string tag = json.GetProperty("tag_name").GetString() ?? "";
        string body = json.GetProperty("body").GetString() ?? "";
        string? url = null;
        if (json.TryGetProperty("assets", out var assets))
        {
            foreach (var a in assets.EnumerateArray())
            {
                var name = a.GetProperty("name").GetString() ?? "";
                if (name.EndsWith(".msi", StringComparison.OrdinalIgnoreCase))
                {
                    url = a.GetProperty("browser_download_url").GetString();
                    break;
                }
            }
        }
        var info = Build(tag, body, url, "直连");
        if (info != null) YingShai.Core.Util.AppLog.Info("更新检测：GitHub 直连成功 " + tag);
        return info;
    }

    /// <summary>仓库根 latest.json：默认走 ghproxy 镜像，失败再直连 raw.githubusercontent。</summary>
    private static async Task<UpdateInfo?> FromJsonAsync(CancellationToken ct)
    {
        var sources = new (string Url, string Name)[]
        {
            ($"{MirrorPrefix}https://raw.githubusercontent.com/{RepoOwner}/{RepoName}/main/latest.json", "镜像"),
            ($"https://raw.githubusercontent.com/{RepoOwner}/{RepoName}/main/latest.json", "直连"),
        };
        foreach (var (url, name) in sources)
        {
            try
            {
                using var resp = await Http.GetAsync(url, ct);
                resp.EnsureSuccessStatusCode();
                var json = await resp.Content.ReadFromJsonAsync<JsonElement>(cancellationToken: ct);
                var info = Build(json.GetProperty("tag").GetString() ?? "",
                                 json.GetProperty("notes").GetString() ?? "",
                                 json.GetProperty("msi").GetString(), name);
                if (info != null)
                {
                    YingShai.Core.Util.AppLog.Info($"更新检测：{name} latest.json 成功 {info.TagName}");
                    return info;
                }
            }
            catch (Exception ex) { YingShai.Core.Util.AppLog.Info($"更新检测：{name} latest.json 失败（{ex.GetType().Name}）"); }
        }
        return null;
    }

    private static UpdateInfo? Build(string tag, string notes, string? url, string source)
    {
        if (!Version.TryParse(tag.TrimStart('v', 'V'), out var v)) return null;
        return new UpdateInfo { LatestVersion = v, TagName = tag, Notes = notes, MsiUrl = url, Source = source };
    }

    /// <summary>
    /// 下载 MSI：默认先走 ghproxy 镜像；VPN 环境或镜像失败时直连 GitHub。
    /// </summary>
    public static async Task<string> DownloadAsync(string url, string destPath,
        Action<long, long>? progress, CancellationToken ct)
    {
        bool vpn = VpnDetector.IsVpnActive();
        var attempts = vpn
            ? new[] { url, MirrorPrefix + url }
            : new[] { MirrorPrefix + url, url };

        Exception? last = null;
        foreach (var u in attempts)
        {
            try
            {
                using var resp = await Http.GetAsync(u, HttpCompletionOption.ResponseHeadersRead, ct);
                resp.EnsureSuccessStatusCode();
                long total = resp.Content.Headers.ContentLength ?? -1;
                await using var src = await resp.Content.ReadAsStreamAsync(ct);
                await using var dst = File.Create(destPath);
                var buf = new byte[81920];
                long read = 0;
                int n;
                while ((n = await src.ReadAsync(buf, ct)) > 0)
                {
                    await dst.WriteAsync(buf.AsMemory(0, n), ct);
                    read += n;
                    try { progress?.Invoke(read, total); }
                    catch { /* 控制台重定向等场景下进度回调可能失败，绝不能带崩下载 */ }
                }
                return u;
            }
            catch (Exception ex) { last = ex; }
        }
        throw new Exception("下载失败：镜像与 GitHub 直连均不可达（" + last?.Message + "）");
    }

    /// <summary>启动安装程序：先给 2 秒让旧进程退出，再跑 msiexec（每用户安装，无 UAC）。</summary>
    public static void LaunchInstaller(string msiPath)
    {
        var psi = new System.Diagnostics.ProcessStartInfo
        {
            FileName = "cmd.exe",
            Arguments = $"/c timeout /t 2 /nobreak >nul & msiexec /i \"{msiPath}\" /qb",
            CreateNoWindow = true,
            UseShellExecute = false
        };
        System.Diagnostics.Process.Start(psi);
    }
}
