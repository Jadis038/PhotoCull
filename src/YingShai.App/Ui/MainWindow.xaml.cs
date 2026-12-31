using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Runtime.InteropServices;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using YingShai.Core.Imaging;
using YingShai.Core.Jobs;
using YingShai.Core.Model;
using YingShai.Core.Ops;
using YingShai.Core.Session;
using YingShai.Core.Settings;

namespace YingShai.App.Ui;

public partial class MainWindow : Window
{
    private enum ZoomMode { Fit, Actual, Free }

    private readonly MainViewModel _vm;
    private ViewerSession Session => _vm.Session;

    private ZoomMode _mode = ZoomMode.Fit;
    private double _viewScale = 1.0;          // 虚拟画布缩放
    private double _viewTx, _viewTy;           // 整图左上角在屏幕上的位置（虚拟画布平移）
    private Int32Rect _cropRect = Int32Rect.Empty;  // 当前视口裁剪矩形（整图显示时为空）
    private string? _fullResFor;               // FullImage 属于哪个文件（换图时必须作废）
    private CancellationTokenSource? _fullResCts; // 当前图的自动高清升采样取消令牌
    private Task<BitmapSource?>? _fullResTask;    // 当前正在进行中的全解任务（去重，避免重复全解同一张）
    private string? _fullResTaskFor;
    private const double MaxDirectDisplayPixels = 4000;  // 超过这个显示尺寸就必须走视口裁剪
    private CancellationTokenSource? _imageCts;
    private bool _panning;
    private bool _panArmed;
    private ScrollViewer? _thumbScroll;
    private bool _needleSync;                       // 帧针模式下程序化选图时，暂时抑制帧针判定
    private bool _updatingMultiCamToggle;           // 初始化/回滚多机位开关时抑制弹窗重入
    internal bool SuppressDialogsForTest { get; set; } // 自动化测试期间抑制模态弹窗
    private DispatcherTimer? _needleSyncTimer;
    private const double ThumbItemWidthDefault = 168;
    private bool _playheadUIReady;                  // XAML 元素已就绪（InitializeComponent 后为 true）
    private double _zoomRefW;                       // 原图全分辨率宽度（缩放百分比统一以它为基准）
    private bool _scrollDriven;                     // 当前选图由帧针滚动触发（回调里不要回滚列表）
    private bool _inNeedleSync;                     // SyncNeedleToItem 重入标记
    private double _savedInfoWidth = 270;           // 信息栏上一次的宽度（收回后展开用）
    private double _savedThumbHeight = 232;         // 缩略图条上一次的高度
    private Point _panStart;
    private Vector _panOrigin;
    private readonly DispatcherTimer _priorityTimer;
    private readonly DispatcherTimer _progressTimer;
    private CancellationTokenSource? _warmupCts;
    private string _lastFolder = "";

