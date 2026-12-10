using System.Globalization;
using System.Windows.Data;

namespace YingShai.App.Ui;

/// <summary>
/// 缩略图条自适应尺寸：条目高度 = 缩略图条高度 - 边距，宽度按 168:192 等比。
/// ConverterParameter="h" 返回高度，"w" 返回宽度。
/// 虚拟化 + 帧针判定都用条目实际宽度计算，所以三个尺寸必须始终等比。
/// </summary>
public sealed class ThumbSizeConverter : IMultiValueConverter
{
    public object Convert(object[] values, Type targetType, object? parameter, CultureInfo culture)
    {
        if (values.Length == 0 || values[0] is not double listH || double.IsNaN(listH)) return 192.0;
        // 留出上下边距与横向滚动条
        double h = Math.Clamp(listH - 12.0, 110.0, 380.0);
        if (parameter is string s && s == "w") return Math.Round(h * 168.0 / 192.0, 1);
        return Math.Round(h, 1);
    }

    public object[] ConvertBack(object value, Type[] targetTypes, object? parameter, CultureInfo culture)
        => throw new NotSupportedException();
}
