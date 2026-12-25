using System.Text;
using System.Windows.Media.Imaging;

namespace YingShai.Core.Imaging;

/// <summary>
/// 尼康高效率 RAW（Z8 / Z9 / Zf / Z6III 等 HE / HE*，Compression=34713）内嵌 H.265/HEVC 预览提取与 intoPIX TicoRAW 检测。
/// <para>
/// 原因：LibRaw 0.21.1 不支持 intoPIX 专有专利 TicoRAW 压缩主图，也不认 NEF SubIFD 里的 H.265 Annex-B 预览流；
/// 直接调用 libraw_dcraw_process 会打印 "data corrupted" 并仍返回 rc=0，输出全屏彩虹斜纹乱码。
/// 本类只读取 TIFF 头与预览流（不整文件读入 RAW 主体），在内存中封装为极简 ISO BMFF (.heic) 后交由系统 WIC 解码，
/// 并提供 IsIntoPixTicoRaw() 守卫以彻底阻止乱码回退。
/// </para>
/// </summary>
public static class NikonHevcPreview
{
    private const ushort CompressionNikonHe = 34713; // 0x8799
    private static readonly byte[] TicoMagicBytes = Encoding.ASCII.GetBytes("CONTACT_INTOPIX");

    private sealed class SubIfdInfo
    {
        public uint NewSubfileType;
        public int Width;
        public int Height;
        public ushort Compression;
        public long Offset;
        public long Length;
    }

    private sealed class NefInfo
    {
        public int Orientation = 1;
        public long JpegOffset;
        public long JpegLength;
        public bool IsTicoRaw;
        public List<SubIfdInfo> HevcPreviews { get; } = new();
    }

