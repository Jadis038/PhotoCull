using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using YingShai.Core;
using YingShai.Core.Settings;

namespace YingShai.App.Ui;

/// <summary>「自定义成片存放位置」暗房模态对话框。</summary>
public static class OutputDirDialog
{
    /// <summary>
    /// 打开自定义成片存放位置弹窗。
    /// 返回 true 表示用户在弹窗内更改了自定义存放位置（新选了目录或恢复默认）。
    /// </summary>
    public static bool Show(Window owner, string? sourceFolder, AppSettings settings, string? notice = null)
    {
        bool changed = false;

        var win = new Window
        {
            Title = "自定义成片存放位置 — 影·筛",
            Width = 540,
            SizeToContent = SizeToContent.Height,
            ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = new SolidColorBrush(Color.FromRgb(0x17, 0x17, 0x1B)),
            Foreground = new SolidColorBrush(Color.FromRgb(0xF0, 0xF0, 0xF4)),
            FontFamily = new FontFamily("Segoe UI Variable Text, Microsoft YaHei UI, Segoe UI"),
            Owner = owner
        };
        DarkTitleBar.Apply(win);

        var outer = new Grid();
        outer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        outer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        outer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        // 顶部标题
        var header = new Border
        {
            Padding = new Thickness(22, 16, 22, 12),
            BorderBrush = new SolidColorBrush(Color.FromRgb(0x28, 0x28, 0x31)),
            BorderThickness = new Thickness(0, 0, 0, 1),
            Child = new StackPanel
            {
                Children =
                {
                    new TextBlock
                    {
                        Text = "自定义成片存放位置",
                        FontSize = 16.5,
                        FontWeight = FontWeights.SemiBold,
                        Foreground = new SolidColorBrush(Color.FromRgb(0xF4, 0xF4, 0xF7))
                    },
                    new TextBlock
                    {
                        Text = "控制按空格 / X 筛选后的成片（及伴生文件）保存目录",
                        FontSize = 12,
                        Foreground = new SolidColorBrush(Color.FromRgb(0x88, 0x88, 0x96)),
                        Margin = new Thickness(0, 3, 0, 0)
                    }
                }
            }
        };
        Grid.SetRow(header, 0);
        outer.Children.Add(header);

        // 内容区
        var body = new StackPanel { Margin = new Thickness(22, 14, 22, 16) };

        if (!string.IsNullOrWhiteSpace(notice))
        {
            body.Children.Add(new Border
            {
                Background = new SolidColorBrush(Color.FromArgb(0x24, 0xF2, 0x99, 0x4A)),
                BorderBrush = new SolidColorBrush(Color.FromArgb(0x66, 0xF2, 0x99, 0x4A)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(12, 8, 12, 8),
                Margin = new Thickness(0, 0, 0, 12),
                Child = new TextBlock
                {
                    Text = notice,
                    FontSize = 12,
                    Foreground = new SolidColorBrush(Color.FromRgb(0xF7, 0xBA, 0x7A)),
                    TextWrapping = TextWrapping.Wrap
                }
            });
        }

        // 当前生效模式徽章 + 路径卡片
        var modeLabelRow = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 7) };
        modeLabelRow.Children.Add(new TextBlock
        {
            Text = "当前生效规则：",
            FontSize = 12,
            Foreground = new SolidColorBrush(Color.FromRgb(0xA6, 0xA6, 0xB2)),
            VerticalAlignment = VerticalAlignment.Center
        });

