//
//  Settings.swift
//  Power Mode —— 用户偏好持久化
//
//  菜单栏 App 没有配置文件入口，偏好只在菜单里改。不落盘的话每次重启都要重设一遍，
//  对一个常驻后台的工具来说很烦人。存在 UserDefaults.standard（自动按 bundle id 隔离）。
//
//  枚举项一律存**字符串**而不是下标：风格列表将来若增删或重排，存下标会把用户的
//  选择悄悄换成另一个风格。
//

import Foundation

enum Settings {
    private static let defaults = UserDefaults.standard

    private enum Key {
        static let enabled = "enabled"
        static let presetName = "presetName"
        static let colorMode = "colorMode"
        static let fixedColorHex = "fixedColorHex"
        static let shapeMode = "shapeMode"
        static let pianoMelodyEnabled = "pianoMelodyEnabled"
        static let excludedBundleIDs = "excludedBundleIDs"
    }

    static var enabled: Bool {
        get { defaults.object(forKey: Key.enabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.enabled) }
    }

    /// 风格名。旧的配置里可能存着已被移除的「爆裂」，读不到就回落到第一个。
    static var presetName: String {
        get {
            let stored = defaults.string(forKey: Key.presetName) ?? ""
            return presets.contains { $0.name == stored } ? stored : (presets.first?.name ?? "")
        }
        set { defaults.set(newValue, forKey: Key.presetName) }
    }

    /// 旧的配置里可能存着已移除的「彩虹」，ColorMode 认不出来就回落到多彩，不必迁移。
    static var colorMode: ColorMode {
        get { ColorMode(rawValue: defaults.string(forKey: Key.colorMode) ?? "") ?? .colorful }
        set { defaults.set(newValue.rawValue, forKey: Key.colorMode) }
    }

    /// 固定色的十六进制（不带 #）。解析失败时用默认色，不让一个坏字符串把特效搞成黑色。
    static var fixedColorHex: String {
        get {
            let stored = defaults.string(forKey: Key.fixedColorHex) ?? ""
            return pmColor(fromHex: stored) != nil ? stored.uppercased() : pmDefaultFixedColorHex
        }
        set { defaults.set(newValue.uppercased(), forKey: Key.fixedColorHex) }
    }

    static var shapeMode: ShapeMode {
        get { ShapeMode(rawValue: defaults.string(forKey: Key.shapeMode) ?? "") ?? .dot }
        set { defaults.set(newValue.rawValue, forKey: Key.shapeMode) }
    }

    static var pianoMelodyEnabled: Bool {
        get { defaults.object(forKey: Key.pianoMelodyEnabled) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Key.pianoMelodyEnabled) }
    }

    /// 当前风格在 presets 里的下标（菜单勾选状态要用）
    static var presetIndex: Int {
        let name = presetName
        return presets.firstIndex { $0.name == name } ?? 0
    }
}

extension Settings {
    static func excludedBundleIDs(in defaults: UserDefaults = .standard) -> Set<String> {
        Set((defaults.stringArray(forKey: Key.excludedBundleIDs) ?? []).filter { !$0.isEmpty })
    }

    static func saveExcludedBundleIDs(_ ids: Set<String>, in defaults: UserDefaults = .standard) {
        defaults.set(ids.sorted(), forKey: Key.excludedBundleIDs)
    }
}
