// 影·筛 / PhotoCull — 网络环境判断（用于更新源选择）
import Foundation

enum NetworkEnvironment {
    /// 是否检测到 VPN / 全局代理类默认路由。
    /// 常见 VPN 会把默认路由指到 utunN / ipsecN / pppN；普通 Wi-Fi 是 en0。
    static func isVPNLikely() -> Bool {
        let env = ProcessInfo.processInfo.environment
        if env["PHOTOCULL_FORCE_VPN"] == "1" { return true }
        if env["PHOTOCULL_FORCE_NO_VPN"] == "1" { return false }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/route")
        process.arguments = ["-n", "get", "default"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard let text = String(data: data, encoding: .utf8) else { return false }
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("interface:") else { continue }
                let iface = trimmed.replacingOccurrences(of: "interface:", with: "")
                    .trimmingCharacters(in: .whitespaces).lowercased()
                let prefixes = ["utun", "ipsec", "ppp", "tun", "tap"]
                return prefixes.contains(where: { iface.hasPrefix($0) })
            }
        } catch {
            return false
        }
        return false
    }
}
