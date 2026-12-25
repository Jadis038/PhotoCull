using System.Diagnostics;
using System.Windows.Media.Imaging;
using YingShai.Core.Model;

namespace YingShai.Core.Imaging;

public enum DecodeSource
{
    /// <summary>LibRaw 内嵌 JPEG（正常路径，最快）。</summary>
    LibRawThumb,
    /// <summary>LibRaw 内嵌未压缩位图（少数老机器，如 Hasselblad/Mamiya）。</summary>
    LibRawThumbBitmap,
    /// <summary>没有任何内嵌预览，只能做一次（半质量）demosaic 兜底——慢路径。</summary>
    LibRawFullSlow,
    /// <summary>非 RAW 文件走 WIC。</summary>
    WicFile
}

public sealed class DecodeOutcome
{
    public BitmapSource? Bitmap { get; init; }
    public PhotoMetadata Metadata { get; init; } = new();
    public DecodeSource Source { get; init; }
    public double ElapsedMs { get; init; }
    public string? Error { get; init; }
    public bool SlowPath => Source == DecodeSource.LibRawFullSlow;
    public bool Ok => Bitmap != null && Error == null;
}

/// <summary>
/// 解码编排：RAW 走 LibRaw（一次打开，取元数据 + 内嵌预览），其它格式走 WIC。
/// 绝不做全解，除非 (a) 文件没有内嵌预览、(b) 用户要 100%。
/// </summary>
public static class ImageDecoder
{
    public const int StripSize = 160;     // 缩略图条（按长边 160）
    public const int PreviewSize = 2160;  // 大图预览短边上限（2160p = 4K；仅用户放大时再解原像素）

    /// <summary>解码一张的预览图（缩略图条按长边；大图预览按短边 ≤ 2160p）。</summary>
    public static DecodeOutcome DecodePreview(string path, int maxSide)
    {
        var sw = Stopwatch.StartNew();
        bool byShortSide = maxSide > 256;
        try
        {
            string ext = Path.GetExtension(path);
            if (LibRawImage.IsRawExtension(ext))
                return DecodeRaw(path, maxSide, byShortSide, sw);
            return DecodeWic(path, maxSide, byShortSide, sw);
        }
        catch (Exception ex)
        {
            return new DecodeOutcome { Error = ex.Message, Source = DecodeSource.WicFile, ElapsedMs = sw.Elapsed.TotalMilliseconds };
        }
    }

