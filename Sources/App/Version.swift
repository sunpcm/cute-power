//
//  Version.swift
//  Power Mode —— 版本信息
//

import Foundation

/// 版本号直接读 bundle，不在源码里另抄一份——抄一份迟早会和 Info.plist 写歪。
/// 直接运行 Contents/MacOS 下的二进制时 Bundle.main 仍解析到 .app 包，所以照样读得到。
func appVersion() -> (short: String, build: String) {
    let info = Bundle.main.infoDictionary
    return (info?["CFBundleShortVersionString"] as? String ?? "未知",
            info?["CFBundleVersion"] as? String ?? "未知")
}

func versionTitle() -> String {
    let v = appVersion()
    return "版本 \(v.short)（构建 \(v.build)）"
}
