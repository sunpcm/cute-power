//
//  OverlayWindow.swift
//  Power Mode —— 叠加层窗口与画布
//
//  每块屏幕一个窗口：单窗口跨屏在「缩放不同的显示器」上会有坐标问题，
//  而且窗口只能隶属于一块屏幕。
//

import AppKit

/// 全屏透明画布。
///
/// isFlipped = true 让 y 轴向下，和原版物理模型（重力为正、向上为负）保持一致。
/// 代价是 Core Graphics 的字形路径在 flipped 视图里会倒过来，由 ParticleRenderer
/// 按 flipped 标志补偿。
final class ParticleView: NSView {
    var particles: [Particle] = []

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // 不清空背景：窗口本身透明，重绘时上层粒子会盖掉下面的残影。
        // AppKit 已经把绘制裁剪到 dirtyRect，这里不必自己再过一遍。
        ParticleRenderer.draw(particles, in: ctx, flipped: isFlipped)
    }
}

/// 鼠标穿透、不抢焦点的置顶窗口
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
