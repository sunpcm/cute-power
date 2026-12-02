import SwiftUI

/// One independently optional track. The backing layer always receives either
/// nil (original effect) or four valid, linearly interpolated keyframes.
struct MotionStudioKeyframeEditor: View {
    let title: String
    let maximumValue: Double
    let initialFrames: [MotionKeyframe]
    @Binding var frames: [MotionKeyframe]?
    let theme: MotionStudioTheme

    static let defaultOpacity = [
        MotionKeyframe(time: 0, value: 0),
        MotionKeyframe(time: 1.0 / 3, value: 1),
        MotionKeyframe(time: 2.0 / 3, value: 1),
        MotionKeyframe(time: 1, value: 0)
    ]

    static let defaultScale = [
        MotionKeyframe(time: 0, value: 1),
        MotionKeyframe(time: 1.0 / 3, value: 1),
        MotionKeyframe(time: 2.0 / 3, value: 1),
        MotionKeyframe(time: 1, value: 1)
    ]

    private var removalNotice: String {
        "关闭会移除本层这四个关键帧，恢复原动效的\(title)。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("自定义\(title)", isOn: Binding(
                get: { frames != nil },
                set: { enabled in
                    // Submit a pending edit in either track before changing its identity.
                    finishMotionStudioFieldEditing()
                    if enabled {
                        if frames == nil { frames = initialFrames }
                    } else {
                        frames = nil
                    }
                }
            ))
            .toggleStyle(.switch)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(theme.ink)
            .accessibilityLabel("自定义\(title)")
            .accessibilityHint(removalNotice)

            Text(removalNotice)
                .font(.system(size: 9))
                .foregroundColor(theme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)

            if let frames, frames.count == 4 {
                HStack(spacing: 8) {
                    Text("关键帧")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("时间 (%)")
                        .frame(width: 92)
                    Text("\(title) (%)")
                        .frame(width: 92)
                }
                .font(.system(size: 9, weight: .medium))
                .foregroundColor(theme.secondaryInk)
                .accessibilityHidden(true)

                ForEach(0..<4, id: \.self) { index in
                    keyframeRow(index, frame: frames[index])
                }
            }
        }
        .padding(8)
        .background(theme.raised.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func keyframeRow(_ index: Int, frame: MotionKeyframe) -> some View {
        HStack(spacing: 8) {
            Text("第 \(index + 1) 帧")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                if index == 0 || index == 3 {
                    Text(index == 0 ? "0" : "100")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(theme.secondaryInk)
                        .accessibilityLabel("\(title)第\(index + 1)帧时间")
                        .accessibilityValue(index == 0 ? "0%，固定" : "100%，固定")
                } else {
                    MotionStudioNumericField(
                        value: percentageBinding(index, frame: frame, isTime: true),
                        range: 0...100,
                        accessibilityName: "\(title)第\(index + 1)帧时间",
                        unit: "%"
                    )
                }
            }
            .frame(width: 92, height: 22)

            MotionStudioNumericField(
                value: percentageBinding(index, frame: frame, isTime: false),
                range: 0...(maximumValue * 100),
                accessibilityName: "\(title)第\(index + 1)帧数值",
                unit: "%"
            )
            .frame(width: 92, height: 22)
        }
    }

    private func percentageBinding(
        _ index: Int, frame: MotionKeyframe, isTime: Bool
    ) -> Binding<Double> {
        Binding(
            get: {
                let current = frames.flatMap { $0.count == 4 ? $0[index] : nil } ?? frame
                return (isTime ? current.time : current.value) * 100
            },
            set: { percentage in
                // Re-read rather than overwrite an array captured by a previous render.
                guard let current = frames,
                      let edited = Self.editedFrames(current, index: index, percentage: percentage,
                                                     isTime: isTime, maximumValue: maximumValue) else { return }
                frames = edited
            }
        )
    }

    /// Validate the edit against the live neighbours, not rounded UI text.
    /// nil means no valid change (including an unchanged value).
    static func editedFrames(
        _ frames: [MotionKeyframe], index: Int, percentage: Double,
        isTime: Bool, maximumValue: Double
    ) -> [MotionKeyframe]? {
        guard frames.count == 4, frames.indices.contains(index), percentage.isFinite else { return nil }
        var current = frames
        let normalized = percentage / 100
        let old = current[index]
        if isTime {
            guard index == 1 || index == 2,
                  normalized > current[index - 1].time,
                  normalized < current[index + 1].time,
                  normalized != old.time else { return nil }
            current[index] = MotionKeyframe(time: normalized, value: old.value)
        } else {
            let value = min(max(normalized, 0), maximumValue)
            guard value != old.value else { return nil }
            current[index] = MotionKeyframe(time: old.time, value: value)
        }
        return current
    }
}