    private static DecodeOutcome DecodeRaw(string path, int maxSide, bool byShortSide, Stopwatch sw)
    {
        if (!LibRawImage.TryOpen(path, out var img, out var openError) || img == null)
        {
            // LibRaw 不认（例如 X3F）：退回 WIC 试试，不行就明确报错
            var wic = TryWicFallback(path, maxSide, byShortSide, sw, openError);
            return wic;
        }

        using (img)
        {
            var meta = img.ReadMetadata();
            var preview = img.TryReadPreview(out string thumbError);

            if (preview?.Kind == LibRawImageKind.Jpeg && preview.JpegData != null)
            {
                var d = byShortSide
                    ? WicImage.DecodeScaledByShortSide(preview.JpegData, maxSide)
                    : WicImage.DecodeScaled(preview.JpegData, maxSide);
                var merged = Merge(meta, d.Exif, d.SourceWidth, d.SourceHeight);
                // 色彩空间：文件里没有明确标签就不猜，保持"—"（用户要求）
                sw.Stop();
                return new DecodeOutcome
                {
                    Bitmap = d.Bitmap, Metadata = merged, Source = DecodeSource.LibRawThumb,
                    ElapsedMs = sw.Elapsed.TotalMilliseconds
                };
            }

            if (preview?.Kind == LibRawImageKind.Bitmap && preview.RgbData != null && preview.Width > 0)
            {
                var bs = WicImage.FromRgb24(preview.RgbData, preview.Width, preview.Height, preview.Width * 3);
                var scaled = byShortSide
                    ? WicImage.ScaleToShortSide(bs, maxSide)
                    : WicImage.ScaleToMaxSide(bs, maxSide);
                sw.Stop();
                return new DecodeOutcome
                {
                    Bitmap = scaled, Metadata = meta, Source = DecodeSource.LibRawThumbBitmap,
                    ElapsedMs = sw.Elapsed.TotalMilliseconds
                };
            }

            // 尼康 Z8 / Z9 / Zf / Z6III 高效率 RAW（HE / HE*）：内嵌 H.265 预览流，内存封装 HEIF 后交由 WIC 解码
            var hevcBmp = NikonHevcPreview.TryDecodePreview(path, maxSide, byShortSide, out int hevcOrient, out bool isTico);
            if (hevcBmp != null)
            {
                // 补齐色彩空间标签（无标签保持 "—" 不猜）
                if (meta.ColorSpace == null)
                {
                    var (cs, prof) = TiffRawTags.ReadColorSpaceTags(path);
                    if (cs != null) meta.ColorSpace = ExifReader.ColorSpaceName(cs);
                    else if (!string.IsNullOrWhiteSpace(prof)) meta.ColorSpace = prof;
                }
                sw.Stop();
                return new DecodeOutcome
                {
                    Bitmap = hevcBmp,
                    Metadata = new PhotoMetadata
                    {
                        Make = meta.Make, Model = meta.Model, Lens = meta.Lens,
                        FocalLengthMm = meta.FocalLengthMm, ApertureF = meta.ApertureF,
                        ShutterSeconds = meta.ShutterSeconds, Iso = meta.Iso,
                        TakenAt = meta.TakenAt, PixelWidth = meta.PixelWidth, PixelHeight = meta.PixelHeight,
                        ColorSpace = meta.ColorSpace, Orientation = hevcOrient
                    },
                    Source = DecodeSource.LibRawThumb,
                    ElapsedMs = sw.Elapsed.TotalMilliseconds
                };
            }

            // 严禁把 intoPIX TicoRAW 交给 LibRaw 0.21.1 做 demosaic（会返回 rc=0 的全屏彩虹乱码）
            if (isTico || NikonHevcPreview.IsIntoPixTicoRaw(path))
            {
                sw.Stop();
                return new DecodeOutcome
                {
                    Error = "尼康高效率 RAW（HE/TicoRAW）需要系统 HEVC/HEIF 图像扩展以显示预览",
                    Metadata = meta, Source = DecodeSource.LibRawFullSlow,
                    ElapsedMs = sw.Elapsed.TotalMilliseconds
                };
            }

            // 慢路径：没有内嵌预览，只能解一次（用户看到的是「正在生成」，不能卡 UI）
            var full = img.TryDecodeFull(out string fullError);
            if (full == null)
            {
                sw.Stop();
                return new DecodeOutcome
                {
                    Error = $"没有内嵌预览（{thumbError}），完整解码也失败：{fullError}",
                    Metadata = meta, Source = DecodeSource.LibRawFullSlow, ElapsedMs = sw.Elapsed.TotalMilliseconds
                };
            }
            var small = byShortSide
                ? WicImage.ScaleToShortSide(full, maxSide)
                : WicImage.ScaleToMaxSide(full, maxSide);
            sw.Stop();
            // demosaic 输出即 sRGB（output_color=1），可如实标注
            meta.ColorSpace ??= "sRGB";
            return new DecodeOutcome
            {
                Bitmap = small, Metadata = meta, Source = DecodeSource.LibRawFullSlow,
                ElapsedMs = sw.Elapsed.TotalMilliseconds
            };
        }
    }