    /// <summary>判断文件是否为尼康 intoPIX TicoRAW（HE/HE*）压缩格式。</summary>
    public static bool IsIntoPixTicoRaw(string path)
    {
        try
        {
            using var fs = new FileStream(AppPaths.ToLongPath(path), FileMode.Open, FileAccess.Read, FileShare.ReadWrite, 4096);
            var info = ParseNef(fs);
            return info?.IsTicoRaw == true;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>
    /// 尝试从尼康 HE/HE* NEF 中提取并解码内嵌 H.265 预览图（失败则尝试 IFD0 JPEG 兜底）。
    /// </summary>
    public static BitmapSource? TryDecodePreview(string path, int targetSize, bool byShortSide,
        out int orientation, out bool isTicoRaw)
    {
        orientation = 1;
        isTicoRaw = false;
        try
        {
            using var fs = new FileStream(AppPaths.ToLongPath(path), FileMode.Open, FileAccess.Read, FileShare.ReadWrite, 8192);
            var info = ParseNef(fs);
            if (info == null) return null;

            orientation = info.Orientation;
            isTicoRaw = info.IsTicoRaw;

            if (info.HevcPreviews.Count > 0)
            {
                var chosen = ChoosePreview(info.HevcPreviews, targetSize, byShortSide);
                var annexB = ReadSlice(fs, chosen.Offset, (int)chosen.Length);
                if (annexB != null)
                {
                    var heic = WrapAnnexBAsHeic(annexB, chosen.Width, chosen.Height);
                    if (heic != null)
                    {
                        try
                        {
                            var decoded = byShortSide
                                ? WicImage.DecodeScaledByShortSide(heic, targetSize)
                                : WicImage.DecodeScaled(heic, targetSize);
                            return WicImage.ApplyOrientation(decoded.Bitmap, orientation);
                        }
                        catch (Exception ex)
                        {
                            Util.AppLog.Info($"Nikon HEVC 预览 WIC 解码失败（将尝试 IFD0 JPEG 兜底）：{ex.Message}");
                        }
                    }
                }
            }

            // 降级兜底：系统未安装 HEVC 扩展时，使用 IFD0 内嵌小 JPEG，绝不出乱码
            if (info.JpegOffset > 0 && info.JpegLength > 64 && info.JpegLength < 10_000_000)
            {
                var jpeg = ReadSlice(fs, info.JpegOffset, (int)info.JpegLength);
                if (jpeg != null)
                {
                    var decoded = byShortSide
                        ? WicImage.DecodeScaledByShortSide(jpeg, targetSize)
                        : WicImage.DecodeScaled(jpeg, targetSize);
                    return WicImage.ApplyOrientation(decoded.Bitmap, orientation);
                }
            }

            return null;
        }
        catch
        {
            return null;
        }
    }

    private static SubIfdInfo ChoosePreview(List<SubIfdInfo> previews, int targetSize, bool byShortSide)
    {
        // 缩略图条：选能覆盖 targetSize 的最小预览（如 320×212，仅 26KB，速度极快）
        if (!byShortSide && targetSize <= 320)
        {
            var covering = previews
                .Where(p => Math.Max(p.Width, p.Height) >= targetSize)
                .OrderBy(p => (long)p.Width * p.Height)
                .FirstOrDefault();
            return covering ?? previews.OrderBy(p => (long)p.Width * p.Height).First();
        }

        // 大图预览 / 全图：选面积最大的 H.265 预览（如 1620×1080）
        return previews.OrderByDescending(p => (long)p.Width * p.Height).First();
    }

    private static NefInfo? ParseNef(FileStream fs)
    {
        if (fs.Length < 16) return null;
        var hdr = new byte[8];
        fs.Position = 0;
        if (ReadExact(fs, hdr, 0, 8) < 8) return null;

        bool le;
        if (hdr[0] == (byte)'I' && hdr[1] == (byte)'I') le = true;
        else if (hdr[0] == (byte)'M' && hdr[1] == (byte)'M') le = false;
        else return null;

        ushort magic = ReadU16(hdr, 2, le);
        if (magic != 42) return null;

        uint ifd0Off = ReadU32(hdr, 4, le);
        if (ifd0Off == 0 || ifd0Off + 2 > fs.Length) return null;

        var info = new NefInfo();
        var subIfds = new List<uint>();

        fs.Position = ifd0Off;
        var cntBuf = new byte[2];
        if (ReadExact(fs, cntBuf, 0, 2) < 2) return null;
        int entryCount = ReadU16(cntBuf, 0, le);
        if (entryCount <= 0 || entryCount > 512) return null;

        var entries = new byte[entryCount * 12];
        if (ReadExact(fs, entries, 0, entries.Length) < entries.Length) return null;

        for (int i = 0; i < entryCount; i++)
        {
            int p = i * 12;
            ushort tag = ReadU16(entries, p, le);
            ushort type = ReadU16(entries, p + 2, le);
            uint count = ReadU32(entries, p + 4, le);
            uint valOff = ReadU32(entries, p + 8, le);

            switch (tag)
            {
                case 274: // Orientation
                    info.Orientation = type == 3 ? ReadU16(entries, p + 8, le) : (int)valOff;
                    if (info.Orientation < 1 || info.Orientation > 8) info.Orientation = 1;
                    break;
                case 513: // JPEGInterchangeFormat
                    info.JpegOffset = valOff;
                    break;
                case 514: // JPEGInterchangeFormatLength
                    info.JpegLength = valOff;
                    break;
                case 330: // SubIFDs
                    if (count == 1)
                    {
                        subIfds.Add(valOff);
                    }
                    else if (count > 1 && count <= 16 && valOff + count * 4 <= fs.Length)
                    {
                        fs.Position = valOff;
                        var buf = new byte[count * 4];
                        if (ReadExact(fs, buf, 0, buf.Length) == buf.Length)
                        {
                            for (int k = 0; k < count; k++)
                                subIfds.Add(ReadU32(buf, k * 4, le));
                        }
                    }
                    break;
            }
        }

        if (subIfds.Count == 0) return null;

        foreach (uint subOff in subIfds)
        {
            var sub = ReadSubIfd(fs, subOff, le);
            if (sub == null || sub.Compression != CompressionNikonHe) continue;

            if (sub.NewSubfileType == 0)
            {
                // 主 RAW 数据区：检查 intoPIX TicoRAW 标识
                if (sub.Offset > 0 && sub.Offset + 32 <= fs.Length)
                {
                    var head = new byte[32];
                    fs.Position = sub.Offset;
                    if (ReadExact(fs, head, 0, 32) == 32)
                    {
                        if ((head[0] == 0xFF && head[1] == 0x10 && head[2] == 0xFF && head[3] == 0x50) ||
                            ContainsAscii(head, TicoMagicBytes))
                        {
                            info.IsTicoRaw = true;
                        }
                    }
                }
            }
            else if (sub.Width > 0 && sub.Height > 0 && sub.Offset > 0 &&
                     sub.Length > 64 && sub.Length < 20_000_000 && sub.Offset + sub.Length <= fs.Length)
            {
                // 候选 H.265 预览流：校验 Annex-B 起始码与参数集 NAL 类型（VPS=32 / SPS=33 / PPS=34）
                var head = new byte[8];
                fs.Position = sub.Offset;
                if (ReadExact(fs, head, 0, 8) == 8 && LooksLikeHevcAnnexB(head))
                    info.HevcPreviews.Add(sub);
            }
        }

        return info;
    }

    private static SubIfdInfo? ReadSubIfd(FileStream fs, uint off, bool le)
    {
        if (off == 0 || off + 2 > fs.Length) return null;
        fs.Position = off;
        var cntBuf = new byte[2];
        if (ReadExact(fs, cntBuf, 0, 2) < 2) return null;
        int n = ReadU16(cntBuf, 0, le);
        if (n <= 0 || n > 256 || off + 2 + n * 12 > fs.Length) return null;

        var buf = new byte[n * 12];
        if (ReadExact(fs, buf, 0, buf.Length) < buf.Length) return null;

        var sub = new SubIfdInfo();
        for (int i = 0; i < n; i++)
        {
            int p = i * 12;
            ushort tag = ReadU16(buf, p, le);
            ushort type = ReadU16(buf, p + 2, le);
            uint count = ReadU32(buf, p + 4, le);
            uint val = ReadU32(buf, p + 8, le);

            switch (tag)
            {
                case 254: sub.NewSubfileType = val; break;
                case 256: sub.Width = type == 3 ? ReadU16(buf, p + 8, le) : (int)val; break;
                case 257: sub.Height = type == 3 ? ReadU16(buf, p + 8, le) : (int)val; break;
                case 259: sub.Compression = type == 3 ? ReadU16(buf, p + 8, le) : (ushort)val; break;
                case 273: if (count == 1) sub.Offset = val; break;
                case 279: if (count == 1) sub.Length = val; break;
            }
        }
        return sub;
    }

    private static bool LooksLikeHevcAnnexB(byte[] head)
    {
        int nalPos = -1;
        if (head.Length >= 5 && head[0] == 0 && head[1] == 0 && head[2] == 0 && head[3] == 1)
            nalPos = 4;
        else if (head.Length >= 4 && head[0] == 0 && head[1] == 0 && head[2] == 1)
            nalPos = 3;
        if (nalPos < 0) return false;
        int nalType = (head[nalPos] >> 1) & 0x3F;
        return nalType is 32 or 33 or 34;
    }

    private static bool ContainsAscii(byte[] haystack, byte[] needle)
    {
        for (int i = 0; i <= haystack.Length - needle.Length; i++)
        {
            bool match = true;
            for (int j = 0; j < needle.Length; j++)
            {
                if (haystack[i + j] != needle[j]) { match = false; break; }
            }
            if (match) return true;
        }
        return false;
    }

    /// <summary>将 H.265 Annex-B 单帧（VPS + SPS + PPS + IDR）封装为最小 ISO BMFF (.heic)。</summary>
    private static byte[]? WrapAnnexBAsHeic(byte[] annexB, int width, int height)
    {
        var starts = new List<(int pos, int codeLen)>();
        for (int i = 0; i <= annexB.Length - 4; i++)
        {
            if (annexB[i] == 0 && annexB[i + 1] == 0)
            {
                if (annexB[i + 2] == 0 && i + 3 < annexB.Length && annexB[i + 3] == 1)
                {
                    starts.Add((i, 4));
                    i += 3;
                }
                else if (annexB[i + 2] == 1)
                {
                    starts.Add((i, 3));
                    i += 2;
                }
            }
        }
        if (starts.Count < 4) return null;

        byte[]? vps = null, sps = null, pps = null;
        var slices = new List<byte[]>();

        for (int k = 0; k < starts.Count; k++)
        {
            int s = starts[k].pos + starts[k].codeLen;
            int e = (k + 1 < starts.Count) ? starts[k + 1].pos : annexB.Length;
            if (e <= s) continue;
            var nal = new byte[e - s];
            Buffer.BlockCopy(annexB, s, nal, 0, nal.Length);
            int nalType = (nal[0] >> 1) & 0x3F;
            if (nalType == 32) vps = nal;
            else if (nalType == 33) sps = nal;
            else if (nalType == 34) pps = nal;
            else slices.Add(nal);
        }

        if (vps == null || sps == null || pps == null || slices.Count == 0) return null;

        byte[] mdatPayload;
        using (var mdatMs = new MemoryStream())
        using (var mw = new BinaryWriter(mdatMs))
        {
            foreach (var sl in slices)
            {
                WriteU32BE(mw, (uint)sl.Length);
                mw.Write(sl);
            }
            mdatPayload = mdatMs.ToArray();
        }

        // hvcC（ISO/IEC 14496-15）
        byte[] hvccPayload;
        using (var hvccMs = new MemoryStream())
        using (var hw = new BinaryWriter(hvccMs))
        {
            hw.Write((byte)1); // configurationVersion
            int profileIdc = 1;
            if (sps.Length >= 15)
            {
                profileIdc = sps[3] & 0x1F;
                hw.Write(sps[3]);      // profile_space / tier / profile_idc
                hw.Write(sps, 4, 4);   // profile_compatibility_flags
                hw.Write(sps, 8, 6);   // constraint_indicator_flags
                hw.Write(sps[14]);     // level_idc
            }
            else
            {
                hw.Write((byte)1); hw.Write(new byte[4]); hw.Write(new byte[6]); hw.Write((byte)120);
            }
            bool is10Bit = profileIdc == 2; // Main 10 / HLG
            byte bitDepthByte = is10Bit ? (byte)0xFA : (byte)0xF8; // 0xF8 | bitDepthMinus8
            WriteU16BE(hw, 0xF000);     // min_spatial_segmentation_idc
            hw.Write((byte)0xFC);       // parallelismType
            hw.Write((byte)0xFD);       // chromaFormat (4:2:0)
            hw.Write(bitDepthByte);     // bitDepthLumaMinus8
            hw.Write(bitDepthByte);     // bitDepthChromaMinus8
            WriteU16BE(hw, 0);          // avgFrameRate
            hw.Write((byte)0x0F);       // lengthSizeMinusOne = 3 (4 bytes)
            hw.Write((byte)3);          // numOfArrays (VPS, SPS, PPS)

            WriteParamArray(hw, 32, vps);
            WriteParamArray(hw, 33, sps);
            WriteParamArray(hw, 34, pps);
            hvccPayload = hvccMs.ToArray();
        }

        byte[] hvcC = Box("hvcC", hvccPayload);
        byte[] ispePayload;
        using (var ispeMs = new MemoryStream())
        using (var iw = new BinaryWriter(ispeMs))
        {
            WriteU32BE(iw, (uint)width);
            WriteU32BE(iw, (uint)height);
            ispePayload = ispeMs.ToArray();
        }
        byte[] ispe = FullBox("ispe", 0, 0, ispePayload);
        byte[] ipco = Box("ipco", Concat(hvcC, ispe));
        byte[] ipma = FullBox("ipma", 0, 0, new byte[] { 0, 0, 0, 1, 0, 1, 2, 0x81, 0x02 });
        byte[] iprp = Box("iprp", Concat(ipco, ipma));

        byte[] hdlr = FullBox("hdlr", 0, 0, Concat(new byte[4], Encoding.ASCII.GetBytes("pict"), new byte[12], new byte[] { 0 }));
        byte[] pitm = FullBox("pitm", 0, 0, new byte[] { 0, 1 });
        byte[] infe = FullBox("infe", 2, 0, Concat(new byte[] { 0, 1, 0, 0 }, Encoding.ASCII.GetBytes("hvc1"), new byte[] { 0 }));
        byte[] iinf = FullBox("iinf", 0, 0, Concat(new byte[] { 0, 1 }, infe));
        byte[] ftyp = Box("ftyp", Concat(Encoding.ASCII.GetBytes("heic"), new byte[4], Encoding.ASCII.GetBytes("mif1heic")));

        byte[] metaDummy = FullBox("meta", 0, 0, Concat(hdlr, pitm, iinf, MakeIloc(0, (uint)mdatPayload.Length), iprp));
        uint dataOff = (uint)(ftyp.Length + metaDummy.Length + 8);
        byte[] meta = FullBox("meta", 0, 0, Concat(hdlr, pitm, iinf, MakeIloc(dataOff, (uint)mdatPayload.Length), iprp));
        byte[] mdat = Box("mdat", mdatPayload);
        return Concat(ftyp, meta, mdat);
    }

    private static void WriteParamArray(BinaryWriter hw, int nalType, byte[] data)
    {
        hw.Write((byte)(0x80 | nalType));
        WriteU16BE(hw, 1);
        WriteU16BE(hw, (ushort)data.Length);
        hw.Write(data);
    }

    private static byte[] MakeIloc(uint mdatDataOff, uint mdatLen)
    {
        using var ms = new MemoryStream();
        using var w = new BinaryWriter(ms);
        w.Write((byte)0x44); // offset_size=4, length_size=4
        w.Write((byte)0x00); // base_offset_size=0
        WriteU16BE(w, 1);    // item_count=1
        WriteU16BE(w, 1);    // item_ID=1
        WriteU16BE(w, 0);    // data_reference_index=0
        WriteU16BE(w, 1);    // extent_count=1
        WriteU32BE(w, mdatDataOff);
        WriteU32BE(w, mdatLen);
        return FullBox("iloc", 0, 0, ms.ToArray());
    }

    private static byte[] Box(string type, byte[] payload)
    {
        using var ms = new MemoryStream();
        using var w = new BinaryWriter(ms);
        WriteU32BE(w, (uint)(8 + payload.Length));
        w.Write(Encoding.ASCII.GetBytes(type));
        w.Write(payload);
        return ms.ToArray();
    }

    private static byte[] FullBox(string type, byte ver, uint flags, byte[] payload)
    {
        using var ms = new MemoryStream();
        using var w = new BinaryWriter(ms);
        WriteU32BE(w, (uint)(12 + payload.Length));
        w.Write(Encoding.ASCII.GetBytes(type));
        w.Write(ver);
        w.Write((byte)((flags >> 16) & 0xFF));
        w.Write((byte)((flags >> 8) & 0xFF));
        w.Write((byte)(flags & 0xFF));
        w.Write(payload);
        return ms.ToArray();
    }

    private static byte[] Concat(params byte[][] arrays)
    {
        using var ms = new MemoryStream();
        foreach (var a in arrays) ms.Write(a, 0, a.Length);
        return ms.ToArray();
    }

    private static byte[]? ReadSlice(FileStream fs, long offset, int length)
    {
        if (offset < 0 || length <= 0 || offset + length > fs.Length) return null;
        var buf = new byte[length];
        fs.Position = offset;
        return ReadExact(fs, buf, 0, length) == length ? buf : null;
    }

    private static int ReadExact(FileStream fs, byte[] buf, int offset, int count)
    {
        int total = 0;
        while (total < count)
        {
            int n = fs.Read(buf, offset + total, count - total);
            if (n <= 0) break;
            total += n;
        }
        return total;
    }

    private static void WriteU16BE(BinaryWriter w, ushort v) { w.Write((byte)(v >> 8)); w.Write((byte)v); }
    private static void WriteU32BE(BinaryWriter w, uint v) { w.Write((byte)(v >> 24)); w.Write((byte)(v >> 16)); w.Write((byte)(v >> 8)); w.Write((byte)v); }

    private static ushort ReadU16(byte[] b, int o, bool le)
        => le ? (ushort)(b[o] | (b[o + 1] << 8)) : (ushort)((b[o] << 8) | b[o + 1]);

    private static uint ReadU32(byte[] b, int o, bool le)
        => le
            ? (uint)(b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24))
            : (uint)((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]);
}
