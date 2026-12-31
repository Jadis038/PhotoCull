using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace YingShai.App.Ui;

/// <summary>「快捷键说明」窗口：展示全部键盘与鼠标组合操作。</summary>
public static class ShortcutsWindow
{
    private static readonly (string Section, (string Keys, string Desc)[] Rows)[] Sections =
    {
        ("键盘 — 筛选", new[]
        {
            ("X / 空格", "标记 / 取消标记当前图（画面停留，再按可切换）"),
            ("← / →", "上一张 / 下一张"),
            ("Ctrl+Z", "撤销上一步操作"),
        }),
        ("键盘 — 星级与保护", new[]
        {
            ("1 ~ 5（含小键盘）", "给当前图标 1~5 星；再按同一数字清除"),
            ("0（含小键盘 0）", "清除当前图星标（无星标）"),
            ("S", "保护（锁定）当前图 / 解锁 —— 受保护的图不会被取消筛选"),
        }),
        ("键盘 — 大图", new[]
        {
            ("↑ / ↓", "以画面中心为锚放大 / 缩小（约 10%，超过 100% 自动换原图细节）"),
            ("Enter", "放大到 100%（像素 1:1），支持快速连按"),
            ("Z", "回到「适配窗口」大小"),
            ("+ / -", "大图放大 / 缩小"),
            ("Ctrl + 方向键", "平移大图（等同按住鼠标拖动）：← 左移 · → 右移 · ↑ 上移 · ↓ 下移"),
        }),
        ("界面布局", new[]
        {
            ("拖动竖向分隔条", "调节右侧信息栏宽度"),
            ("拖动横向分隔条", "调节下方缩略图条高度（缩略图等比自适应）"),
            ("工具栏【信息栏】", "收起 / 展开右侧信息栏（记住宽度）"),
            ("工具栏【缩略图条】", "收起 / 展开下方缩略图条（记住高度）"),
        }),
        ("键盘 — 其它", new[]
        {
            ("F11", "全屏显示（不覆盖任务栏）/ 还原"),
            ("Ctrl+O", "打开文件夹"),
            ("F5", "刷新（重新核对索引与「筛选」内容）"),
            ("Home / End", "跳到第一张 / 最后一张"),
        }),
        ("鼠标与组合键", new[]
        {
            ("单击缩略图", "在上方查看这张图"),
            ("双击缩略图", "标记 / 取消标记"),
            ("双击大图", "100% 像素 1:1 ↔ 适应窗口（以双击点为锚）"),
            ("左键拖动大图", "平移画面"),
            ("滚轮", "大图上下平移"),
            ("Ctrl+滚轮", "大图左右平移"),
            ("Alt+滚轮", "以光标为中心缩放"),
            ("右键缩略图", "菜单：移入筛选 / 取消筛选 / 在资源管理器中显示"),
        }),
        ("帧针模式（工具栏勾选，默认开启）", new[]
        {
            ("滚动缩略图条", "中线（帧针）对准哪张，上方就显示哪张"),
            ("空格 / 双击", "标记帧针当前指向的图"),
        }),
        ("成片存放位置（工具栏）", new[]
        {
            ("多机位模式", "默认关闭（成片放入照片目录\\筛选）；开启后放入照片所在文件夹上一级目录的「筛选」文件夹，无上一级目录时自动弹出自定义选择界面"),
            ("存放位置", "自定义成片存放目录（优先生效）；支持打开目录与一键恢复默认"),
        }),
    };