    private static DecodeOutcome DecodeWic(string path, int maxSide, bool byShortSide, Stopwatch sw)
    {
        var d = byShortSide
            ? WicImage.DecodeFileScaledByShortSide(path, maxSide)
            : WicImage.DecodeFileScaled(path, maxSide);
        var meta = Merge(new PhotoMetadata(), d.Exif, d.SourceWidth, d.SourceHeight);
        sw.Stop();
        return new DecodeOutcome
        {
            Bitmap = d.Bitmap, Metadata = meta, Source = DecodeSource.WicFile,
            ElapsedMs = sw.Elapsed.TotalMilliseconds
        };
    }

    private static DecodeOutcome TryWicFallback(string path, int maxSide, bool byShortSide, Stopwatch sw, string librawError)
    {
        try
        {
            var d = byShortSide
                ? WicImage.DecodeFileScaledByShortSide(path, maxSide)
                : WicImage.DecodeFileScaled(path, maxSide);
            var meta = Merge(new PhotoMetadata(), d.Exif, d.SourceWidth, d.SourceHeight);
            sw.Stop();
            return new DecodeOutcome { Bitmap = d.Bitmap, Metadata = meta, Source = DecodeSource.WicFile, ElapsedMs = sw.Elapsed.TotalMilliseconds };
        }
        catch (Exception ex)
        {
            sw.Stop();
            return new DecodeOutcome
            {
                Error = $"无法解码：{librawError.Split('\n')[0]}；WIC 也不支持（{ex.Message}）",
                Source = DecodeSource.WicFile, ElapsedMs = sw.Elapsed.TotalMilliseconds
            };
        }
    }

    /// <summary>
    /// 100% 查看用的全尺寸解码（后台线程调用）。
    /// ① 优先用相机内嵌的全尺寸 JPEG：多数机型（Z8/R5/A7R2/D750…）内嵌预览就是原生分辨率，
    ///    相机自家去马赛克质量更好，还快约 8 倍；
    /// ② 内嵌预览缺失或明显小于原生分辨率（&lt;90%）时，才做完整 demosaic。
    ///    （实测踩坑：LibRaw 0.21.1 解 Nikon Z8 压缩 NEF 报 "data corrupted" 且输出花屏，
    ///    走内嵌 JPEG 可完全绕开。）
    /// </summary>
    public static DecodeOutcome DecodeFull(string path, int demosaicQuality = 3)
    {
        var sw = Stopwatch.StartNew();
        string ext = Path.GetExtension(path);
        if (LibRawImage.IsRawExtension(ext))
        {
            if (!LibRawImage.TryOpen(path, out var img, out var err) || img == null)
                return new DecodeOutcome { Error = err, ElapsedMs = sw.Elapsed.TotalMilliseconds };
            using (img)
            {
                var meta = img.ReadMetadata();

                // 色彩空间兜底：LibRaw 不直接提供时，读 RAW 自身 TIFF 标签
                //（ColorSpace 40961 / DNG AsShotProfileName）
                if (meta.ColorSpace == null)
                {
                    var (cs, prof) = TiffRawTags.ReadColorSpaceTags(path);
                    if (cs != null) meta.ColorSpace = ExifReader.ColorSpaceName(cs);
                    else if (!string.IsNullOrWhiteSpace(prof)) meta.ColorSpace = prof;
                }

                // ① 内嵌全尺寸 JPEG 快路径
                var preview = img.TryReadPreview(out _);
                if (preview?.Kind == LibRawImageKind.Jpeg && preview.JpegData != null
                    && meta.PixelWidth is > 0 && meta.PixelHeight is > 0)
                {
                    var d = WicImage.DecodeScaled(preview.JpegData, int.MaxValue);
                    double rw = (double)d.SourceWidth / meta.PixelWidth.Value;
                    double rh = (double)d.SourceHeight / meta.PixelHeight.Value;
                    if (Math.Min(rw, rh) >= 0.9)
                    {
                        sw.Stop();
                        return new DecodeOutcome
                        {
                            Bitmap = d.Bitmap,
                            Metadata = Merge(meta, d.Exif, d.SourceWidth, d.SourceHeight),
                            Source = DecodeSource.LibRawThumb,
                            ElapsedMs = sw.Elapsed.TotalMilliseconds
                        };
                    }
                }

                // ② 尼康 HE/HE*（intoPIX TicoRAW）拦截：绝不调用 LibRaw 0.21.1 demosaic（会输出全屏彩虹乱码），
                //    改返回清晰的内嵌 H.265 高清预览（如 1620×1080）
                if (NikonHevcPreview.IsIntoPixTicoRaw(path))
                {
                    var hevcBmp = NikonHevcPreview.TryDecodePreview(path, int.MaxValue, byShortSide: false, out _, out _);
                    sw.Stop();
                    if (hevcBmp != null)
                        return new DecodeOutcome
                        {
                            Bitmap = hevcBmp,
                            Metadata = meta,
                            Source = DecodeSource.LibRawThumb,
                            ElapsedMs = sw.Elapsed.TotalMilliseconds
                        };
                    return new DecodeOutcome
                    {
                        Error = "尼康高效率 RAW（HE/TicoRAW）需要系统 HEVC/HEIF 图像扩展以显示预览",
                        Metadata = meta,
                        ElapsedMs = sw.Elapsed.TotalMilliseconds
                    };
                }

                // ③ 完整 demosaic 兜底（非 TicoRAW 且内嵌预览缺失或太小）
                var full = img.TryDecodeFull(out string ferr, demosaicQuality);
                sw.Stop();
                if (full == null)
                    return new DecodeOutcome { Error = ferr, Metadata = meta, ElapsedMs = sw.Elapsed.TotalMilliseconds };
                return new DecodeOutcome
                {
                    Bitmap = full,
                    Metadata = meta,
                    Source = DecodeSource.LibRawFullSlow,
                    ElapsedMs = sw.Elapsed.TotalMilliseconds
                };
            }
        }

        var data = File.ReadAllBytes(AppPaths.ToLongPath(path));
        var dec = WicImage.DecodeScaled(data, int.MaxValue);
        sw.Stop();
        return new DecodeOutcome
        {
            Bitmap = dec.Bitmap, Metadata = Merge(new PhotoMetadata(), dec.Exif, dec.SourceWidth, dec.SourceHeight),
            Source = DecodeSource.WicFile, ElapsedMs = sw.Elapsed.TotalMilliseconds
        };
    }