    public MainWindow(MainViewModel vm)
    {
        _vm = vm;
        DarkTitleBar.Apply(this);
        InitializeComponent();
        _playheadUIReady = true;

        // 窗口图标：从内嵌资源读（XAML 里写相对路径会因中文资源名解析失败，这里用 pack URI + 兜底）
        try
        {
            Icon = BitmapFrame.Create(new Uri("pack://application:,,,/Assets/影筛.ico", UriKind.Absolute));
        }
        catch { }

        // 无颜色 / 亮色主题下也保证可读
        DataContext = vm;
        _vm.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(MainViewModel.Current)) OnCurrentChanged();
            if (e.PropertyName == nameof(MainViewModel.LargeImage)) UpdateEmptyHint();
        };

        _priorityTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(220) };
        _priorityTimer.Tick += (_, _) => { _priorityTimer.Stop(); UpdateThumbPriorities(); };

        // 滚轮用 Preview 事件 + handledEventsToo 兜底注册：即使以后大图区里加了 ScrollViewer 之类
        // 会吞掉 MouseWheel 的子元素，缩放/平移也一定生效
        ImageArea.AddHandler(UIElement.PreviewMouseWheelEvent, new MouseWheelEventHandler(OnImageWheel), true);

        _progressTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        _progressTimer.Tick += (_, _) => UpdateProgress();
        _progressTimer.Start();

        Session.StatusMessage += (_, text) => Dispatcher.Invoke(() => _vm.StatusText = text);
        Session.ItemsReset += (_, _) => Dispatcher.Invoke(AfterItemsReset);
        Session.Queue.Progress += (_, p) => Dispatcher.Invoke(() =>
        {
            if (!string.IsNullOrEmpty(p.Message))
                _vm.ProgressText = p.Total > 0
                    ? $"{p.Message}  {p.Done * 100 / Math.Max(1, p.Total)}%"
                    : p.Message;
        });
        Session.Queue.Changed += (_, _) => Dispatcher.Invoke(() =>
        {
            bool busy = Session.Queue.IsBusy;
            Session.OnQueueActivity(busy);
            if (!busy && Session.Queue.CurrentTitle == null) _vm.ProgressText = "";
        });

        // 拖动窗口大小/多显示器 DPI 变化后重新适配
        DpiChanged += (_, _) => { if (_mode == ZoomMode.Fit) ApplyFit(); };
    }

    // —————————————— 打开 / 扫描 ——————————————

    public async Task<bool> OpenFolderAsync(string folderOrFile, string? selectPath = null)
    {
        var old = Session.Queue.IsBusy
            ? MessageBox.Show(this, "当前还有复制/移动任务在进行，打开新文件夹会切换会话。要继续吗？",
                "影·筛", MessageBoxButton.YesNo, MessageBoxImage.Warning)
            : MessageBoxResult.Yes;
        if (old != MessageBoxResult.Yes) return false;

        _imageCts?.Cancel();
        _vm.LargeImage = null;
        _vm.StatusText = "正在打开…";
        var sw = System.Diagnostics.Stopwatch.StartNew();
        bool ok = await Session.OpenFolderAsync(folderOrFile);
        sw.Stop();
        if (!ok) return false;

        _lastFolder = Session.FolderPath;
        Session.Settings.LastFolder = _lastFolder;
        Session.Settings.Save();

        var target = selectPath != null ? Session.SelectByPath(selectPath) : null;
        if (target == null && Session.Items.Count > 0) Session.SetCurrent(Session.Items[0]);
        if (Session.Items.Count == 0) _vm.StatusText = "这个文件夹里没有图片（只列第一层）";

        _vm.RaiseCounts();
        RefreshOutputUi();
        _vm.StatusText = $"{Path.GetFileName(Session.FolderPath)}：共 {Session.TotalCount} 张，已筛 {Session.MarkedCount} 张（枚举 {Session.LastScanMs:F0} ms）";
        AfterItemsReset();
        if (!SuppressDialogsForTest &&
            YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings).NeedsCustomSelection)
        {
            _ = Dispatcher.BeginInvoke(new Action(() =>
            {
                if (!SuppressDialogsForTest &&
                    YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings).NeedsCustomSelection)
                {
                    OutputDirDialog.Show(this, Session.FolderPath, Session.Settings,
                        "多机位模式已开启，但当前打开的文件夹没有上一级目录，请选择自定义成片存放位置。");
                    RefreshOutputUi();
                }
            }), DispatcherPriority.ApplicationIdle);
        }
        return true;
    }

    private void AfterItemsReset()
    {
        ThumbList.SelectedItem = _vm.Current;
        UpdateThumbPriorities();
        StartWarmupSweep();
        ScheduleTakenTimeFill();
        if (_mode == ZoomMode.Fit) ApplyFit();
        if (PlayheadModeToggle?.IsChecked == true && _vm.Current != null)
            _ = Dispatcher.BeginInvoke(new Action(() =>
            {
                if (_vm.Current != null) SyncNeedleToItem(_vm.Current);
            }), DispatcherPriority.Loaded);
    }

    /// <summary>如果用户按拍摄时间排序，先补一次拍摄时间（只 open 不解码，2000 张约 2~4 秒）。</summary>
    private async void ScheduleTakenTimeFill()
    {
        if (Session.SortMode != SortMode.TakenTime) return;
        try
        {
            _vm.StatusText = "正在读取拍摄时间…";
            await Session.EnsureTakenTimesAsync();
            _vm.StatusText = $"已按拍摄时间排序（共 {Session.TotalCount} 张）";
        }
        catch { }
    }

    /// <summary>
    /// 给当前项附近（±60 张）的缩略图排优先级。
    /// 注意：绝不在这里遍历全部几千张——那会在 UI 线程上做几千次入队，点击就卡住了；
    /// 全量预热由 StartWarmupSweep 在后台分批做。
    /// </summary>
    private void UpdateThumbPriorities()
    {
        var cur = _vm.Current;
        int n = Session.Items.Count;
        if (cur == null)
        {
            foreach (var item in Session.Items.Take(24)) Session.RequestThumb(item, DecodePriority.VisibleStrip);
            return;
        }
        int ci = cur.Index;
        int lo = Math.Max(0, ci - 60), hi = Math.Min(n - 1, ci + 60);
        for (int i = lo; i <= hi; i++)
        {
            var item = Session.Items[i];
            if (item.Thumb != null) continue;
            int d = Math.Abs(item.Index - ci);
            int prio = d <= 12 ? DecodePriority.VisibleStrip : DecodePriority.Prefetch;
            Session.RequestThumb(item, prio);
            if (item.Thumb == null) Session.Reprioritize(item, prio);
        }
    }

    /// <summary>
    /// 全量缩略图预热：后台线程分批（每批 100 张）排队，优先级最低，不打扰交互；
    /// 打开新文件夹/关窗时取消。
    /// </summary>
    private void StartWarmupSweep()
    {
        _warmupCts?.Cancel();
        _warmupCts = new CancellationTokenSource();
        var ct = _warmupCts.Token;
        var items = Session.Items.ToList();
        if (items.Count == 0) return;
        Task.Run(async () =>
        {
            for (int i = 0; i < items.Count; i += 100)
            {
                if (ct.IsCancellationRequested) return;
                foreach (var it in items.Skip(i).Take(100))
                {
                    if (ct.IsCancellationRequested) return;
                    Session.RequestThumb(it, DecodePriority.Warmup);
                }
                try { await Task.Delay(40, ct); } catch (TaskCanceledException) { return; }
            }
        }, ct);
    }

    private void UpdateProgress()
    {
        // 缩略图生成进度：可见区附近已就绪的张数
        int withThumb = 0;
        foreach (var item in Session.Items) if (item.Thumb != null) withThumb++;
        if (Session.TotalCount > 0 && withThumb < Session.TotalCount)
            _vm.ProgressText = $"正在生成缩略图 {withThumb}/{Session.TotalCount}";
        else if (!Session.Queue.IsBusy)
            _vm.ProgressText = "";
    }

    // —————————————— 当前项与大图 ——————————————

    private async void OnCurrentChanged()
    {
        ThumbList.SelectedItem = _vm.Current;
        // 帧针模式下：程序化选图（键盘/单击/打开定位）也把这张图带到帧针正下方。
        // 注意：帧针自身的滚动判定（_scrollDriven）不触发回滚，否则会跟用户拖动打架。
        if (_vm.Current != null && !_scrollDriven) SyncNeedleToItem(_vm.Current);
        _priorityTimer.Stop();
        _priorityTimer.Start();
        await LoadImageAsync();
    }

    private async Task LoadImageAsync()
    {
        var item = _vm.Current;
        _imageCts?.Cancel();
        _fullResCts?.Cancel();
        if (item == null) { _vm.LargeImage = null; return; }
        // 换图了：100% 全解缓存必须作废，否则下一张双击放大时会显示上一张的全解图
        if (_fullResFor != item.FullPath)
        {
            _vm.FullImage = null;
            _fullResFor = null;
        }
        var cts = new CancellationTokenSource();
        _imageCts = cts;
        var fullCts = new CancellationTokenSource();
        _fullResCts = fullCts;
        _vm.ImageLoading = true;
        LoadingHint.Visibility = Visibility.Visible;
        try
        {
            var preview = await Session.GetPreviewAsync(item, cts.Token);
            if (cts.IsCancellationRequested || !ReferenceEquals(_vm.Current, item)) return;
            if (preview != null)
            {
                _vm.LargeImage = preview;
                // 切图后回到适应窗口，避免上一张的缩放状态套到新图上
                ApplyFit();
                _ = Dispatcher.BeginInvoke(new Action(() => { if (_mode == ZoomMode.Fit) ApplyFit(); }),
                        DispatcherPriority.Loaded);
            }
            else
            {
                _vm.LargeImage = null;
                _vm.StatusText = $"无法解码：{item.Name}";
            }
            if (item.Metadata == null) { await FillMetadataAsync(item); _vm.RefreshInfo(); }
            else _vm.RefreshInfo();
            // 缩放百分比统一以原图全分辨率（考虑 EXIF 竖拍旋转后宽）为基准
            bool swapped = item.Metadata?.Orientation is 5 or 6 or 7 or 8;
            int? metaOrientedW = swapped ? item.Metadata?.PixelHeight : item.Metadata?.PixelWidth;
            _zoomRefW = metaOrientedW is > 0 ? metaOrientedW.Value : (_vm.LargeImage?.PixelWidth ?? 0);

            // 若首帧预览已达到原图分辨率（小图），直接视作原图就绪；否则默认停留在短边 ≤ 2160p 清晰预览，
            // 仅在用户执行放大操作（Alt+滚轮 / ↑ / +/- / Enter / 双击 / 100% 按钮）时再按需解码原像素全图。
            if (preview != null)
            {
                int srcMax = Math.Max(item.Metadata?.PixelWidth ?? 0, item.Metadata?.PixelHeight ?? 0);
                int prevMax = Math.Max(preview.PixelWidth, preview.PixelHeight);
                if (srcMax > 0 && prevMax >= srcMax)
                {
                    _vm.FullImage = preview;
                    _fullResFor = item.FullPath;
                }
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) { _vm.StatusText = "加载失败：" + ex.Message; }
        finally
        {
            if (ReferenceEquals(_imageCts, cts))
            {
                _vm.ImageLoading = false;
                LoadingHint.Visibility = Visibility.Collapsed;
                UpdateEmptyHint();
            }
        }
    }

    private async Task FillMetadataAsync(ImageItem item)
    {
        try
        {
            await Task.Run(() =>
            {
                var outcome = ImageDecoder.DecodePreview(item.FullPath, ImageDecoder.StripSize);
                if (outcome.Metadata != null) item.Metadata = outcome.Metadata;
            });
            _vm.StatusText = "";
        }
        catch { }
    }

    private void UpdateEmptyHint()
        => EmptyHint.Visibility = _vm.LargeImage == null && Session.TotalCount == 0 ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>
    /// 切到 100%/高清原图：后台全解（45MP 约 1~3 秒），期间界面照常可用。
    /// applyActual=true（双击 100%）会把缩放重置为像素 1:1；
    /// applyActual=false（放大过程中无缝换原图）只把画面换成原图细节——
    /// 预览图（如 1024px）换成原图（如 8256px）时，缩放按分辨率比例【缩小】、平移不变，
    /// 视觉完全一致（曾踩坑：写成乘以比例会让画面瞬间放大 8 倍且偏离中心）。
    /// onlyWhenZoomed=true 时仅在放大到一定程度后才换（避免缩得很小时白白解码）。
    /// </summary>
    private async Task EnsureFullResAsync(bool applyActual = true, bool onlyWhenZoomed = false,
        bool silent = false, CancellationToken ct = default)
    {
        var item = _vm.Current;
        if (item == null) return;
        // 只有"当前这张图"的全解缓存才有效（_fullResFor 记录它属于哪个文件）
        if (_vm.FullImage != null && _fullResFor == item.FullPath)
        {
            if (applyActual)
            {
                _vm.LargeImage = _vm.FullImage;
                ApplyActual();
            }
            return;
        }
        if (onlyWhenZoomed && _viewScale < 0.85) return;
        if (!silent) _vm.StatusText = "正在后台解码原图…";
        try
        {
            // 同图全解任务去重：后台静默升采样已在跑时，用户按 Enter/双击/滚轮放大直接复用同一个任务
            Task<BitmapSource?> task;
            if (_fullResTask != null && !_fullResTask.IsCompleted && _fullResTaskFor == item.FullPath)
            {
                task = _fullResTask;
            }
            else
            {
                var token = ct.CanBeCanceled ? ct : (_fullResCts?.Token ?? CancellationToken.None);
                task = Session.GetFullResAsync(item, token);
                _fullResTask = task;
                _fullResTaskFor = item.FullPath;
            }

            var full = await task;
            if (ct.IsCancellationRequested || !ReferenceEquals(_vm.Current, item)) return;
            if (full != null)
            {
                _vm.FullImage = full;
                _fullResFor = item.FullPath;
                bool isEmbeddedFallback = _zoomRefW > 0 && full.PixelWidth < _zoomRefW * 0.9;
                _zoomRefW = full.PixelWidth;
                var old = _vm.LargeImage;
                if (!applyActual && old != null && old.PixelWidth > 0)
                {
                    if (_mode == ZoomMode.Fit)
                    {
                        _vm.LargeImage = full;
                        ApplyFit();
                    }
                    else
                    {
                        // 缩放态无缝换高清：显示尺寸不变 → 缩放除以分辨率比例；平移（屏幕绝对坐标）不变
                        double ratio = (double)full.PixelWidth / old.PixelWidth;
                        if (ratio > 0) _viewScale /= ratio;
                        _vm.LargeImage = full;
                        _vm.ZoomText = Math.Abs(ZoomPct() - 100.0) < 0.5 ? "100%" : $"自由缩放 {ZoomPct():F0}%";
                        ApplyView();
                    }
                    if (!silent)
                        _vm.StatusText = isEmbeddedFallback
                            ? $"已显示内嵌高清预览（{full.PixelWidth}×{full.PixelHeight}，高效率 RAW 暂不支持开源全解）"
                            : $"已切换为原图细节（{full.PixelWidth}×{full.PixelHeight}）";
                }
                else
                {
                    _vm.LargeImage = full;
                    ApplyActual();
                    if (!silent)
                        _vm.StatusText = isEmbeddedFallback
                            ? $"已显示内嵌高清预览（{full.PixelWidth}×{full.PixelHeight}，高效率 RAW 暂不支持开源全解）"
                            : $"100% 原图已就绪（{full.PixelWidth}×{full.PixelHeight}）";
                }
            }
            else if (!silent) _vm.StatusText = "原图解码失败";
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) { if (!silent) _vm.StatusText = "原图解码失败：" + ex.Message; }
    }

    // —————————————— 缩放 / 平移 ——————————————

    private void ApplyFit()
    {
        var img = _vm.LargeImage;
        if (img == null) return;
        double availW = Math.Max(1, ImageArea.ActualWidth - 8);
        double availH = Math.Max(1, ImageArea.ActualHeight - 8);
        if (availW < 40 || availH < 40)
        {
            // 布局未完成时的兜底估算（右侧信息栏 270 + 缩略图条 200 + 工具栏/状态栏）
            availW = Math.Max(200, ActualWidth - 270 - 8);
            availH = Math.Max(200, ActualHeight - 200 - 90);
        }
        double scale = Math.Min(availW / Math.Max(1, img.PixelWidth), availH / Math.Max(1, img.PixelHeight));
        scale = Math.Min(scale, 1.0);
        _mode = ZoomMode.Fit;
        _viewScale = scale;
        _viewTx = (availW - img.PixelWidth * scale) / 2;
        _viewTy = (availH - img.PixelHeight * scale) / 2;
        _vm.ZoomText = "适应窗口";
        ApplyView();
    }

    private void ApplyActual()
    {
        var img = _vm.LargeImage;
        if (img == null) return;
        _mode = ZoomMode.Actual;
        _viewScale = 1.0;
        _viewTx = (ImageArea.ActualWidth - img.PixelWidth) / 2;
        _viewTy = (ImageArea.ActualHeight - img.PixelHeight) / 2;
        _vm.ZoomText = "100%";
        ApplyView();
    }

    /// <summary>
    /// 缩放百分比：统一以【原图全分辨率】为基准（跨"预览图↔原图"无缝换图连续）。
    /// </summary>
    private double ZoomPct()
    {
        var img = _vm.LargeImage;
        if (img == null) return 100.0;
        double refW = _zoomRefW > 0 ? _zoomRefW : img.PixelWidth;
        return refW > 0 ? _viewScale * img.PixelWidth / refW * 100.0 : _viewScale * 100.0;
    }

    private void ApplyFree()
    {
        if (_vm.LargeImage == null) return;
        _vm.ZoomText = $"自由缩放 {ZoomPct():F0}%";
        ApplyView();
    }

    /// <summary>
    /// 把"虚拟画布"（_viewScale/_viewTx/_viewTy 描述整张图在屏幕上的位置）落到 WPF 元素上。
    ///
    /// 关键点：WPF 对"一个 8000+ 像素的元素 + 负向平移"这条渲染路径会直接画出空白（实测
    /// 8191×5463 的位图平移 -1846px 时有效像素 0%），所以大图放大时不能把整图元素塞进窗口，
    /// 而是按当前视口裁一块（CroppedBitmap）来显示，并相应补偿平移量。
    /// </summary>
    private void ApplyView()
    {
        var src = _vm.LargeImage;
        if (src == null) return;
        double s = _viewScale;
        ImgScale.ScaleX = s;
        ImgScale.ScaleY = s;

        double dispW = src.PixelWidth * s;
        double dispH = src.PixelHeight * s;
        // 显示尺寸不大时直接用整张图（截图/小图/缩放到很小的情况）
        if (dispW <= MaxDirectDisplayPixels && dispH <= MaxDirectDisplayPixels)
        {
            if (!ReferenceEquals(MainImage.Source, src)) MainImage.Source = src;
            // 关键：显式给元素尺寸（Stretch=Fill + 宽高=位图像素），否则父容器会把元素限制成视口大小，
            // Stretch=None/受限尺寸下只会画出源图左上角一块，平移就"看不到图"。
            MainImage.Width = src.PixelWidth;
            MainImage.Height = src.PixelHeight;
            _cropRect = Int32Rect.Empty;
            ImgTranslate.X = _viewTx;
            ImgTranslate.Y = _viewTy;
            return;
        }

        // 视口在图像像素坐标里的范围（外扩一圈，减少拖动时反复裁剪）
        double viewW = Math.Max(1, ImageArea.ActualWidth);
        double viewH = Math.Max(1, ImageArea.ActualHeight);
        double ix = -_viewTx / s;
        double iy = -_viewTy / s;
        const int margin = 400;
        int cx = (int)Math.Clamp(Math.Floor(ix) - margin, 0, Math.Max(0, src.PixelWidth - 1));
        int cy = (int)Math.Clamp(Math.Floor(iy) - margin, 0, Math.Max(0, src.PixelHeight - 1));
        int right = (int)Math.Clamp(Math.Ceiling(ix + viewW / s) + margin, cx + 1, src.PixelWidth);
        int bottom = (int)Math.Clamp(Math.Ceiling(iy + viewH / s) + margin, cy + 1, src.PixelHeight);
        int cw = Math.Max(1, right - cx);
        int ch = Math.Max(1, bottom - cy);
        var rect = new Int32Rect(cx, cy, cw, ch);
        if (rect != _cropRect || MainImage.Source == null)
        {
            try
            {
                var crop = new CroppedBitmap(src, rect);
                crop.Freeze();
                MainImage.Source = crop;
                _cropRect = rect;
            }
            catch (Exception ex)
            {
                YingShai.Core.Util.AppLog.Error("视口裁剪失败，退回整图显示", ex);
                MainImage.Source = src;
                _cropRect = Int32Rect.Empty;
                ImgTranslate.X = _viewTx;
                ImgTranslate.Y = _viewTy;
                return;
            }
        }
        // 裁剪图的左上角在屏幕上的位置 = 整图平移 + 裁剪原点×缩放
        MainImage.Width = cw;
        MainImage.Height = ch;
        ImgTranslate.X = _viewTx + cx * s;
        ImgTranslate.Y = _viewTy + cy * s;
    }

    private void ZoomAt(Point mouse, double factor)
    {
        var img = _vm.LargeImage;
        if (img == null) return;
        double oldScale = _viewScale;
        double newScale = Math.Clamp(oldScale * factor, 0.02, 12.0);
        if (Math.Abs(newScale - oldScale) < 1e-6) return;
        // 以鼠标位置为中心缩放
        double imgX = (mouse.X - _viewTx) / oldScale;
        double imgY = (mouse.Y - _viewTy) / oldScale;
        _mode = ZoomMode.Free;
        _viewScale = newScale;
        _viewTx = mouse.X - imgX * newScale;
        _viewTy = mouse.Y - imgY * newScale;
        _vm.ZoomText = Math.Abs(ZoomPct() - 100.0) < 0.5 ? "100%" : $"自由缩放 {ZoomPct():F0}%";
        ApplyView();

        // 仅在用户执行放大操作时才按需后台解码原像素全图（无缝替换，零跳动）
        var cur = _vm.Current;
        if (cur != null && _fullResFor != cur.FullPath && factor > 1.0)
            _ = EnsureFullResAsync(applyActual: false, onlyWhenZoomed: false, silent: false);
    }

    private void OnImageWheel(object sender, MouseWheelEventArgs e)
    {
        bool alt = (Keyboard.Modifiers & ModifierKeys.Alt) != 0;
        bool ctrl = (Keyboard.Modifiers & ModifierKeys.Control) != 0;
        ApplyWheel(e.GetPosition(ImageArea), e.Delta, alt, ctrl);
        e.Handled = true;
    }

    /// <summary>
    /// 滚轮规则（Photoshop 手感）：Alt 缩放、Ctrl 左右平移、无修饰上下平移。
    /// 抽成独立方法，验收脚本可以直接用确定的参数调它（注入真实滚轮在无桌面环境下不可靠）。
    /// </summary>
    public void ApplyWheel(Point pos, int delta, bool alt, bool ctrl)
    {
        int notches = delta / 120;
        if (notches == 0) notches = Math.Sign(delta);
        const double panStep = 90;
        if (alt)
        {
            ZoomAt(pos, Math.Pow(1.15, notches));
        }
        else if (ctrl)
        {
            PanBy(notches * panStep, 0);
        }
        else
        {
            PanBy(0, notches * panStep);
        }
    }

    /// <summary>平移画布；在「适应窗口」状态下平移会切到自由模式（避免下一帧被重新适配覆盖）。</summary>
    private void PanBy(double dx, double dy)
    {
        if (_vm.LargeImage == null) return;
        if (_mode == ZoomMode.Fit) _mode = ZoomMode.Free;   // 100% 下平移仍然是 100%，不要切走
        _viewTx += dx;
        _viewTy += dy;
        _vm.ZoomText = Math.Abs(ZoomPct() - 100.0) < 0.5 ? "100%" : $"自由缩放 {ZoomPct():F0}%";
        ApplyView();
        _vm.StatusText = $"滚轮：上下平移 · Ctrl+滚轮：左右平移 · Alt+滚轮：缩放（{ZoomPct():F0}%）";
    }

    private void OnImageMouseDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ClickCount == 2)
        {
            // 双击大图 = 在「适应窗口」和「100%（像素 1:1）」之间切换（不做标记，防误触）
            e.Handled = true;
            _ = ToggleZoomAsync(e.GetPosition(ImageArea));
            return;
        }
        // 注意：这里先不 CaptureMouse——只有真的开始拖动才捕获。
        // 否则一旦捕获没释放（例如按下后窗口失焦），缩略图条的点击和滚轮会被大图区整个吞掉。
        _panArmed = true;
        _panStart = e.GetPosition(ImageArea);
        _panOrigin = new Vector(_viewTx, _viewTy);
    }

    private void OnImageMouseMove(object sender, MouseEventArgs e)
    {
        if (_panArmed && !_panning && e.LeftButton == MouseButtonState.Pressed)
        {
            var p0 = e.GetPosition(ImageArea);
            if (Math.Abs(p0.X - _panStart.X) + Math.Abs(p0.Y - _panStart.Y) > 3)
            {
                _panning = true;
                ImageArea.CaptureMouse();
                ImageArea.Cursor = Cursors.SizeAll;
            }
        }
        if (!_panning) return;
        var p = e.GetPosition(ImageArea);
        _viewTx = _panOrigin.X + (p.X - _panStart.X);
        _viewTy = _panOrigin.Y + (p.Y - _panStart.Y);
        if (_mode == ZoomMode.Fit) _mode = ZoomMode.Free;
        ApplyView();
    }

    private void OnImageMouseUp(object sender, MouseButtonEventArgs e)
    {
        _panArmed = false;
        if (!_panning) return;
        _panning = false;
        ImageArea.ReleaseMouseCapture();
        ImageArea.Cursor = Cursors.Arrow;
    }

    /// <summary>捕获丢失（窗口失焦等）时复位拖动状态，避免卡在"一直拖动"。</summary>
    private void OnImageLostCapture(object sender, MouseEventArgs e)
    {
        _panning = false;
        _panArmed = false;
        ImageArea.Cursor = Cursors.Arrow;
    }

    private void OnImageAreaSizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (_mode == ZoomMode.Fit) ApplyFit();
        else ApplyView();   // 视口大小变了，裁剪范围也要跟着变
    }

    private void OnZoomFit(object sender, RoutedEventArgs e) => ApplyFit();

    /// <summary>「快捷键」按钮：打开快捷键说明窗口。</summary>
    private void OnShowShortcuts(object sender, RoutedEventArgs e) => ShortcutsWindow.Show(this);

    /// <summary>
    /// 双击切换：100%（像素 1:1，必要时后台全解原图）↔ 适应窗口。
    /// 放大时以双击点为锚，让光标下那块内容留在光标位置。
    /// </summary>
    private async Task ToggleZoomAsync(Point anchor)
    {
        if (_vm.LargeImage == null) return;
        if (_mode == ZoomMode.Actual)
        {
            ApplyFit();
            return;
        }

        // 记录双击点落在图的哪个相对位置（0~1），用于放大后把该点锚回鼠标处
        var item = _vm.Current;
        var cur = _vm.LargeImage;
        double shownW = cur.PixelWidth * _viewScale;
        double shownH = cur.PixelHeight * _viewScale;
        double fracX = shownW > 0 ? Math.Clamp((anchor.X - _viewTx) / shownW, 0, 1) : 0.5;
        double fracY = shownH > 0 ? Math.Clamp((anchor.Y - _viewTy) / shownH, 0, 1) : 0.5;

        if (_vm.FullImage == null || item == null || _fullResFor != item.FullPath) await EnsureFullResAsync();
        var full = _vm.FullImage;
        // 兜底：全解失败，或者这份缓存属于别的文件（曾经踩过：换图后沿用上一张的全解图），都退回适应窗口
        if (full == null || item == null || _fullResFor != item.FullPath) { ApplyFit(); return; }

        _vm.LargeImage = full;
        _mode = ZoomMode.Actual;
        _viewScale = 1.0;
        _viewTx = anchor.X - fracX * full.PixelWidth;
        _viewTy = anchor.Y - fracY * full.PixelHeight;
        _vm.ZoomText = "100%";
        _vm.StatusText = $"100% 像素 1:1（{full.PixelWidth}×{full.PixelHeight}），再双击回到适应窗口";
        ApplyView();
    }

    private async void OnZoomActual(object sender, RoutedEventArgs e)
    {
        await EnsureFullResAsync();
        if (_vm.LargeImage != null) ApplyActual();
    }

    // —————————————— 标记 / 撤销 ——————————————

    private async void MarkOrUnmarkCurrent()
    {
        var item = _vm.Current;
        if (item == null) return;
        if (item.State is MarkState.Queued or MarkState.Working) return;

        bool wasMarked = item.State == MarkState.Marked;
        if (wasMarked && item.Locked)
        {
            // 受保护的图：不允许取消筛选（防止误删副本）
            _vm.StatusText = "该图已被保护锁定 —— 按 S 解锁后再取消筛选";
            return;
        }
        YingShai.Core.OutputDirResolution resolved = default;
        if (!wasMarked)
        {
            resolved = YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings);
            if (resolved.NeedsCustomSelection)
            {
                if (!SuppressDialogsForTest)
                {
                    OutputDirDialog.Show(this, Session.FolderPath, Session.Settings,
                        "当前照片目录没有上一级目录，请先选择自定义成片存放位置。");
                    RefreshOutputUi();
                    resolved = YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings);
                }
                if (resolved.NeedsCustomSelection)
                {
                    _vm.StatusText = "未设置成片存放位置，已取消标记";
                    return;
                }
            }
            if (resolved.IsSameAsSource)
            {
                if (!SuppressDialogsForTest)
                {
                    OutputDirDialog.Show(this, Session.FolderPath, Session.Settings,
                        "当前自定义成片存放位置与所打开的照片目录相同，请重新选择其他目录或点击「恢复默认」。");
                    RefreshOutputUi();
                    resolved = YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings);
                }
                if (resolved.IsSameAsSource)
                {
                    _vm.StatusText = "自定义存放位置不能与当前照片目录相同，已取消标记";
                    return;
                }
            }
        }
        var result = await Session.ToggleMarkAsync(item);
        item.ApplyMarkVisual();
        _vm.RaiseCounts();
        if (!result.Ok)
        {
            _vm.StatusText = $"{(wasMarked ? "取消筛选" : "移入筛选")}失败：{result.Error}";
            if (!string.IsNullOrEmpty(result.Error) && result.Error != "已取消")
                MessageBox.Show(this, result.Error, "影·筛", MessageBoxButton.OK, MessageBoxImage.Warning);
            return;
        }

        if (result.Warning != null) _vm.StatusText = result.Warning;
        else if (wasMarked) _vm.StatusText = $"已取消筛选：{item.Name}";
        else if (resolved.Kind == YingShai.Core.OutputDirKind.DefaultSubfolder)
            _vm.StatusText = $"已移入筛选：{item.Name}";
        else
            _vm.StatusText = $"已移入「{resolved.OutputPath}」：{item.Name}";
        // 标记后停留在当前图上（用户可确认绿勾），用 → / 单击继续看下一张
    }

    private async void OnUndo(object sender, RoutedEventArgs e)
    {
        var r = await Session.Marks.UndoAsync();
        _vm.RaiseCounts();
        _vm.StatusText = r.Ok ? "已撤销上一步" : $"撤销失败：{r.Error}";
        if (!r.Ok && r.Error != "已取消" && r.Error != "没有可撤销的操作")
            MessageBox.Show(this, r.Error ?? "", "影·筛", MessageBoxButton.OK, MessageBoxImage.Warning);
    }

    /// <summary>
    /// 单击缩略图 = 立即在上方查看这张图。
    /// 不依赖 SelectedItem 的 TwoWay 绑定，直接处理 SelectionChanged，保证单击一定切换大图。
    /// </summary>
    private void OnThumbSelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (e.AddedItems.Count == 0) return;
        if (e.AddedItems[0] is ImageItem item && !ReferenceEquals(Session.Current, item))
        {
            Session.SetCurrent(item);
            YingShai.Core.Util.AppLog.Info($"单击缩略图：{item.Name}（SelectionChanged）");
        }
    }

    // —————————————— 帧针模式（剪辑软件式滚动选图） ——————————————

    private bool _needleAnchored = true;    // 帧针是否停在中线（true=判定生效；false=针画在当前图上，滚动即恢复）

    private void OnPlayheadModeChecked(object sender, RoutedEventArgs e) => SetPlayheadMode(true);
    private void OnPlayheadModeUnchecked(object sender, RoutedEventArgs e) => SetPlayheadMode(false);

    // —————————————— 多机位模式 / 自定义成片存放位置 ——————————————

    private void RefreshOutputUi()
    {
        _vm.RefreshOutputLocation();
        if (CustomOutputButton == null) return;
        string key = _vm.HasCustomOutputDir ? "AccentBorderBrush" : "ControlBorderBrush";
        if (TryFindResource(key) is Brush b) CustomOutputButton.BorderBrush = b;
    }

    private void OnMultiCamModeChecked(object sender, RoutedEventArgs e)
    {
        if (!_playheadUIReady || _updatingMultiCamToggle) return;
        Session.Settings.MultiCamMode = true;
        Session.Settings.Save();

        var resolved = YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings);
        if (resolved.Kind == YingShai.Core.OutputDirKind.Custom)
        {
            RefreshOutputUi();
            _vm.StatusText = $"已开启多机位模式（当前已设自定义位置「{resolved.OutputPath}」，将优先存入自定义目录）";
            return;
        }
        if (resolved.NeedsCustomSelection)
        {
            if (!SuppressDialogsForTest)
            {
                OutputDirDialog.Show(this, Session.FolderPath, Session.Settings,
                    "当前照片目录没有上一级目录，请选择自定义成片存放位置。");
            }
            resolved = YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings);
            if (resolved.NeedsCustomSelection)
            {
                _updatingMultiCamToggle = true;
                try { MultiCamModeToggle.IsChecked = false; }
                finally { _updatingMultiCamToggle = false; }
                Session.Settings.MultiCamMode = false;
                Session.Settings.Save();
                RefreshOutputUi();
                _vm.StatusText = "当前目录无上一级目录且未指定自定义位置，已保持关闭多机位模式";
                return;
            }
            RefreshOutputUi();
            _vm.StatusText = $"已开启多机位模式并设置自定义位置：{resolved.OutputPath}";
            return;
        }

        RefreshOutputUi();
        _vm.StatusText = resolved.OutputPath != null
            ? $"已开启多机位模式：成片将存入 {resolved.OutputPath}"
            : "已开启多机位模式：成片将存入照片所在文件夹上一级目录的「筛选」文件夹";
    }

    private void OnMultiCamModeUnchecked(object sender, RoutedEventArgs e)
    {
        if (!_playheadUIReady || _updatingMultiCamToggle) return;
        Session.Settings.MultiCamMode = false;
        Session.Settings.Save();
        RefreshOutputUi();

        var resolved = YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings);
        if (resolved.Kind == YingShai.Core.OutputDirKind.Custom)
            _vm.StatusText = $"已关闭多机位模式（当前仍使用自定义位置：{resolved.OutputPath}）";
        else
            _vm.StatusText = resolved.OutputPath != null
                ? $"已关闭多机位模式：成片将存入 {resolved.OutputPath}"
                : "已关闭多机位模式：成片将存入照片目录「筛选」文件夹";
    }

    private void OnChooseCustomOutputDir(object sender, RoutedEventArgs e)
    {
        bool changed = OutputDirDialog.Show(this, Session.FolderPath, Session.Settings);
        RefreshOutputUi();
        if (!changed) return;

        var resolved = YingShai.Core.AppPaths.ResolveOutputDir(Session.FolderPath, Session.Settings);
        if (resolved.Kind == YingShai.Core.OutputDirKind.Custom)
            _vm.StatusText = $"已设置自定义成片存放位置：{resolved.OutputPath}";
        else if (resolved.Kind == YingShai.Core.OutputDirKind.MultiCamParent)
            _vm.StatusText = resolved.OutputPath != null
                ? $"已恢复多机位模式默认位置：{resolved.OutputPath}"
                : "已清除自定义位置，当前为多机位模式";
        else if (resolved.NeedsCustomSelection)
            _vm.StatusText = "已清除自定义位置（当前目录无上一级目录，筛选时将提示选择）";
        else
            _vm.StatusText = resolved.OutputPath != null
                ? $"已恢复默认成片存放位置：{resolved.OutputPath}"
                : "已恢复默认成片存放位置（照片目录\\筛选）";
    }

    private void SetNeedleVisual(double xInViewport)
    {
        if (PlayheadTranslate == null)
        {
            // 兜底：XAML 里的变换未就绪时直接赋一个
            PlayheadTranslate = new TranslateTransform();
            PlayheadHost.RenderTransform = PlayheadTranslate;
        }
        PlayheadTranslate.X = Math.Clamp(xInViewport, 1, Math.Max(1, ThumbList.ActualWidth - 1));
        PlayheadHost.Visibility = Visibility.Visible;
    }

    private void SetPlayheadMode(bool on)
    {
        if (!_playheadUIReady || PlayheadHost == null) return;
        PlayheadHost.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        if (Session.Settings.PlayheadMode != on)
        {
            Session.Settings.PlayheadMode = on;
            Session.Settings.Save();
        }
        if (_thumbScroll == null) _thumbScroll = FindScrollViewer(ThumbList);
        if (_thumbScroll == null) return;
        _thumbScroll.ScrollChanged -= OnThumbScrollChanged;
        if (on)
        {
            _needleAnchored = true;
            double vp = _thumbScroll.ViewportWidth > 10 ? _thumbScroll.ViewportWidth : ThumbList.ActualWidth;
            SetNeedleVisual(vp / 2);
            _thumbScroll.ScrollChanged += OnThumbScrollChanged;
            if (_vm.Current != null) SyncNeedleToItem(_vm.Current);
            else UpdatePlayhead();
        }
    }

    private void OnThumbScrollChanged(object sender, ScrollChangedEventArgs e)
    {
        if (e.HorizontalChange == 0 && e.ViewportWidthChange == 0) return;
        // 注意：ScrollToHorizontalOffset 是延迟生效的，程序化滚动期间（_needleSync）完全忽略，
        // 避免延迟到达的 ScrollChanged 误判为用户滚动或触发 UpdatePlayhead 把当前图拽走。
        if (_needleSync) return;
        if (!_needleAnchored)
        {
            // 帧针此前"贴在当前图上"：用户一滚动，针回到中线，恢复判定
            _needleAnchored = true;
            var sv = _thumbScroll ??= FindScrollViewer(ThumbList);
            double vp = sv != null && sv.ViewportWidth > 10 ? sv.ViewportWidth : ThumbList.ActualWidth;
            SetNeedleVisual(vp / 2);
        }
        UpdatePlayhead();
    }

    /// <summary>帧针判定（仅当帧针在中线上时生效）：中线落在哪张缩略图范围内，当前项就是哪张。</summary>
    private void UpdatePlayhead()
    {
        if (PlayheadModeToggle?.IsChecked != true || _needleSync || !_needleAnchored) return;
        int n = Session.Items.Count;
        if (n == 0) return;

        var sv = _thumbScroll ??= FindScrollViewer(ThumbList);
        if (sv == null) return;
        double vp = sv.ViewportWidth > 10 ? sv.ViewportWidth : ThumbList.ActualWidth;
        // 优先按已实例化缩略图容器的真实视觉坐标命中中线（不受 VirtualizingStackPanel 估算平均宽度滞后影响）
        ImageItem? item = FindRealizedItemAtX(vp / 2);
        if (item == null)
        {
            double w = ThumbItemWidth();
            if (w <= 10) return;
            double center = sv.HorizontalOffset + vp / 2;
            int idx = Math.Clamp((int)Math.Floor(center / w), 0, n - 1);
            item = Session.Items[idx];
        }
        if (!ReferenceEquals(Session.Current, item))
        {
            // 这个选图是"滚动带动"的：回调里不要再把列表滚回去（会跟用户拖动打架）
            _scrollDriven = true;
            try { Session.SetCurrent(item); }
            finally { _scrollDriven = false; }
        }
    }

    /// <summary>在当前视口已实例化的少量容器中（约 8~15 个）查找视觉上位于 xInThumbList 处的图片。</summary>
    private ImageItem? FindRealizedItemAtX(double xInThumbList)
    {
        var panel = FindItemsPanel(ThumbList);
        if (panel == null) return null;
        ImageItem? nearest = null;
        double bestDist = double.MaxValue;
        int count = VisualTreeHelper.GetChildrenCount(panel);
        for (int i = 0; i < count; i++)
        {
            if (VisualTreeHelper.GetChild(panel, i) is not ListBoxItem lbi || lbi.ActualWidth <= 10) continue;
            if (lbi.DataContext is not ImageItem it) continue;
            try
            {
                var p = lbi.TransformToAncestor(ThumbList).Transform(new Point(0, 0));
                double left = p.X, right = p.X + lbi.ActualWidth;
                if (xInThumbList >= left && xInThumbList <= right) return it;
                double dist = Math.Abs((left + right) / 2 - xInThumbList);
                if (dist < bestDist) { bestDist = dist; nearest = it; }
            }
            catch { }
        }
        return nearest;
    }

    private static Panel? FindItemsPanel(DependencyObject root)
    {
        int n = VisualTreeHelper.GetChildrenCount(root);
        for (int i = 0; i < n; i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is Panel p && p.IsItemsHost) return p;
            var found = FindItemsPanel(child);
            if (found != null) return found;
        }
        return null;
    }

    private double? GetRealizedItemCenterX(ImageItem item)
    {
        if (ThumbList.ItemContainerGenerator.ContainerFromItem(item) is not ListBoxItem lbi || lbi.ActualWidth <= 10)
            return null;
        try
        {
            return lbi.TransformToAncestor(ThumbList).Transform(new Point(lbi.ActualWidth / 2, 0)).X;
        }
        catch { return null; }
    }

    /// <summary>
    /// 获取当前缩略图条目的真实像素宽度。
    /// 绝不限于前 40 项（虚拟化滚过第 40 张后前 40 项容器已回收为 null，若回退到 168 会导致帧针严重错位）。
    /// </summary>
    private double ThumbItemWidth()
    {
        // 1) 优先取当前项的已实例化容器（O(1)，任意索引都有效）
        if (_vm.Current != null &&
            ThumbList.ItemContainerGenerator.ContainerFromItem(_vm.Current) is ListBoxItem curBox &&
            curBox.ActualWidth > 10)
            return curBox.ActualWidth;

        // 2) 再查当前可视面板里任意一个已实例化容器
        var panel = FindItemsPanel(ThumbList);
        if (panel != null)
        {
            int count = VisualTreeHelper.GetChildrenCount(panel);
            for (int i = 0; i < count; i++)
                if (VisualTreeHelper.GetChild(panel, i) is ListBoxItem c && c.ActualWidth > 10)
                    return c.ActualWidth;
        }

        // 3) 兜底与 ThumbSizeConverter 保持完全一致的整像素公式
        double est = ThumbList.ActualHeight > 20
            ? ThumbSizeConverter.ComputeWidth(ThumbList.ActualHeight)
            : ThumbItemWidthDefault;
        return est > 10 ? est : ThumbItemWidthDefault;
    }

    /// <summary>
    /// 帧针模式下：把指定图片带到帧针。
    /// 优先用该项已实例化容器的真实视觉坐标计算精确滚动量（不受虚拟化估算宽度滞后影响）；
    /// 若跨屏大跳尚未实例化，先滚到估算位置并在布局完成后做一次精确对齐。
    /// 在起点/终点无法居中时，把帧针画到该图片所在位置并暂停判定，用户一滚动即恢复中线判定。
    /// </summary>
    private void SyncNeedleToItem(ImageItem item, bool allowRefine = true)
    {
        if (PlayheadModeToggle?.IsChecked != true || item == null) return;
        // 重入防护：本方法内的 SetCurrent 会同步回调 OnCurrentChanged → 又进来一层
        if (_inNeedleSync) return;
        _inNeedleSync = true;
        try
        {
            var sv = _thumbScroll ??= FindScrollViewer(ThumbList);
            if (sv == null) return;
            int idx = Session.Items.IndexOf(item);
            if (idx < 0) return;
            double vp = sv.ViewportWidth > 10 ? sv.ViewportWidth : ThumbList.ActualWidth;
            double w = ThumbItemWidth();
            ArmNeedleSyncGuard();

            var realizedCenter = GetRealizedItemCenterX(item);
            if (realizedCenter.HasValue)
            {
                double maxOffset = Math.Max(0, sv.ExtentWidth - vp);
                double desired = sv.HorizontalOffset + (realizedCenter.Value - vp / 2);
                if (desired >= 0 && desired <= maxOffset)
                {
                    _needleAnchored = true;
                    SetNeedleVisual(vp / 2);
                    if (Math.Abs(desired - sv.HorizontalOffset) > 0.5)
                        sv.ScrollToHorizontalOffset(desired);
                }
                else
                {
                    double clamped = Math.Clamp(desired, 0, maxOffset);
                    if (Math.Abs(clamped - sv.HorizontalOffset) > 0.5)
                        sv.ScrollToHorizontalOffset(clamped);
                    _needleAnchored = false;
                    double finalX = realizedCenter.Value - (clamped - sv.HorizontalOffset);
                    SetNeedleVisual(finalX);
                    YingShai.Core.Util.AppLog.Info($"帧针贴到当前图：{item.Name}（offset={clamped:F0}/{maxOffset:F0}，针位={finalX:F0}）");
                }
            }
            else
            {
                // 跨屏大跳（如 End / Home / 跳数百张）：容器尚未实例化，先按公式粗定位，再于布局就绪后精确居中
                double itemCenter = idx * w + w / 2;
                double totalExtent = Math.Max(sv.ExtentWidth, Session.Items.Count * w);
                double maxOffset = Math.Max(0, totalExtent - vp);
                double desired = itemCenter - vp / 2;
                if (desired >= 0 && desired <= maxOffset)
                {
                    _needleAnchored = true;
                    SetNeedleVisual(vp / 2);
                    sv.ScrollToHorizontalOffset(desired);
                }
                else
                {
                    double clamped = Math.Clamp(desired, 0, maxOffset);
                    sv.ScrollToHorizontalOffset(clamped);
                    _needleAnchored = false;
                    SetNeedleVisual(itemCenter - clamped);
                }
                if (allowRefine)
                {
                    var captured = item;
                    _ = Dispatcher.BeginInvoke(new Action(() =>
                    {
                        if (ReferenceEquals(_vm.Current, captured) && PlayheadModeToggle?.IsChecked == true)
                            SyncNeedleToItem(captured, allowRefine: false);
                    }), DispatcherPriority.Loaded);
                }
            }

            // 帧针判定会随之把当前项带过来；若被边界夹住判定暂停，这里直接把当前项切过去
            if (!ReferenceEquals(Session.Current, item))
                Session.SetCurrent(item);
        }
        finally { _inNeedleSync = false; }
    }

    private void ArmNeedleSyncGuard()
    {
        _needleSync = true;
        if (_needleSyncTimer == null)
        {
            _needleSyncTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(320) };
            _needleSyncTimer.Tick += (_, _) =>
            {
                _needleSyncTimer.Stop();
                _needleSync = false;
            };
        }
        _needleSyncTimer.Stop();
        _needleSyncTimer.Start();
    }

    /// <summary>验收：开关帧针模式（设置 IsChecked 触发真实 Checked/Unchecked 事件链）。</summary>
    public void SetPlayheadForTest(bool on) { PlayheadModeToggle.IsChecked = on; }
    /// <summary>验收：帧针是否可见。</summary>
    public bool PlayheadVisibleForTest() => _playheadUIReady && PlayheadHost.Visibility == Visibility.Visible;
    /// <summary>验收：把指定图片滚到帧针下（与鼠标拖动滚动条等效）。</summary>
    public void CenterThumbForTest(ImageItem item) => SyncNeedleToItem(item);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    private const uint WM_IME_CONTROL = 0x0283;
    private static readonly IntPtr IMC_SETCONVERSIONMODE = (IntPtr)0x0002;

    /// <summary>
    /// 启动时把本窗口输入法切到英文（字母/数字半角模式，IME_CMODE_ALPHANUMERIC）。
    /// 已是英文时无副作用；仅影响本程序窗口，不改系统全局输入法。
    /// </summary>
    private void SetImeEnglish()
    {
        try
        {
            var hwnd = new System.Windows.Interop.WindowInteropHelper(this).Handle;
            if (hwnd == IntPtr.Zero) return;
            PostMessage(hwnd, WM_IME_CONTROL, IMC_SETCONVERSIONMODE, IntPtr.Zero);
        }
        catch { }
    }

    /// <summary>验收：模拟按下指定按键（走真实按键路由；无输入源时直接调用处理器兜底）。</summary>
    public void PressKeyForTest(Key key)
    {
        var source = PresentationSource.FromDependencyObject(this);
        if (source == null)
        {
            // 无输入源（离屏渲染）：按语义兜底
            switch (key)
            {
                case Key.Space: MarkOrUnmarkCurrent(); break;
                case Key.S: ToggleProtect(); break;
                case Key.Enter: _ = GoToActualAsync(); break;
                case Key.Z: ApplyFit(); break;
                case Key.Up: ZoomStep(1.10); break;
                case Key.Down: ZoomStep(1 / 1.10); break;
                case Key.D0: case Key.NumPad0: SetStarsCurrent(0); break;
                case Key.D1: SetStarsCurrent(1); break;
                case Key.D2: SetStarsCurrent(2); break;
                case Key.D3: SetStarsCurrent(3); break;
                case Key.D4: SetStarsCurrent(4); break;
                case Key.D5: SetStarsCurrent(5); break;
            }
            return;
        }
        var args = new KeyEventArgs(Keyboard.PrimaryDevice, source, 0, key)
        {
            RoutedEvent = UIElement.PreviewKeyDownEvent
        };
        RaiseEvent(args);
    }

    /// <summary>验收：模拟按下空格键（走真实按键路由）。</summary>
    public void PressSpaceForTest() => PressKeyForTest(Key.Space);

    /// <summary>验收：模拟 Ctrl+方向键（平移）。</summary>
    public void PressCtrlArrowForTest(Key key) => HandleKey(key, ctrl: true);


    /// <summary>
    /// 兜底：鼠标按下就先定位到被点中的缩略图，不依赖 ListBox 的选中机制
    /// （个别情况下（容器回收/焦点设置）选中事件可能不触发，这里直接看命中元素）。
    /// </summary>
    private void OnThumbPreviewMouseDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ChangedButton != MouseButton.Left) return;
        var item = ResolveThumbItem(e.OriginalSource as DependencyObject);
        if (item == null)
        {
            YingShai.Core.Util.AppLog.Info("缩略图点击：未命中条目（可能点在滚动条/空白）");
            return;
        }
        if (ReferenceEquals(Session.Current, item)) return;
        Session.SetCurrent(item);
        YingShai.Core.Util.AppLog.Info($"单击缩略图：{item.Name}（PreviewMouseDown 兜底）");
    }

    private static ImageItem? ResolveThumbItem(DependencyObject? d)
    {
        while (d != null)
        {
            if (d is ListBoxItem lbi && lbi.DataContext is ImageItem it) return it;
            d = VisualTreeHelper.GetParent(d);
        }
        return null;
    }

    private void OnThumbDoubleClick(object sender, MouseButtonEventArgs e)
    {
        // 双击缩略图 = 标记/取消标记（双击大图才是适应窗口）
        if (e.OriginalSource is DependencyObject d && FindAncestor<ListBoxItem>(d) is ListBoxItem lbi
            && lbi.DataContext is ImageItem item)
        {
            Session.SetCurrent(item);
            _vm.Current = item;
            MarkOrUnmarkCurrent();
            e.Handled = true;
        }
    }

    private static T? FindAncestor<T>(DependencyObject? d) where T : DependencyObject
    {
        while (d != null && d is not T) d = VisualTreeHelper.GetParent(d);
        return d as T;
    }

    private void OnMenuMark(object sender, RoutedEventArgs e)
    {
        if (ResolveMenuTarget(sender) is ImageItem item)
        {
            Session.SetCurrent(item);
            _vm.Current = item;
            if (item.State != MarkState.Marked) MarkOrUnmarkCurrent();
        }
    }

    private void OnMenuUnmark(object sender, RoutedEventArgs e)
    {
        if (ResolveMenuTarget(sender) is ImageItem item)
        {
            Session.SetCurrent(item);
            _vm.Current = item;
            if (item.State == MarkState.Marked) MarkOrUnmarkCurrent();
        }
    }

    private void OnMenuReveal(object sender, RoutedEventArgs e)
    {
        if (ResolveMenuTarget(sender) is ImageItem item) FileOps.RevealInExplorer(item.FullPath);
    }

    private static ImageItem? ResolveMenuTarget(object sender)
    {
        if (sender is MenuItem mi && mi.Parent is ItemsControl ic && ic is ContextMenu)
        {
            var cm = (ContextMenu)ic;
            return (cm.PlacementTarget as FrameworkElement)?.DataContext as ImageItem;
        }
        return null;
    }

    // —————————————— 工具栏 / 快捷键 / 拖放 ——————————————

    private async void OnOpenFolder(object sender, RoutedEventArgs e)
    {
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "选择图片文件夹", Multiselect = false };
        if (Directory.Exists(Session.Settings.LastFolder ?? "")) dlg.InitialDirectory = Session.Settings.LastFolder;
        if (dlg.ShowDialog(this) == true) await OpenFolderAsync(dlg.FolderName);
    }

    private async void OnRefresh(object sender, RoutedEventArgs e)
    {
        if (string.IsNullOrEmpty(Session.FolderPath)) return;
        string? sel = _vm.Current?.FullPath;
        await OpenFolderAsync(Session.FolderPath, sel);
        _vm.StatusText = "已刷新（重新核对索引与「筛选」内容）";
    }

    private void OnSortChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!IsLoaded) return;
        var mode = SortCombo.SelectedIndex switch
        {
            1 => SortMode.TakenTime,
            2 => SortMode.ModifiedTime,
            3 => SortMode.Size,
            _ => SortMode.Name
        };
        Session.SetSort(mode, Session.SortDescending);
        OnSortDirChanged();
        _ = FillTimesIfNeeded(mode);
    }

    private async Task FillTimesIfNeeded(SortMode mode)
    {
        if (mode != SortMode.TakenTime) return;
        _vm.StatusText = "正在读取拍摄时间…";
        await Session.EnsureTakenTimesAsync();
        _vm.StatusText = $"已按拍摄时间排序（共 {Session.TotalCount} 张）";
    }

    private void OnToggleSortDir(object sender, RoutedEventArgs e)
    {
        Session.SetSort(Session.SortMode, !Session.SortDescending);
        OnSortDirChanged();
    }

    private void OnSortDirChanged()
    {
        SortDirButton.Content = Session.SortDescending ? "↓ 降序" : "↑ 升序";
        SortCombo.SelectedIndex = Session.SortMode switch
        {
            SortMode.TakenTime => 1,
            SortMode.ModifiedTime => 2,
            SortMode.Size => 3,
            _ => 0
        };
    }

    private void OnThumbWheel(object sender, MouseWheelEventArgs e)
    {
        // 滚轮横向滚动缩略图条
        if (ThumbList.Template.FindName("ItemsHost", ThumbList) is Panel) { }
        var sv = FindScrollViewer(ThumbList);
        if (sv != null)
        {
            sv.ScrollToHorizontalOffset(sv.HorizontalOffset - Math.Sign(e.Delta) * 3 * 60);
            e.Handled = true;
        }
    }

    private static ScrollViewer? FindScrollViewer(DependencyObject root)
    {
        if (root is ScrollViewer sv) return sv;
        int n = VisualTreeHelper.GetChildrenCount(root);
        for (int i = 0; i < n; i++)
        {
            var found = FindScrollViewer(VisualTreeHelper.GetChild(root, i));
            if (found != null) return found;
        }
        return null;
    }

    private void OnPreviewKeyDown(object sender, KeyEventArgs e)
    {
        var key = e.Key == Key.ImeProcessed ? e.ImeProcessedKey : e.Key;
        bool ctrl = (Keyboard.Modifiers & ModifierKeys.Control) != 0;
        if (HandleKey(key, ctrl)) e.Handled = true;
    }

    /// <summary>Ctrl+方向键的平移步长（像素）。</summary>
    private const double PanStep = 90;

    /// <summary>按键分发（真实按键与自动化验收共用）：返回是否已处理。</summary>
    private bool HandleKey(Key key, bool ctrl)
    {
        switch (key)
        {
            case Key.Space:
                // 空格 = 双击缩略图（确认标记 / 取消标记）
                MarkOrUnmarkCurrent();
                return true;
            case Key.X:
                if (!ctrl) { MarkOrUnmarkCurrent(); return true; }
                return false;
            case Key.S:
                if (!ctrl) { ToggleProtect(); return true; }
                return false;
            case Key.Enter:
                // Enter = 放大到 100%（像素 1:1，后台全解），支持快速连按
                _ = GoToActualAsync();
                return true;
            case Key.Z:
                // Z = 回到「适配窗口」；Ctrl+Z 仍是撤销
                if (ctrl) { OnUndo(this, new RoutedEventArgs()); return true; }
                ApplyFit();
                _vm.StatusText = "已调整至适配窗口";
                return true;
            case Key.D0:
            case Key.NumPad0:
                // 0 = 清除当前图星标（不标星）
                SetStarsCurrent(0);
                return true;
            case Key.D1: case Key.D2: case Key.D3: case Key.D4: case Key.D5:
                SetStarsCurrent(key - Key.D1 + 1);
                return true;
            case Key.NumPad1: case Key.NumPad2: case Key.NumPad3:
            case Key.NumPad4: case Key.NumPad5:
                SetStarsCurrent(key - Key.NumPad1 + 1);
                return true;
            case Key.Up:
                if (ctrl) { PanBy(0, -PanStep); return true; }   // Ctrl+↑：画面上移
                ZoomStep(1.10);                                  // 普通↑：中心放大约 10%
                return true;
            case Key.Down:
                if (ctrl) { PanBy(0, PanStep); return true; }    // Ctrl+↓：画面下移
                ZoomStep(1 / 1.10);                              // 普通↓：中心缩小约 10%
                return true;
            case Key.Left:
                if (ctrl) { PanBy(-PanStep, 0); return true; }   // Ctrl+←：画面左移
                Navigate(-1);
                return true;
            case Key.Right:
                if (ctrl) { PanBy(PanStep, 0); return true; }    // Ctrl+→：画面右移
                Navigate(1);
                return true;
            case Key.F11:
                // F11 = 全屏切换（最大化到工作区，不覆盖任务栏），支持快速连按
                ToggleFullscreen();
                return true;
            case Key.O:
                if (ctrl) { OnOpenFolder(this, new RoutedEventArgs()); return true; }
                return false;
            case Key.F5:
                OnRefresh(this, new RoutedEventArgs());
                return true;
            case Key.Home:
                if (Session.Items.Count > 0) SetCurrent(Session.Items[0]);
                return true;
            case Key.End:
                if (Session.Items.Count > 0) SetCurrent(Session.Items[^1]);
                return true;
            case Key.OemPlus:
            case Key.Add:
                ZoomAt(new Point(ImageArea.ActualWidth / 2, ImageArea.ActualHeight / 2), 1.25);
                return true;
            case Key.OemMinus:
            case Key.Subtract:
                ZoomAt(new Point(ImageArea.ActualWidth / 2, ImageArea.ActualHeight / 2), 0.8);
                return true;
        }
        return false;
    }
    /// <summary>键盘 ↑/↓：以画面中心为固定锚点缩放约 10%；ZoomAt 内自动触发全分辨率原图无缝替换。</summary>
    private void ZoomStep(double factor)
    {
        if (_vm.LargeImage == null) return;
        ZoomAt(new Point(ImageArea.ActualWidth / 2, ImageArea.ActualHeight / 2), factor);
    }

    /// <summary>切到 100%：后台全解原图后像素 1:1 显示，支持快速连按（第二次起直接就位）。</summary>
    private async Task GoToActualAsync()
    {
        var item = _vm.Current;
        if (item == null || _vm.LargeImage == null) return;
        if (_vm.FullImage != null && _fullResFor == item.FullPath) { ApplyActual(); return; }
        await EnsureFullResAsync(applyActual: false);
        if (_fullResFor == item.FullPath && _vm.LargeImage != null) ApplyActual();
        else ApplyFit();   // 全解失败退回适应窗口
    }

    /// <summary>Enter：窗口最大化（不覆盖任务栏）↔ 还原，可快速连按。</summary>
    private void ToggleFullscreen()
        => WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;

    /// <summary>S：保护（锁定）当前图——受保护的图不会被取消筛选/删除副本，再按 S 解锁。</summary>
    private void ToggleProtect()
    {
        var item = _vm.Current;
        if (item == null) return;
        bool locked = Session.ToggleLock(item);
        _vm.StatusText = locked
            ? $"已保护（锁定）：{item.Name} —— 按 X / 空格 不会再取消，再按 S 解锁"
            : $"已解除保护：{item.Name}";
    }

    /// <summary>数字键 1~5：设置星级；再按同一数字清除。</summary>
    private void SetStarsCurrent(int stars)
    {
        var item = _vm.Current;
        if (item == null) return;
        Session.SetStars(item, stars);
        _vm.StatusText = item.Stars > 0 ? $"已标 {item.Stars} 星：{item.Name}" : $"已清除星级：{item.Name}";
    }

    private void Navigate(int delta)
    {
        var cur = _vm.Current;
        if (cur == null) return;
        int i = Session.Items.IndexOf(cur);
        int n = Math.Clamp(i + delta, 0, Session.Items.Count - 1);
        if (n != i) SetCurrent(Session.Items[n]);
    }

    private void SetCurrent(ImageItem item)
    {
        Session.SetCurrent(item);
        _vm.Current = item;
        // 帧针模式下由 OnCurrentChanged → SyncNeedleToItem 统一居中定位，
        // 绝不再调 ScrollIntoView，否则会把刚算好的居中偏移强行覆盖成边缘对齐（导致跳页/回弹）。
        if (PlayheadModeToggle?.IsChecked != true)
            ThumbList.ScrollIntoView(item);
    }

    private void OnDragOver(object sender, DragEventArgs e)
    {
        e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }

    private async void OnDrop(object sender, DragEventArgs e)
    {
        if (!e.Data.GetDataPresent(DataFormats.FileDrop)) return;
        var files = (string[])e.Data.GetData(DataFormats.FileDrop)!;
        if (files.Length == 0) return;
        string first = files[0];
        if (Directory.Exists(first)) await OpenFolderAsync(first);
        else await OpenFolderAsync(Path.GetDirectoryName(first)!, first);
        Activate();
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        OnSortDirChanged();
        PlayheadModeToggle.IsChecked = Session.Settings.PlayheadMode;
        _updatingMultiCamToggle = true;
        try { MultiCamModeToggle.IsChecked = Session.Settings.MultiCamMode; }
        finally { _updatingMultiCamToggle = false; }
        RefreshOutputUi();
        UpdateEmptyHint();
        // 信息栏 / 缩略图条：恢复上次宽度/高度与收起状态
        _savedInfoWidth = Session.Settings.InfoPanelWidth > 80 ? Session.Settings.InfoPanelWidth : 270;
        _savedThumbHeight = Session.Settings.ThumbPanelHeight > 80 ? Session.Settings.ThumbPanelHeight : 232;
        SetInfoCollapsed(Session.Settings.InfoPanelCollapsed);
        SetThumbCollapsed(Session.Settings.ThumbPanelCollapsed);
        // 缩略图条尺寸变化（拖拽调高/窗口缩放）→ 条目等比缩放的宽度变了，帧针要重新对准当前图
        ThumbList.SizeChanged += OnThumbListSizeChanged;
        // 启动时把输入法切到英文（半角英文数字）；已是英文时无副作用
        SetImeEnglish();
        _ = Dispatcher.BeginInvoke(new Action(SetImeEnglish), DispatcherPriority.ApplicationIdle);
        Activate();
    }

    private void OnThumbListSizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (PlayheadModeToggle?.IsChecked == true && _vm.Current != null)
        {
            // 尺寸变化会立即引发一次布局引起的 ScrollChanged，必须先上锁抑制 UpdatePlayhead，防止当前图被拽走
            ArmNeedleSyncGuard();
            var captured = _vm.Current;
            _ = Dispatcher.BeginInvoke(new Action(() =>
            {
                if (ReferenceEquals(_vm.Current, captured)) SyncNeedleToItem(captured);
            }), DispatcherPriority.Loaded);
        }
    }

    // —————————————— 信息栏 / 缩略图条：尺寸与收回 ——————————————

    private void OnToggleInfoPanel(object sender, RoutedEventArgs e)
        => SetInfoCollapsed(!(InfoColumn.Width.Value > 0.5));

    private void SetInfoCollapsed(bool collapsed)
    {
        if (collapsed)
        {
            if (InfoColumn.Width.Value > 0.5) _savedInfoWidth = InfoColumn.Width.Value;
            InfoColumn.Width = new GridLength(0);
            InfoPanel.Visibility = Visibility.Collapsed;
            ColSplitter.Visibility = Visibility.Collapsed;
            InfoPanelToggle.Opacity = 0.52;
            InfoPanelToggle.ToolTip = "展开右侧信息栏";
        }
        else
        {
            InfoColumn.Width = new GridLength(Math.Max(160, _savedInfoWidth));
            InfoPanel.Visibility = Visibility.Visible;
            ColSplitter.Visibility = Visibility.Visible;
            InfoPanelToggle.Opacity = 1.0;
            InfoPanelToggle.ToolTip = "收起右侧信息栏（拖动分隔条可调宽度）";
        }
        Session.Settings.InfoPanelCollapsed = collapsed;
        if (InfoColumn.Width.Value > 0.5) Session.Settings.InfoPanelWidth = InfoColumn.Width.Value;
        Session.Settings.Save();
    }

    private void OnToggleThumbPanel(object sender, RoutedEventArgs e)
        => SetThumbCollapsed(!(ThumbRow.Height.Value > 0.5));

    private void SetThumbCollapsed(bool collapsed)
    {
        if (collapsed)
        {
            if (ThumbRow.Height.Value > 0.5) _savedThumbHeight = ThumbRow.Height.Value;
            ThumbRow.Height = new GridLength(0);
            ThumbPanel.Visibility = Visibility.Collapsed;
            RowSplitter.Visibility = Visibility.Collapsed;
            ThumbPanelToggle.Opacity = 0.52;
            ThumbPanelToggle.ToolTip = "展开下方缩略图条";
        }
        else
        {
            ThumbRow.Height = new GridLength(Math.Max(120, _savedThumbHeight));
            ThumbPanel.Visibility = Visibility.Visible;
            RowSplitter.Visibility = Visibility.Visible;
            ThumbPanelToggle.Opacity = 1.0;
            ThumbPanelToggle.ToolTip = "收起下方缩略图条（拖动分隔条可调高度）";
        }
        Session.Settings.ThumbPanelCollapsed = collapsed;
        if (ThumbRow.Height.Value > 0.5) Session.Settings.ThumbPanelHeight = ThumbRow.Height.Value;
        Session.Settings.Save();
    }

    /// <summary>拖拽分隔条松手后记住新尺寸。</summary>
    private void OnSplitterDragCompleted(object sender, System.Windows.Controls.Primitives.DragCompletedEventArgs e)
    {
        if (InfoColumn.Width.Value > 0.5) Session.Settings.InfoPanelWidth = InfoColumn.Width.Value;
        if (ThumbRow.Height.Value > 0.5) Session.Settings.ThumbPanelHeight = ThumbRow.Height.Value;
        Session.Settings.Save();
        if (_vm.Current != null) SyncNeedleToItem(_vm.Current);
    }

    // —————————————— 验收辅助（自动化测试用） ——————————————

    public void SetInfoCollapsedForTest(bool collapsed) => SetInfoCollapsed(collapsed);
    public bool InfoCollapsedForTest => InfoColumn.Width.Value <= 0.5;
    public double InfoWidthForTest => InfoColumn.Width.Value;
    public void SetThumbCollapsedForTest(bool collapsed) => SetThumbCollapsed(collapsed);
    public bool ThumbCollapsedForTest => ThumbRow.Height.Value <= 0.5;
    public void SetThumbHeightForTest(double h) => ThumbRow.Height = new GridLength(h);
    public double ThumbItemWidthForTest => ThumbItemWidth();

    /// <summary>当前图中心与帧针中线（视口中线）的偏差（像素）；帧针正常时≈0。</summary>
    public double PlayheadCenterOffsetForTest()
    {
        var sv = _thumbScroll ?? FindScrollViewer(ThumbList);
        if (sv == null || _vm.Current == null) return double.NaN;
        int idx = Session.Items.IndexOf(_vm.Current);
        if (idx < 0) return double.NaN;
        double w = ThumbItemWidth();
        double itemCenterInViewport = idx * w + w / 2 - sv.HorizontalOffset;
        return itemCenterInViewport - sv.ViewportWidth / 2;
    }

    /// <summary>
    /// 验收「预览图保持在针下」：当前图确实在帧针下面（可见，且针的绘制位置≈当前图中心）。
    /// 居中模式针在视口中线、贴图模式针画在图上，两种都成立。
    /// </summary>
    public bool PlayheadUnderCurrentForTest()
    {
        var sv = _thumbScroll ?? FindScrollViewer(ThumbList);
        if (sv == null || _vm.Current == null) return false;
        double vp = sv.ViewportWidth > 10 ? sv.ViewportWidth : ThumbList.ActualWidth;
        var realX = GetRealizedItemCenterX(_vm.Current);
        double itemCenterInViewport;
        if (realX.HasValue)
        {
            itemCenterInViewport = realX.Value;
        }
        else
        {
            int idx = Session.Items.IndexOf(_vm.Current);
            if (idx < 0) return false;
            double w = ThumbItemWidth();
            itemCenterInViewport = idx * w + w / 2 - sv.HorizontalOffset;
        }
        bool visible = itemCenterInViewport >= -2 && itemCenterInViewport <= vp + 2;
        return visible && Math.Abs(itemCenterInViewport - PlayheadTranslate.X) <= 6;
    }

    /// <summary>验收诊断：帧针/条目/滚动位置数值。</summary>
    public string PlayheadDebugForTest()
    {
        var sv = _thumbScroll ?? FindScrollViewer(ThumbList);
        if (sv == null || _vm.Current == null) return "sv=null";
        int idx = Session.Items.IndexOf(_vm.Current);
        double w = ThumbItemWidth();
        double itemCenter = GetRealizedItemCenterX(_vm.Current) ?? (idx * w + w / 2 - sv.HorizontalOffset);
        return $"idx={idx} w={w:F0} off={sv.HorizontalOffset:F0}/{Math.Max(0, sv.ExtentWidth - sv.ViewportWidth):F0} vp={sv.ViewportWidth:F0} itemC={itemCenter:F0} needle={PlayheadTranslate.X:F0} anchored={_needleAnchored}";
    }

    private void OnClosing(object sender, CancelEventArgs e)
    {
        if (Session.Queue.IsBusy)
        {
            var r = MessageBox.Show(this, "还有复制/移动任务在进行。确定退出吗？（未完成的任务会被取消，.part 会被清理）",
                "影·筛", MessageBoxButton.YesNo, MessageBoxImage.Warning);
            if (r != MessageBoxResult.Yes) { e.Cancel = true; return; }
        }
        Session.Settings.WindowWidth = ActualWidth;
        Session.Settings.WindowHeight = ActualHeight;
        Session.Settings.Save();
        _progressTimer.Stop();
        _priorityTimer.Stop();
        _fullResCts?.Cancel();
        _warmupCts?.Cancel();
        Session.Dispose();
    }

    public string LayoutDebug =>
        $"ImageArea={ImageArea.ActualWidth:F0}x{ImageArea.ActualHeight:F0} " +
        $"src={(int)(_vm.LargeImage?.PixelWidth ?? 0)}x{(int)(_vm.LargeImage?.PixelHeight ?? 0)} " +
        $"elem={MainImage.Width:F0}x{MainImage.Height:F0} render={MainImage.RenderSize.Width:F0}x{MainImage.RenderSize.Height:F0} " +
        $"scale={ImgScale.ScaleX:F3} tx={ImgTranslate.X:F1} ty={ImgTranslate.Y:F1} " +
        $"crop={(Int32Rect.Empty == _cropRect ? "无" : $"{_cropRect.X},{_cropRect.Y} {_cropRect.Width}x{_cropRect.Height}")}";

    /// <summary>验收：模拟单击缩略图（与鼠标单击同一条选中路径），等大图切换后返回结果。</summary>
    public async Task<(bool CurrentOk, bool ImageOk, double Ms)> SimulateThumbClickAsync(ImageItem item)
    {
        var sw = System.Diagnostics.Stopwatch.StartNew();
        ThumbList.ScrollIntoView(item);
        ThumbList.SelectedItem = item;   // 触发 SelectionChanged → 查看这张图
        // 等当前项与大图就绪（最多 8 秒）
        for (int i = 0; i < 160 && (_vm.Current != item || _vm.LargeImage == null); i++)
            await Task.Delay(50);
        sw.Stop();
        return (_vm.Current == item, _vm.LargeImage != null && _vm.Current == item, sw.Elapsed.TotalMilliseconds);
    }

    /// <summary>缩略图在屏幕上的中心点（物理像素），供真实鼠标点击验收用。</summary>
    public (double X, double Y)? GetThumbItemCenterOnScreen(ImageItem item)
    {
        ThumbList.ScrollIntoView(item);
        ThumbList.UpdateLayout();
        if (ThumbList.ItemContainerGenerator.ContainerFromItem(item) is not ListBoxItem container) return null;
        var p = container.PointToScreen(new Point(container.ActualWidth / 2, container.ActualHeight / 2));
        return (p.X, p.Y);
    }

    /// <summary>大图区域尺寸（验收用）。</summary>
    public Size GetImageAreaRect() => new(ImageArea.ActualWidth, ImageArea.ActualHeight);

    /// <summary>验收：把大图区渲染出来，统计"明显亮于背景"的像素占比（判断大图到底有没有画出来）。</summary>
    public double MeasureImageAreaBrightness()
    {
        int w = (int)Math.Max(1, ImageArea.ActualWidth), h = (int)Math.Max(1, ImageArea.ActualHeight);
        var rtb = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
        rtb.Render(ImageArea);
        int stride = w * 4;
        var buf = new byte[stride * h];
        rtb.CopyPixels(buf, stride, 0);
        int bright = 0;
        for (int i = 0; i < buf.Length; i += 4)
        {
            int b = buf[i], g = buf[i + 1], r = buf[i + 2];
            if (r + g + b > 120) bright++;   // 背景 #101014 三通道和只有 0x38=56
        }
        return 100.0 * bright / (w * h);
    }


    /// <summary>大图区域中心的屏幕坐标（物理像素）。</summary>
    public (double X, double Y) GetImageAreaCenterOnScreen()
    {
        var p = ImageArea.PointToScreen(new Point(ImageArea.ActualWidth / 2, ImageArea.ActualHeight / 2));
        return (p.X, p.Y);
    }

    /// <summary>当前缩放/平移状态（验收断言用；Scale 统一以原图分辨率为基准，跨预览↔原图连续）。</summary>
    public (string Text, double Scale, double Tx, double Ty) ZoomState
        => (_vm.ZoomText, ZoomPct() / 100.0, _viewTx, _viewTy);

    /// <summary>验收：当前 100% 全解缓存属于哪个文件（null = 没有缓存）。</summary>
    public string? FullResOwnerForTest => _fullResFor;

    /// <summary>重置为适应窗口（验收用）。</summary>
    public void ResetFit() => ApplyFit();

    /// <summary>验收：在 100% 状态下平移，用来验证"平移动的是画布而不是被裁死的画面"。</summary>
    public void PanForTest(double dx, double dy) => PanBy(dx, dy);

    /// <summary>
    /// 验收：在缩略图容器上真正抛一次 PreviewMouseLeftButtonDown 路由事件，
    /// 走的是和鼠标单击完全相同的处理链（OnThumbPreviewMouseDown → 命中元素 → 切图）。
    /// </summary>
    public bool RaiseThumbPreviewDown(ImageItem item)
    {
        ThumbList.ScrollIntoView(item);
        ThumbList.UpdateLayout();
        // 虚拟化回收时容器可能刚被复用、DataContext 还没换成目标项，要等它绑定好再抛事件
        for (int attempt = 0; attempt < 20; attempt++)
        {
            if (ThumbList.ItemContainerGenerator.ContainerFromItem(item) is ListBoxItem c
                && ReferenceEquals(c.DataContext, item))
            {
                // 从 ListBox 发起（真实鼠标点击也是这条路由：Window → ListBox → 条目），
                // Source 指向条目容器，等价于"点在条目 c 上"
                var args = new MouseButtonEventArgs(Mouse.PrimaryDevice, Environment.TickCount, MouseButton.Left)
                {
                    RoutedEvent = UIElement.PreviewMouseLeftButtonDownEvent,
                    Source = c
                };
                ThumbList.RaiseEvent(args);
                return true;
            }
            Dispatcher.Invoke(() => { }, DispatcherPriority.Loaded);
            ThumbList.UpdateLayout();
        }
        return false;
    }

    /// <summary>验收：模拟在大图中央双击，返回切换后的缩放状态。</summary>
    public async Task<(string Text, double Scale)> TestDoubleClickZoomAsync()
    {
        await ToggleZoomAsync(new Point(ImageArea.ActualWidth / 2, ImageArea.ActualHeight / 2));
        return (_vm.ZoomText, ImgScale.ScaleX);
    }


    /// <summary>验收用：切到 100%，触发后台全解并返回耗时与结果。</summary>
    public async Task<(bool Ok, double Ms, int W, int H)> TestFullResAsync()
    {
        var sw = System.Diagnostics.Stopwatch.StartNew();
        await EnsureFullResAsync();
        sw.Stop();
        var img = _vm.FullImage;
        return (img != null, sw.Elapsed.TotalMilliseconds, img?.PixelWidth ?? 0, img?.PixelHeight ?? 0);
    }

    /// <summary>调试/验收：把当前窗口渲染成 PNG（无交互桌面也能出图）。</summary>
    public void RenderToPng(string path)
    {
        if (_mode == ZoomMode.Fit) ApplyFit();
        UpdateLayout();
        int w = (int)Math.Max(1, ActualWidth), h = (int)Math.Max(1, ActualHeight);
        var rtb = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
        rtb.Render(this);
        var enc = new PngBitmapEncoder();
        enc.Frames.Add(BitmapFrame.Create(rtb));
        using var fs = File.Create(path);
        enc.Save(fs);
    }
}
