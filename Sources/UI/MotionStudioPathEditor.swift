import SwiftUI

struct MotionStudioPathEditor: View {
    @Binding var path: MotionPath
    @Binding var positionEasing: MotionPositionEasing
    let theme: MotionStudioTheme
    let onEditingChanged: (Bool) -> Void

    @State private var activeAnchor: PathAnchor = .end
    @State private var activeDrag: PathDrag?

    private let coordinateSpaceName = "cute-power-path-board"

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("运动路径")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.ink)
                Spacer()
                Text("正 x → · 正 y ↓ · pt")
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .foregroundColor(theme.secondaryInk)
            }

            HStack(spacing: 5) {
                presetButton(.stationary, title: "静止")
                presetButton(.rise, title: "上浮")
                presetButton(.arc, title: "弧线")
                Spacer(minLength: 1)
                ForEach(PathAnchor.allCases, id: \.self) { anchor in
                    Button(anchor.shortTitle) {
                        activeAnchor = anchor
                    }
                    .buttonStyle(
                        PathAnchorButtonStyle(
                            theme: theme,
                            color: color(for: anchor),
                            isSelected: activeAnchor == anchor
                        )
                    )
                    .help("选择并拖动\(anchor.title)")
                }
            }

            GeometryReader { proxy in
                let metrics = PathBoardMetrics(size: proxy.size)

                ZStack {
                    Canvas { context, _ in
                        drawBoard(
                            in: &context,
                            metrics: metrics
                        )
                    }
                    .background(theme.raised.opacity(0.58))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                    ForEach(PathAnchor.allCases, id: \.self) { anchor in
                        dragHandle(
                            anchor,
                            metrics: metrics
                        )
                    }

                    if pathsNearlyCoincide {
                        VStack {
                            Spacer()
                            Text("三个点重合时，用上方按钮切换控制点")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundColor(theme.secondaryInk)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(theme.raised.opacity(0.92))
                                .clipShape(Capsule())
                                .padding(.bottom, 7)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: coordinateSpaceName)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(theme.border, lineWidth: 1)
                )
            }
            .frame(height: 226)

            HStack(spacing: 5) {
                coordinateField(.start)
                coordinateField(.control)
                coordinateField(.end)
            }

            HStack {
                Text("位置缓动")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.ink)
                Spacer()
                Picker("位置缓动", selection: Binding(
                    get: { positionEasing },
                    set: { value in
                        finishMotionStudioFieldEditing()
                        positionEasing = value
                    }
                )) {
                    Text("线性").tag(MotionPositionEasing.linear)
                    Text("缓入").tag(MotionPositionEasing.easeIn)
                    Text("缓出").tag(MotionPositionEasing.easeOut)
                    Text("缓入缓出").tag(MotionPositionEasing.easeInOut)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("位置缓动")
            }

            Text("只改变沿路径移动的快慢，不改变路径形状、透明度或缩放。")
                .font(.system(size: 9))
                .foregroundColor(theme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func presetButton(_ preset: MotionPath, title: String) -> some View {
        Button(title) {
            finishMotionStudioFieldEditing()
            path = preset
            notifyEdit()
        }
        .buttonStyle(PathPresetButtonStyle(theme: theme))
    }

    private func dragHandle(
        _ anchor: PathAnchor,
        metrics: PathBoardMetrics
    ) -> some View {
        let point = self.point(for: anchor)
        let position = metrics.screenPoint(for: point)
        let isActive = activeAnchor == anchor

        return ZStack {
            Circle()
                .fill(theme.raised)
            Circle()
                .fill(color(for: anchor))
                .padding(isActive ? 5 : 7)
            Text(anchor.handleTitle)
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundColor(.white)
        }
        .frame(width: isActive ? 30 : 24, height: isActive ? 30 : 24)
        .overlay(
            Circle()
                .stroke(
                    isActive ? color(for: anchor) : theme.raised,
                    lineWidth: isActive ? 3 : 2
                )
        )
        .shadow(color: .black.opacity(isActive ? 0.20 : 0.08), radius: 3, y: 1)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpaceName))
                .onChanged { value in
                    activeAnchor = anchor
                    let origin: MotionPoint
                    if let activeDrag, activeDrag.anchor == anchor {
                        origin = activeDrag.origin
                    } else {
                        finishMotionStudioFieldEditing()
                        origin = self.point(for: anchor)
                        activeDrag = PathDrag(anchor: anchor, origin: origin)
                        onEditingChanged(true)
                    }
                    setPoint(
                        anchor,
                        to: draggedPoint(
                            origin: origin,
                            translation: value.translation,
                            metrics: metrics
                        )
                    )
                }
                .onEnded { value in
                    let origin: MotionPoint
                    if let activeDrag, activeDrag.anchor == anchor {
                        origin = activeDrag.origin
                    } else {
                        origin = point
                    }
                    setPoint(
                        anchor,
                        to: draggedPoint(
                            origin: origin,
                            translation: value.translation,
                            metrics: metrics
                        )
                    )
                    activeDrag = nil
                    onEditingChanged(false)
                }
        )
        .position(position)
        .zIndex(isActive ? 2 : 1)
        .accessibilityLabel("\(anchor.title)控制点")
        .accessibilityValue(
            String(
                format: "x %.0f pt，y %.0f pt",
                point.x,
                point.y
            )
        )
    }

    private func draggedPoint(
        origin: MotionPoint,
        translation: CGSize,
        metrics: PathBoardMetrics
    ) -> MotionPoint {
        let originOnBoard = metrics.screenPoint(for: origin)
        let translated = CGPoint(
            x: originOnBoard.x + translation.width,
            y: originOnBoard.y + translation.height
        )
        return metrics.motionPoint(for: translated)
    }

    private func drawBoard(
        in context: inout GraphicsContext,
        metrics: PathBoardMetrics
    ) {
        var grid = Path()
        for step in -4...4 {
            let ratio = Double(step) / 4.0
            let verticalX = metrics.center.x + metrics.radius * ratio
            grid.move(to: CGPoint(x: verticalX, y: metrics.center.y - metrics.radius))
            grid.addLine(to: CGPoint(x: verticalX, y: metrics.center.y + metrics.radius))

            let horizontalY = metrics.center.y + metrics.radius * ratio
            grid.move(to: CGPoint(x: metrics.center.x - metrics.radius, y: horizontalY))
            grid.addLine(to: CGPoint(x: metrics.center.x + metrics.radius, y: horizontalY))
        }
        context.stroke(grid, with: .color(theme.border.opacity(0.45)), lineWidth: 0.7)

        var axes = Path()
        axes.move(to: CGPoint(x: metrics.center.x - metrics.radius, y: metrics.center.y))
        axes.addLine(to: CGPoint(x: metrics.center.x + metrics.radius, y: metrics.center.y))
        axes.move(to: CGPoint(x: metrics.center.x, y: metrics.center.y - metrics.radius))
        axes.addLine(to: CGPoint(x: metrics.center.x, y: metrics.center.y + metrics.radius))
        context.stroke(
            axes,
            with: .color(theme.secondaryInk.opacity(0.52)),
            style: StrokeStyle(lineWidth: 1, dash: [3, 4])
        )

        let start = metrics.screenPoint(for: path.start)
        let control = metrics.screenPoint(for: path.control)
        let end = metrics.screenPoint(for: path.end)

        var guides = Path()
        guides.move(to: start)
        guides.addLine(to: control)
        guides.addLine(to: end)
        context.stroke(
            guides,
            with: .color(theme.secondaryInk.opacity(0.62)),
            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
        )

        var curve = Path()
        curve.move(to: start)
        curve.addQuadCurve(to: end, control: control)
        context.stroke(
            curve,
            with: .color(theme.amber),
            style: StrokeStyle(lineWidth: 2.3, lineCap: .round)
        )

        let origin = metrics.screenPoint(for: MotionPoint(x: 0, y: 0))
        context.stroke(
            Path(ellipseIn: CGRect(
                x: origin.x - 3,
                y: origin.y - 3,
                width: 6,
                height: 6
            )),
            with: .color(theme.ink),
            lineWidth: 1
        )

        context.draw(
            Text("−160")
                .font(.system(size: 7, design: .monospaced))
                .foregroundColor(theme.secondaryInk),
            at: CGPoint(x: metrics.center.x - metrics.radius, y: metrics.center.y + 10),
            anchor: .top
        )
        context.draw(
            Text("+160")
                .font(.system(size: 7, design: .monospaced))
                .foregroundColor(theme.secondaryInk),
            at: CGPoint(x: metrics.center.x + metrics.radius, y: metrics.center.y + 10),
            anchor: .top
        )
    }

    private func coordinateField(_ anchor: PathAnchor) -> some View {
        return VStack(alignment: .leading, spacing: 3) {
            Text(anchor.title)
                .font(.system(size: 8, weight: .medium))
                .foregroundColor(theme.secondaryInk)
            HStack(spacing: 3) {
                coordinateField(
                    label: "X",
                    anchor: anchor,
                    binding: coordinateBinding(anchor, .x)
                )
                coordinateField(
                    label: "Y",
                    anchor: anchor,
                    binding: coordinateBinding(anchor, .y)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func coordinateField(
        label: String,
        anchor: PathAnchor,
        binding: Binding<Double>
    ) -> some View {
        HStack(spacing: 2) {
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundColor(color(for: activeAnchor).opacity(0.78))
            MotionStudioNumericField(
                value: binding,
                range: MotionPoint.coordinateRange,
                accessibilityName: "\(anchor.title) \(label)",
                unit: "pt"
            )
            .frame(minWidth: 34, maxWidth: .infinity)
            .frame(height: 20)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(theme.raised)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(theme.border, lineWidth: 0.7)
        )
    }

    private var pathsNearlyCoincide: Bool {
        func near(_ lhs: MotionPoint, _ rhs: MotionPoint) -> Bool {
            abs(lhs.x - rhs.x) < 3 && abs(lhs.y - rhs.y) < 3
        }
        return near(path.start, path.control)
            && near(path.control, path.end)
    }

    private func coordinateBinding(
        _ anchor: PathAnchor,
        _ coordinate: PathCoordinate
    ) -> Binding<Double> {
        Binding(
            get: {
                switch coordinate {
                case .x: return point(for: anchor).x
                case .y: return point(for: anchor).y
                }
            },
            set: { value in
                var point = self.point(for: anchor)
                switch coordinate {
                case .x: point.x = value
                case .y: point.y = value
                }
                setPoint(anchor, to: point)
                notifyEdit()
            }
        )
    }

    private func point(for anchor: PathAnchor) -> MotionPoint {
        switch anchor {
        case .start: return path.start
        case .control: return path.control
        case .end: return path.end
        }
    }

    private func setPoint(_ anchor: PathAnchor, to point: MotionPoint) {
        let range = MotionPoint.coordinateRange
        let clamped = MotionPoint(
            x: min(max(point.x.isFinite ? point.x : 0, range.lowerBound), range.upperBound),
            y: min(max(point.y.isFinite ? point.y : 0, range.lowerBound), range.upperBound)
        )
        switch anchor {
        case .start:
            path = MotionPath(start: clamped, control: path.control, end: path.end)
        case .control:
            path = MotionPath(start: path.start, control: clamped, end: path.end)
        case .end:
            path = MotionPath(start: path.start, control: path.control, end: clamped)
        }
    }

    private func notifyEdit() {
        onEditingChanged(true)
        DispatchQueue.main.async {
            onEditingChanged(false)
        }
    }

    private func color(for anchor: PathAnchor) -> Color {
        switch anchor {
        case .start: return theme.success
        case .control: return theme.amber
        case .end: return theme.warning
        }
    }


}

private enum PathAnchor: CaseIterable, Hashable {
    case start
    case control
    case end

    var title: String {
        switch self {
        case .start: return "起点"
        case .control: return "控制点"
        case .end: return "终点"
        }
    }

    var shortTitle: String {
        switch self {
        case .start: return "起"
        case .control: return "控"
        case .end: return "终"
        }
    }

    var handleTitle: String {
        switch self {
        case .start: return "S"
        case .control: return "C"
        case .end: return "E"
        }
    }
}

private struct PathDrag {
    let anchor: PathAnchor
    let origin: MotionPoint
}

private enum PathCoordinate {
    case x
    case y
}

private struct PathBoardMetrics {
    let size: CGSize
    let side: CGFloat
    let radius: CGFloat
    let center: CGPoint

    init(size: CGSize) {
        self.size = size
        self.side = max(1, min(size.width, size.height))
        self.radius = max(1, (side - 50) / 2)
        self.center = CGPoint(
            x: size.width / 2,
            y: size.height / 2
        )
    }

    func screenPoint(for point: MotionPoint) -> CGPoint {
        let range = MotionPoint.coordinateRange
        let width = range.upperBound - range.lowerBound
        let xRatio = (point.x - range.lowerBound) / width
        let yRatio = (point.y - range.lowerBound) / width
        return CGPoint(
            x: center.x - radius + radius * 2 * xRatio,
            y: center.y - radius + radius * 2 * yRatio
        )
    }

    func motionPoint(for location: CGPoint) -> MotionPoint {
        let range = MotionPoint.coordinateRange
        let width = range.upperBound - range.lowerBound
        let x = center.x - radius
        let y = center.y - radius
        let xRatio = min(max((location.x - x) / (radius * 2), 0), 1)
        let yRatio = min(max((location.y - y) / (radius * 2), 0), 1)
        return MotionPoint(
            x: range.lowerBound + width * xRatio,
            y: range.lowerBound + width * yRatio
        )
    }
}

private struct PathPresetButtonStyle: ButtonStyle {
    let theme: MotionStudioTheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 9, weight: .medium))
            .foregroundColor(theme.ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(theme.raised.opacity(configuration.isPressed ? 0.66 : 1))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(theme.border, lineWidth: 0.8))
    }
}

private struct PathAnchorButtonStyle: ButtonStyle {
    let theme: MotionStudioTheme
    let color: Color
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(isSelected ? Color.white : color)
            .frame(width: 21, height: 21)
            .background(isSelected ? color : color.opacity(0.10))
            .clipShape(Circle())
            .overlay(
                Circle().stroke(
                    color.opacity(configuration.isPressed ? 0.55 : 0.85),
                    lineWidth: 1
                )
            )
    }
}
