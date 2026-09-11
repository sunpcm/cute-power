//
//  Particle.swift
//  Power Mode —— 粒子模型与迸发
//
//  物理模型与 POWERMODE 原版一致：每帧按初速度位移、受重力加速、透明度按 decay
//  指数衰减，透明度掉到阈值以下或飞出画布即回收。帧循环按真实 dt 推进（见
//  AppDelegate.tick），所以这里的速度单位是「px / 帧@60fps」。
//

import AppKit

struct Particle {
    var x: Double
    var y: Double
    var vx: Double
    var vy: Double
    var gravity: Double
    var decay: Double
    var alpha: Double
    var size: Double
    var color: NSColor
    /// 圆点用椭圆画，爱心用字形画
    var shape: ParticleShape = .dot
    /// 爱心是否实心（♥ / ♡）；圆点恒为 false
    var solid = false
    /// 爱心倾角(度)，0 表示摆正；圆点恒为 0
    var tilt: Double = 0
    /// 原地爆闪粒子：不参与位移
    var fixed = false
}

/// 一次迸发的上下文。拆出来是为了让 makeParticle 不必知道「当前是什么配色 / 形状策略」，
/// 调用方（AppDelegate）每次按键组装一份，粒子生成器保持纯粹。
struct BurstContext {
    /// 逐粒子取色，由调用方按配色模式给出
    let nextColor: () -> NSColor
    /// 本次迸发生效的形状（已经过 resolveShape 合并用户策略）
    let shape: ShapeMode
    /// 爱心里实心的占比
    let solidRatio: Double
}

func makeParticle(_ preset: Preset, at origin: CGPoint, _ ctx: BurstContext) -> Particle {
    let shape = pickShape(ctx.shape)
    let base = Double.random(in: preset.size)
    // 符号形状（爱心 / 星形 / ¥ / $）要够大才看得出轮廓：把不足下限的尺寸抬上来，
    // 并保留一点随机（heartMinSize ~ +heartMinSpan），免得整簇符号大小完全一样。
    let isGlyph = shape != .dot
    let size = (!isGlyph || base >= heartMinSize)
        ? base
        : heartMinSize + Double.random(in: 0...heartMinSpan)
    let isHeart = shape == .heart
    return Particle(
        x: Double(origin.x) + Double.random(in: -2...2),
        // 原版是 top: calc(-0.35em + y)，即从光标稍上方迸发
        y: Double(origin.y) - 6,
        vx: Double.random(in: preset.vx),
        vy: Double.random(in: preset.vy),
        gravity: preset.gravity,
        decay: min(0.995, preset.decay + Double.random(in: -0.005...0.005)),
        alpha: 1,
        size: size,
        color: ctx.nextColor(),
        shape: shape,
        solid: isHeart && Double.random(in: 0..<1) < ctx.solidRatio,
        // 倾角量化到 tiltStep 的整数倍，好让同一档倾角复用同一份字形路径。
        // 只有爱心需要随机倾角——星形/货币符号倾斜了反而难认，保持摆正。
        tilt: isHeart
            ? (Double.random(in: -heartTilt...heartTilt) / tiltStep).rounded() * tiltStep
            : 0
    )
}

/// 在锚点处生成一次迸发（主体粒子 + 该风格配置的爆闪粒子）。
///
/// `multiplier` 是连击加成倍率（≥1）：连击越高粒子越多、越猛，封顶后回落。
/// 只放大粒子数量与爆闪，不改变速度/重力/衰减这些手感参数，避免高连击时
/// 特效「变快变飘」失去可控性。
func spawnBurst(_ preset: Preset, at origin: CGPoint, _ ctx: BurstContext,
                multiplier: Double = 1) -> [Particle] {
    let count = Int((Double(Int.random(in: preset.count)) * multiplier).rounded())
    var result = (0..<max(1, count)).map { _ in makeParticle(preset, at: origin, ctx) }
    let flashCount = Int((Double(preset.flash) * multiplier).rounded())
    for _ in 0..<flashCount {
        var p = makeParticle(preset, at: origin, ctx)
        p.fixed = true
        p.x = Double(origin.x) + Double.random(in: -4...4)
        p.y = Double(origin.y) + Double.random(in: -4...2)
        p.size = Double.random(in: preset.size.lowerBound...(preset.size.upperBound + 2))
        // 爆闪是「压在插入符上的一团」，透明度压低一档，免得把正在打的字糊掉
        p.alpha = 0.45
        p.decay = min(p.decay, 0.88)
        result.append(p)
    }
    return result
}
