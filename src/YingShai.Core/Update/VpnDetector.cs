using System.Net.NetworkInformation;

namespace YingShai.Core.Update;

/// <summary>
/// 轻量 VPN/代理环境探测：看有没有"已启用"的隧道类网卡。
/// 只做启发式判断，命中就优先直连 GitHub（用户确认：VPN 环境下直连更快更稳）。
/// </summary>
public static class VpnDetector
{
    private static readonly string[] Keywords =
    {
        "vpn", "tap-", "tap windows", "tun", "wireguard", "wintun", "openvpn",
        "clash", "v2ray", "shadowsocks", "sing-box", "trojan", "xray",
        "anyconnect", "globalprotect", "tailscale", "zerotier", "softether",
        "proxy", "tunnel", "utun", "wg"
    };

    public static bool IsVpnActive()
    {
        // 测试/排错用：强制走 VPN 分支（直连优先）
        if (Environment.GetEnvironmentVariable("YING_SHAI_FORCE_VPN") == "1") return true;
        try
        {
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                string d = (ni.Description + " " + ni.Name).ToLowerInvariant();
                foreach (var k in Keywords)
                {
                    // "wg" 太短，避免误伤正常网卡名，要求带分隔符
                    if (k == "wg" ? d.Contains("wg-") || d.Contains("wg ") : d.Contains(k))
                        return true;
                }
            }
        }
        catch { /* 探测失败就当没有 VPN */ }
        return false;
    }
}