    public static void Show(Window? owner)
    {
        var win = new Window
        {
            Title = "快捷键说明 — 影·筛",
            Width = 600,
            Height = 680,
            MinWidth = 480,
            MinHeight = 420,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = new SolidColorBrush(Color.FromRgb(0x17, 0x17, 0x1B)),
            Foreground = new SolidColorBrush(Color.FromRgb(0xF0, 0xF0, 0xF4)),
            FontFamily = new FontFamily("Segoe UI Variable Text, Microsoft YaHei UI, Segoe UI"),
            Owner = owner
        };
        DarkTitleBar.Apply(win);

        var outer = new Grid();
        outer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        outer.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        outer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        // 顶部标题栏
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
                        Text = "快捷键说明",
                        FontSize = 17,
                        FontWeight = FontWeights.SemiBold,
                        Foreground = new SolidColorBrush(Color.FromRgb(0xF4, 0xF4, 0xF7))
                    },
                    new TextBlock
                    {
                        Text = "所有键盘、鼠标与布局操作一览（Esc 关闭）",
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
        var body = new StackPanel { Margin = new Thickness(20, 12, 20, 16) };
        var cardBg = new SolidColorBrush(Color.FromRgb(0x1E, 0x1E, 0x24));
        var cardBorder = new SolidColorBrush(Color.FromRgb(0x2C, 0x2C, 0x36));
        var keyBg = new SolidColorBrush(Color.FromRgb(0x28, 0x28, 0x32));
        var keyBorder = new SolidColorBrush(Color.FromRgb(0x3B, 0x3B, 0x48));
        var keyFg = new SolidColorBrush(Color.FromRgb(0xF0, 0xF0, 0xF5));
        var descFg = new SolidColorBrush(Color.FromRgb(0xA6, 0xA6, 0xB4));
        var secFg = new SolidColorBrush(Color.FromRgb(0x3B, 0x9B, 0xFF));
        cardBg.Freeze(); cardBorder.Freeze(); keyBg.Freeze(); keyBorder.Freeze();
        keyFg.Freeze(); descFg.Freeze(); secFg.Freeze();

        foreach (var (section, rows) in Sections)
        {
            body.Children.Add(new TextBlock
            {
                Text = section,
                FontSize = 12,
                FontWeight = FontWeights.SemiBold,
                Foreground = secFg,
                Margin = new Thickness(2, 10, 0, 6)
            });

            var cardPanel = new StackPanel();
            for (int i = 0; i < rows.Length; i++)
            {
                var (keys, desc) = rows[i];
                var row = new Grid { Margin = new Thickness(0, 4, 0, 4) };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(178) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

                var pill = new Border
                {
                    Background = keyBg,
                    BorderBrush = keyBorder,
                    BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(5),
                    Padding = new Thickness(8, 3, 8, 3),
                    HorizontalAlignment = HorizontalAlignment.Left,
                    VerticalAlignment = VerticalAlignment.Center,
                    Child = new TextBlock { Text = keys, Foreground = keyFg, FontSize = 11.5, FontWeight = FontWeights.Medium }
                };

                var d = new TextBlock
                {
                    Text = desc,
                    Foreground = descFg,
                    FontSize = 12.5,
                    TextWrapping = TextWrapping.Wrap,
                    VerticalAlignment = VerticalAlignment.Center
                };
                Grid.SetColumn(pill, 0);
                Grid.SetColumn(d, 1);
                row.Children.Add(pill);
                row.Children.Add(d);
                cardPanel.Children.Add(row);
            }

            body.Children.Add(new Border
            {
                Background = cardBg,
                BorderBrush = cardBorder,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(12, 6, 12, 6),
                Child = cardPanel
            });
        }

        var scroll = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Content = body
        };
        Grid.SetRow(scroll, 1);
        outer.Children.Add(scroll);

        // 底部关闭栏
        var close = new Button
        {
            Content = "关闭",
            Width = 92,
            Margin = new Thickness(0),
            HorizontalAlignment = HorizontalAlignment.Right,
            IsCancel = true
        };
        if (Application.Current?.TryFindResource("ToolButton") is Style btnStyle)
            close.Style = btnStyle;

        var footer = new Border
        {
            Padding = new Thickness(20, 10, 20, 14),
            BorderBrush = new SolidColorBrush(Color.FromRgb(0x28, 0x28, 0x31)),
            BorderThickness = new Thickness(0, 1, 0, 0),
            Child = close
        };
        Grid.SetRow(footer, 2);
        outer.Children.Add(footer);

        win.Content = outer;
        win.Show();
    }
}