    /// <summary>LibRaw 字段优先，缺的用内嵌 JPEG 的 EXIF 补齐。</summary>
    private static PhotoMetadata Merge(PhotoMetadata raw, ExifFields exif, int srcW, int srcH)
    {
        string? model = raw.Model ?? exif.Model;
        string? make = raw.Make ?? exif.Make;
        string? lens = raw.Lens ?? exif.LensModel;
        double? focal = raw.FocalLengthMm ?? exif.FocalLength;
        double? aperture = raw.ApertureF ?? exif.FNumber;
        double? shutter = raw.ShutterSeconds ?? exif.ExposureTime;
        int? iso = raw.Iso ?? (exif.Iso is > 0 ? (int)Math.Round(exif.Iso.Value) : null);
        DateTime? taken = raw.TakenAt ?? ExifReader.ParseExifDate(exif.DateTimeOriginal);
        int? w = raw.PixelWidth ?? (srcW > 0 ? srcW : null);
        int? h = raw.PixelHeight ?? (srcH > 0 ? srcH : null);

        return new PhotoMetadata
        {
            Make = make,
            Model = model,
            Lens = lens,
            FocalLengthMm = focal,
            ApertureF = aperture,
            ShutterSeconds = shutter,
            Iso = iso,
            TakenAt = taken,
            PixelWidth = w,
            PixelHeight = h,
            ColorSpace = raw.ColorSpace ?? ExifReader.ColorSpaceName(exif.ColorSpace),
            Orientation = exif.Orientation
        };
    }
}
