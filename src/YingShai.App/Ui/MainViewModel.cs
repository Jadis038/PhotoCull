using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Windows.Media.Imaging;
using YingShai.Core.Model;
using YingShai.Core.Scanning;
using YingShai.Core.Session;
using YingShai.Core.Settings;

namespace YingShai.App.Ui;

/// <summary>主窗口的视图模型：把 ViewerSession 的状态翻译成界面文字与图片。</summary>
public sealed class MainViewModel : INotifyPropertyChanged
{
    public ViewerSession Session { get; }

    public ObservableCollection<ImageItem> Items => Session.Items;

    public MainViewModel(ViewerSession session)
    {
        Session = session;
        Session.CountsChanged += (_, _) => RaiseCounts();
        Session.CurrentChanged += (_, _) => RaiseCurrent();
        // 状态栏开机就显示版本，方便确认装的是哪个版本
        var ver = typeof(MainViewModel).Assembly.GetName().Version;
        _statusText = $"影·筛 {(ver != null ? ver.ToString(3) : "")} · 拖入文件夹或用「打开文件夹」开始";
    }

    // ——— 当前项（唯一数据源是 ViewerSession.Current，UI 与代码都改它） ———

    public ImageItem? Current
    {
        get => Session.Current;
        set
        {
            if (ReferenceEquals(Session.Current, value)) return;
            Session.SetCurrent(value);
            RaiseCurrent();
        }
    }

    private void RaiseCurrent()
    {
        Raise(nameof(Current));
        Raise(nameof(CurrentInfo));
        Raise(nameof(FilePathText));
        Raise(nameof(SizeText));
    }

    /// <summary>元数据补齐后刷信息栏。</summary>
    public void RefreshInfo()
    {
        Raise(nameof(CurrentInfo));
        Raise(nameof(SizeText));
    }

    public PhotoMetadata CurrentInfo => Current?.Metadata ?? new PhotoMetadata();

    // ——— 大图 ———

    private BitmapSource? _largeImage;
    public BitmapSource? LargeImage
    {
        get => _largeImage;
        set { _largeImage = value; Raise(); Raise(nameof(HasImage)); }
    }

    public bool HasImage => _largeImage != null;

    private BitmapSource? _fullImage;
    /// <summary>100% 查看时的全解图像（可能为 null）。</summary>
    public BitmapSource? FullImage
    {
        get => _fullImage;
        set { _fullImage = value; Raise(); }
    }

    private bool _imageLoading;
    public bool ImageLoading
    {
        get => _imageLoading;
        set { _imageLoading = value; Raise(); }
    }

    // ——— 计数 ———

    public string CountText => $"已筛 {Session.MarkedCount} / 共 {Session.TotalCount}";
    public string RemainingText => $"待筛 {Session.RemainingCount}";
    public string FilePathText => Current?.FullPath ?? "";

    /// <summary>信息栏最下方的版本号行（作者/图标署名在上一行）。</summary>
    public string AppVersionText => $"影·筛 v{typeof(MainViewModel).Assembly.GetName().Version?.ToString(3)}";

    public string SizeText => Current == null ? "—" : FormatSize(Current.Size);

    public static string FormatSize(long bytes)
    {
        if (bytes < 1024) return $"{bytes} B";
        if (bytes < 1024 * 1024) return $"{bytes / 1024.0:0.#} KB";
        if (bytes < 1024L * 1024 * 1024) return $"{bytes / 1048576.0:0.#} MB";
        return $"{bytes / 1073741824.0:0.##} GB";
    }

    // ——— 排序 ———

    public SortMode SortMode
    {
        get => Session.SortMode;
        set
        {
            if (Session.SortMode == value) return;
            Session.SetSort(value, Session.SortDescending);
            Raise();
        }
    }

    public bool SortDescending
    {
        get => Session.SortDescending;
        set
        {
            if (Session.SortDescending == value) return;
            Session.SetSort(Session.SortMode, value);
            Raise();
        }
    }

    // ——— 复制/移动 ———

    public bool MarkByMove
    {
        get => Session.Settings.MarkMode == MarkMode.Move;
        set
        {
            Session.Settings.MarkMode = value ? MarkMode.Move : MarkMode.Copy;
            Session.Settings.Save();
            Raise();
            Raise(nameof(MarkModeText));
        }
    }

    public string MarkModeText => MarkByMove ? "当前：移动" : "当前：复制";

    // ——— 成片存放位置（多机位模式 / 自定义位置） ———

    public bool HasCustomOutputDir => !string.IsNullOrWhiteSpace(Session.Settings.CustomOutputDir);

    public string CustomOutputButtonText => HasCustomOutputDir ? "已自定义位置" : "存放位置";

    public string MultiCamToolTip
    {
        get
        {
            string baseTip = "默认关闭（成片放入照片目录\\筛选）；开启后放入照片所在文件夹上一级目录的「筛选」文件夹。若无上一级目录，将自动打开自定义存放位置界面。";
            if (HasCustomOutputDir)
                return baseTip + $"\n（注意：当前已设自定义位置，将优先存入：{Session.Settings.CustomOutputDir}）";
            return baseTip;
        }
    }

    public string OutputDirToolTip
    {
        get
        {
            var r = YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings);
            return r.Kind switch
            {
                YingShai.Core.OutputDirKind.Custom => r.IsSameAsSource
                    ? $"自定义成片存放位置：{r.OutputPath}\n⚠ 不能与当前照片目录相同，点击修改或恢复默认"
                    : $"自定义成片存放位置（优先生效）：{r.OutputPath}\n点击修改或恢复默认",
                YingShai.Core.OutputDirKind.MultiCamParent => r.OutputPath != null
                    ? $"多机位模式成片位置：{r.OutputPath}\n点击设置自定义成片存放位置"
                    : "多机位模式已开启：打开文件夹后放入上一级目录\\筛选\n点击设置自定义成片存放位置",
                YingShai.Core.OutputDirKind.MissingParent =>
                    "当前目录没有上一级目录，点击设置自定义成片存放位置",
                _ => r.OutputPath != null
                    ? $"默认成片位置：{r.OutputPath}\n点击设置自定义成片存放位置"
                    : "默认成片位置：照片目录\\筛选\n点击设置自定义成片存放位置"
            };
        }
    }

    public void RefreshOutputLocation()
    {
        Raise(nameof(HasCustomOutputDir));
        Raise(nameof(CustomOutputButtonText));
        Raise(nameof(MultiCamToolTip));
        Raise(nameof(OutputDirToolTip));
    }

    // ——— 状态 ———

    private string _statusText = "拖入文件夹或用「打开文件夹」开始";
    public string StatusText { get => _statusText; set { _statusText = value; Raise(); } }

    private string _progressText = "";
    public string ProgressText { get => _progressText; set { _progressText = value; Raise(); } }

    private string _zoomText = "适应窗口";
    public string ZoomText { get => _zoomText; set { _zoomText = value; Raise(); } }

    public bool CanUndo => Session.Marks.UndoDepth > 0;
    public string UndoText => Session.Marks.UndoDepth == 0 ? "撤销" : $"撤销 ({Session.Marks.UndoDepth})";

    public void RaiseCounts()
    {
        Raise(nameof(CountText));
        Raise(nameof(RemainingText));
        Raise(nameof(CanUndo));
        Raise(nameof(UndoText));
        Raise(nameof(SizeText));
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    private void Raise([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
