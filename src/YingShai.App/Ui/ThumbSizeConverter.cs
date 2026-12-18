using System.Globalization;
using System.Windows.Data;

namespace YingShai.App.Ui;

/// <summary>
/// 缩略图条自适应尺寸：条目高度 = 缩略图条高度 - 边距，宽度按 168:192 等比并取整像素。
/// ConverterParameter="h" 返回高度，"w" 返回宽度。
/// 虚拟化 + 帧针判定都用条目实际宽度计算，取整像素避免千张列表产生小数累积偏移。
/// </summary>
public sealed class ThumbSizeConverter : IMultiValueConverter
{
    public static double ComputeHeight(double listActualHeight)
    {
        if (double.IsNaN(listActualHeight) || listActualHeight <= 0) return 192.0;
        return Math.Round(Math.Clamp(listActualHeight - 12.0, 110.0, 380.0), 0);
    }

    public static double ComputeWidth(double listActualHeight)
    {
        double h = ComputeHeight(listActualHeight);
        return Math.Round(h * 168.0 / 192.0, 0);
    }

    public object Convert(object[] values, Type targetType, object? parameter, CultureInfo culture)
    {
        if (values.Length == 0 || values[0] is not double listH || double.IsNaN(listH))
            return parameter is string s0 && s0 == "w" ? 168.0 : 192.0;
        if (parameter is string s && s == "w") return ComputeWidth(listH);
        return ComputeHeight(listH);
    }

    public object[] ConvertBack(object value, Type[] targetTypes, object? parameter, CultureInfo culture)
        => throw new NotSupportedException();
}