        var modeBadgeText = new TextBlock { FontSize = 11.5, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
        var modeBadge = new Border
        {
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(9, 2, 9, 2),
            BorderThickness = new Thickness(1),
            Margin = new Thickness(4, 0, 0, 0),
            Child = modeBadgeText
        };
        modeLabelRow.Children.Add(modeBadge);
        body.Children.Add(modeLabelRow);

        var pathText = new TextBlock
        {
            FontSize = 12.5,
            Foreground = new SolidColorBrush(Color.FromRgb(0xF0, 0xF0, 0xF4)),
            TextWrapping = TextWrapping.Wrap,
            FontFamily = new FontFamily("Cascadia Mono, Consolas, Microsoft YaHei UI")
        };
        body.Children.Add(new Border
        {
            Background = new SolidColorBrush(Color.FromRgb(0x1E, 0x1E, 0x24)),
            BorderBrush = new SolidColorBrush(Color.FromRgb(0x2E, 0x2E, 0x38)),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(6),
            Padding = new Thickness(12, 10, 12, 10),
            Margin = new Thickness(0, 0, 0, 12),
            Child = pathText
        });

        body.Children.Add(new TextBlock
        {
            Text = "· 自定义位置优先生效，成片直接存入所选目录；点击「恢复默认」可回到默认或「多机位模式」规则。\n" +
                   "· 多机位模式下，不同机位的同名照片会自动编号（如 IMG_0001 (1).NEF），绝不覆盖已有文件。",
            FontSize = 11.5,
            LineHeight = 18,
            Foreground = new SolidColorBrush(Color.FromRgb(0x88, 0x88, 0x96)),
            TextWrapping = TextWrapping.Wrap
        });

        Grid.SetRow(body, 1);
        outer.Children.Add(body);

        // 底部按钮栏
        var footerGrid = new Grid();
        footerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        footerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var leftBtns = new StackPanel { Orientation = Orientation.Horizontal };
        var openBtn = new Button { Content = "打开目录", Height = 30, Padding = new Thickness(12, 0, 12, 0), Margin = new Thickness(0, 0, 8, 0) };
        var resetBtn = new Button { Content = "恢复默认", Height = 30, Padding = new Thickness(12, 0, 12, 0) };
        leftBtns.Children.Add(openBtn);
        leftBtns.Children.Add(resetBtn);
        Grid.SetColumn(leftBtns, 0);
        footerGrid.Children.Add(leftBtns);

        var rightBtns = new StackPanel { Orientation = Orientation.Horizontal };
        var pickBtn = new Button { Content = "选择文件夹…", Height = 30, Padding = new Thickness(14, 0, 14, 0), Margin = new Thickness(0, 0, 8, 0) };
        var closeBtn = new Button { Content = "关闭", Height = 30, Width = 78, IsCancel = true, Margin = new Thickness(0) };
        rightBtns.Children.Add(pickBtn);
        rightBtns.Children.Add(closeBtn);
        Grid.SetColumn(rightBtns, 1);
        footerGrid.Children.Add(rightBtns);

        if (Application.Current?.TryFindResource("ToolButton") is Style toolStyle)
        {
            openBtn.Style = toolStyle;
            resetBtn.Style = toolStyle;
            closeBtn.Style = toolStyle;
        }
        if (Application.Current?.TryFindResource("PrimaryButton") is Style primaryStyle)
            pickBtn.Style = primaryStyle;

        void RefreshState()
        {
            var r = AppPaths.ResolveOutputDir(sourceFolder, settings);
            bool hasCustom = !string.IsNullOrWhiteSpace(settings.CustomOutputDir);
            resetBtn.IsEnabled = hasCustom;

            switch (r.Kind)
            {
                case OutputDirKind.Custom:
                    modeBadgeText.Text = "自定义位置";
                    modeBadgeText.Foreground = new SolidColorBrush(Color.FromRgb(0x3B, 0x9B, 0xFF));
                    modeBadge.Background = new SolidColorBrush(Color.FromArgb(0x22, 0x3B, 0x9B, 0xFF));
                    modeBadge.BorderBrush = new SolidColorBrush(Color.FromArgb(0x55, 0x3B, 0x9B, 0xFF));
                    pathText.Text = r.IsSameAsSource
                        ? $"{r.OutputPath}\n（⚠ 与当前照片目录相同，请重新选择或恢复默认）"
                        : r.OutputPath!;
                    break;
                case OutputDirKind.MultiCamParent:
                    modeBadgeText.Text = "多机位模式";
                    modeBadgeText.Foreground = new SolidColorBrush(Color.FromRgb(0x3B, 0x9B, 0xFF));
                    modeBadge.Background = new SolidColorBrush(Color.FromArgb(0x22, 0x3B, 0x9B, 0xFF));
                    modeBadge.BorderBrush = new SolidColorBrush(Color.FromArgb(0x55, 0x3B, 0x9B, 0xFF));
                    pathText.Text = r.OutputPath ?? "（打开文件夹后存入：上一级目录\\筛选）";
                    break;
                case OutputDirKind.MissingParent:
                    modeBadgeText.Text = "多机位模式（需自定义）";
                    modeBadgeText.Foreground = new SolidColorBrush(Color.FromRgb(0xF2, 0x99, 0x4A));
                    modeBadge.Background = new SolidColorBrush(Color.FromArgb(0x22, 0xF2, 0x99, 0x4A));
                    modeBadge.BorderBrush = new SolidColorBrush(Color.FromArgb(0x55, 0xF2, 0x99, 0x4A));
                    pathText.Text = "当前照片目录没有上一级目录，请点击「选择文件夹…」指定成片存放位置";
                    break;
                default:
                    modeBadgeText.Text = "默认模式";
                    modeBadgeText.Foreground = new SolidColorBrush(Color.FromRgb(0x2F, 0xD1, 0x7B));
                    modeBadge.Background = new SolidColorBrush(Color.FromArgb(0x1C, 0x2F, 0xD1, 0x7B));
                    modeBadge.BorderBrush = new SolidColorBrush(Color.FromArgb(0x44, 0x2F, 0xD1, 0x7B));
                    pathText.Text = r.OutputPath ?? "（打开文件夹后存入：照片目录\\筛选）";
                    break;
            }

            openBtn.IsEnabled = !string.IsNullOrEmpty(r.OutputPath) && Directory.Exists(AppPaths.ToLongPath(r.OutputPath));
        }

        openBtn.Click += (_, _) =>
        {
            var r = AppPaths.ResolveOutputDir(sourceFolder, settings);
            if (!string.IsNullOrEmpty(r.OutputPath) && Directory.Exists(AppPaths.ToLongPath(r.OutputPath)))
            {
                try { Process.Start(new ProcessStartInfo("explorer.exe", $"\"{r.OutputPath}\"") { UseShellExecute = true }); }
                catch { }
            }
        };

        resetBtn.Click += (_, _) =>
        {
            if (string.IsNullOrWhiteSpace(settings.CustomOutputDir)) return;
            settings.CustomOutputDir = null;
            settings.Save();
            changed = true;
            RefreshState();
        };

        pickBtn.Click += (_, _) =>
        {
            var dlg = new Microsoft.Win32.OpenFolderDialog
            {
                Title = "选择自定义成片存放位置",
                Multiselect = false
            };
            if (!string.IsNullOrWhiteSpace(settings.CustomOutputDir) && Directory.Exists(settings.CustomOutputDir))
                dlg.InitialDirectory = settings.CustomOutputDir;
            else if (!string.IsNullOrWhiteSpace(sourceFolder))
            {
                string? parent = AppPaths.TryGetParentDirectory(sourceFolder);
                if (!string.IsNullOrEmpty(parent) && Directory.Exists(parent))
                    dlg.InitialDirectory = parent;
                else if (Directory.Exists(sourceFolder))
                    dlg.InitialDirectory = sourceFolder;
            }

            if (dlg.ShowDialog(win) != true) return;
            string picked = AppPaths.NormalizeDirPath(dlg.FolderName);
            if (!string.IsNullOrWhiteSpace(sourceFolder) &&
                string.Equals(picked, AppPaths.NormalizeDirPath(sourceFolder), StringComparison.OrdinalIgnoreCase))
            {
                MessageBox.Show(win, "成片存放位置不能与当前照片目录相同，请选择其他目录。",
                    "影·筛", MessageBoxButton.OK, MessageBoxImage.Warning);
                return;
            }

            settings.CustomOutputDir = picked;
            settings.Save();
            changed = true;
            RefreshState();
        };

        RefreshState();

        var footer = new Border
        {
            Padding = new Thickness(22, 12, 22, 14),
            BorderBrush = new SolidColorBrush(Color.FromRgb(0x28, 0x28, 0x31)),
            BorderThickness = new Thickness(0, 1, 0, 0),
            Child = footerGrid
        };
        Grid.SetRow(footer, 2);
        outer.Children.Add(footer);

        win.Content = outer;
        win.ShowDialog();
        return changed;
    }
}
