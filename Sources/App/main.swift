//
//  main.swift
//  Power Mode —— 入口
//
//  只有这一个文件是顶层代码（Swift 规定入口必须叫 main.swift）。测试目标会编译
//  Sources 下的其它文件，但**不会**编译本文件，它们自带自己的 main.swift 作入口。
//

import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)  // 只驻留菜单栏，不占 Dock
MenuBarController.installApplicationMenu()
let delegate = AppDelegate()
app.delegate = delegate
app.run()
