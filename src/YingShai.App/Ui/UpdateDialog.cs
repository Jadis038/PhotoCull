using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using YingShai.Core.Update;

namespace YingShai.App.Ui;

/// <summary>
/// 更新对话框（纯代码构建）：发现新版本 → 展示版本与更新说明 → 用户同意后
/// 下载 MSI（带进度条与进度文字）→ 启动安装器 → 应用退出交给安装。
/// </summary>
public static class UpdateDialog
{
    /// <summary>返回 true = 用户同意并已下载完成、安装器已启动。</summary>
    public static async Task<bool> ShowAndInstallAsync(Window owner, UpdateInfo info)
    {
        var tcs = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);

        var win = new Window
        {
            Title = "影·筛 更新",
            Width = 500,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterScreen,
            ResizeMode = ResizeMode.NoResize,
            Background = new SolidColorBrush(Color.FromRgb(0x17, 0x17, 0x1B)),
            Foreground = new SolidColorBrush(Color.FromRgb(0xF0, 0xF0, 0xF4)),
            FontFamily = new FontFamily("Segoe UI Variable Text, Microsoft YaHei UI, Segoe UI"),
            Owner = owner
        };
        DarkTitleBar.Apply(win);

        var verPill = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(0x22, 0x2F, 0xD1, 0x7B)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(0x55, 0x2F, 0xD1, 0x7B)),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(12),
            Padding = new Thickness(10, 3, 10, 3),
            HorizontalAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(0, 0, 0, 10),
            Child = new TextBlock
            {
                Text = $"发现新版本 {info.TagName}  ·  当前 v{UpdateInfo.CurrentVersion.ToString(3)}",
                FontSize = 12,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Color.FromRgb(0x2F, 0xD1, 0x7B))
            }
        };

        var titleText = new TextBlock
        {
            Text = "影·筛有可用更新",
            FontSize = 17,
            FontWeight = FontWeights.SemiBold,
            Foreground = new SolidColorBrush(Color.FromRgb(0xF4, 0xF4, 0xF8)),
            Margin = new Thickness(0, 0, 0, 10)
        };

        var notesBox = new TextBox
        {
            Text = string.IsNullOrWhiteSpace(info.Notes) ? "（无更新说明）" : TrimNotes(info.Notes),
            IsReadOnly = true,
            TextWrapping = TextWrapping.Wrap,
            MaxHeight = 200,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Background = new SolidColorBrush(Color.FromRgb(0x1E, 0x1E, 0x25)),
            Foreground = new SolidColorBrush(Color.FromRgb(0xDC, 0xDC, 0xE5)),
            BorderBrush = new SolidColorBrush(Color.FromRgb(0x2F, 0x2F, 0x3A)),
            BorderThickness = new Thickness(1),
            Padding = new Thickness(12, 10, 12, 10),
            FontSize = 12.5
        };

        var progressBar = new ProgressBar
        {
            Height = 6,
            Minimum = 0,
            Maximum = 100,
            Value = 0,
            Visibility = Visibility.Collapsed,
            Margin = new Thickness(0, 12, 0, 0),
            Background = new SolidColorBrush(Color.FromRgb(0x26, 0x26, 0x30)),
            Foreground = new SolidColorBrush(Color.FromRgb(0x2F, 0xD1, 0x7B)),
            BorderThickness = new Thickness(0)
        };

        var statusText = new TextBlock
        {
            Text = "下载完成后将自动启动安装（每用户安装，无需管理员权限）。",
            FontSize = 12,
            Foreground = new SolidColorBrush(Color.FromRgb(0x8E, 0x8E, 0x9C)),
            Margin = new Thickness(0, 10, 0, 0),
            TextWrapping = TextWrapping.Wrap
        };

        var okBtn = new Button { Content = "下载并安装", MinWidth = 112, Margin = new Thickness(0, 16, 8, 0), IsDefault = true };
        var noBtn = new Button { Content = "以后再说", MinWidth = 92, Margin = new Thickness(0, 16, 0, 0), IsCancel = true };
        if (Application.Current?.TryFindResource("PrimaryButton") is Style priStyle) okBtn.Style = priStyle;
        if (Application.Current?.TryFindResource("ToolButton") is Style toolStyle) noBtn.Style = toolStyle;

        okBtn.Click += async (_, _) =>
        {
            okBtn.IsEnabled = false;
            noBtn.IsEnabled = false;
            progressBar.Visibility = Visibility.Visible;
            progressBar.IsIndeterminate = true;
            statusText.Text = "正在连接下载服务器…";
            try
            {
                var dest = Path.Combine(Path.GetTempPath(), $"PhotoCull-Setup-{info.LatestVersion}.msi");
                await UpdateChecker.DownloadAsync(info.MsiUrl!, dest,
                    (done, total) => win.Dispatcher.Invoke(() =>
                    {
                        if (total > 0)
                        {
                            progressBar.IsIndeterminate = false;
                            progressBar.Value = Math.Clamp(done * 100.0 / total, 0, 100);
                            statusText.Text = $"正在下载… {done * 100 / Math.Max(1, total)}%（{done / 1048576.0:F1} / {total / 1048576.0:F1} MB）";
                        }
                        else
                        {
                            statusText.Text = $"正在下载… {done / 1048576.0:F1} MB";
                        }
                    }),
                    CancellationToken.None);
                progressBar.IsIndeterminate = false;
                progressBar.Value = 100;
                statusText.Text = "下载完成，正在启动安装程序…";
                UpdateChecker.LaunchInstaller(dest);
                tcs.TrySetResult(true);
                win.Close();
            }
            catch (Exception ex)
            {
                progressBar.Visibility = Visibility.Collapsed;
                statusText.Text = "下载失败：" + ex.Message;
                okBtn.IsEnabled = true;
                noBtn.IsEnabled = true;
            }
        };
        noBtn.Click += (_, _) => { tcs.TrySetResult(false); win.Close(); };

        win.Content = new StackPanel
        {
            Margin = new Thickness(22, 18, 22, 20),
            Children =
            {
                verPill,
                titleText,
                notesBox,
                progressBar,
                statusText,
                new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    HorizontalAlignment = HorizontalAlignment.Right,
                    Children = { okBtn, noBtn }
                }
            }
        };

        win.Closed += (_, _) => tcs.TrySetResult(tcs.Task.IsCompleted && tcs.Task.Result);
        win.Show();
        return await tcs.Task;
    }

    private static string TrimNotes(string notes)
    {
        notes = notes.Replace("\r\n", "\n").Trim();
        return notes.Length <= 800 ? notes : notes[..800] + "…";
    }
}
