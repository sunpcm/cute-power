import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LocalThemeLibraryView: View {
    typealias Item = LocalThemeLibrary.Item
    @ObservedObject var model: LocalThemeLibraryModel
    @Environment(\.colorScheme) private var scheme
    @State private var naming: Naming?
    @State private var deletion: Item?

    private var dark: Bool { scheme == .dark }
    private var paper: Color {
        dark ? Color(red: 0.13, green: 0.12, blue: 0.12) : Color(red: 1, green: 0.976, blue: 0.93)
    }
    private var card: Color { dark ? Color.white.opacity(0.07) : .white }
    private var amber: Color {
        dark ? Color(red: 1, green: 0.74, blue: 0.34) : Color(red: 0.62, green: 0.32, blue: 0.05)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "pawprint.fill").font(.title).foregroundColor(amber)
                Text("我的主题").font(.system(size: 22, weight: .semibold, design: .rounded))
                Spacer()
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("刷新主题库").accessibilityLabel("刷新主题库")
                Button("导入…", action: openFile)
                Button("另存当前作品…") { naming = .save }
                    .buttonStyle(.borderedProminent).tint(Color(red: 0.67, green: 0.34, blue: 0.09))
            }
            .padding(.horizontal, 20).frame(height: 66)
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 246)
                Divider()
                if let item = model.selection {
                    details(item)
                } else {
                    Text(emptyHint).foregroundColor(.secondary).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            footer
        }
        .background(paper)
        .sheet(item: $naming) { request in
            NameForm(request: request, model: model)
        }
        .alert(item: $deletion) { item in
            Alert(title: Text("删除「\(item.name)」？"),
                  message: Text("将从本机永久删除这份主题和它的素材。当前作品和其他副本不受影响。"),
                  primaryButton: .destructive(Text("删除")) { model.deleteConfirmed(item) },
                  secondaryButton: .cancel(Text("取消")))
        }
    }

    private var emptyHint: String {
        switch model.filter {
        case .favorites: return "还没有收藏。\n在「全部」中选择主题，点击爱心即可收藏。"
        case .recent: return "还没有使用记录。\n应用过的主题会按时间显示在这里。"
        case .backups: return "切换主题前，未另存的作品会自动备份。\n最多保留 5 份，收藏或重命名可永久保留。"
        case .all: return "暂时无法读取主题库，请检查磁盘或权限后刷新。"
        }
    }

    private var sidebar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(LocalThemeLibraryModel.Filter.allCases, id: \.self) { filter in
                    let selected = model.filter == filter
                    Button { model.setFilter(filter) } label: {
                        Text(filter.rawValue)
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                            .frame(width: filter == .recent ? 66 : 47, height: 26)
                            .background(selected ? card : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3).background(Color.primary.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .contain).accessibilityLabel("显示范围")
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        if model.filter == .all {
                            section("本机作品", model.catalog.items.filter { $0.id.isSaved && !$0.automatic })
                            section("自动备份 · 最近 5 份", model.catalog.items.filter(\.automatic))
                            section("内置主题", model.catalog.items.filter { !$0.id.isSaved })
                        } else {
                            rows(model.visibleItems)
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                }
                .onChange(of: model.selection?.id) { id in
                    if let id { reader.scrollTo(id) }
                }
            }
        }
        .padding(.top, 14)
        .background(card.opacity(0.65))
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [Item]) -> some View {
        if !items.isEmpty {
            Text(title).font(.caption.weight(.semibold)).foregroundColor(.secondary)
                .padding(.leading, 9).padding(.top, 6)
            rows(items)
        }
    }

    private func rows(_ items: [Item]) -> some View {
        ForEach(items) { item in
            let selected = model.selection?.id == item.id
            Button { model.select(item) } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol(item)).frame(width: 16).foregroundColor(amber)
                    VStack(alignment: .leading, spacing: 3) {
                        if item.automatic {
                            Text("自动备份").font(.system(size: 12, weight: .medium))
                            Text(item.name.dropFirst("自动备份 ".count))
                                .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                        } else {
                            Text(item.name).font(.system(size: 13, weight: .medium))
                                .lineLimit(1).truncationMode(.middle)
                        }
                        if model.filter == .recent, let date = item.lastUsed {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if item.favorite { Image(systemName: "heart.fill").foregroundColor(.pink) }
                }
                .padding(.horizontal, 10).frame(minHeight: 38)
                .background(selected ? amber.opacity(0.16) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).id(item.id).help(item.name)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private func symbol(_ item: Item) -> String {
        switch item.id {
        case .original: return "pawprint.fill"
        case .preset(.doublePaw): return "pawprint"
        case .preset(.stardust): return "star.fill"
        case .preset(.comboFirework): return "sparkles"
        case .saved: return item.automatic ? "clock.arrow.circlepath" : "photo.on.rectangle"
        }
    }

    private func details(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(item.name).font(.title2.weight(.semibold)).lineLimit(1).help(item.name)
                Spacer(minLength: 0)
                Button { model.toggleFavorite(item) } label: {
                    Label(item.favorite ? "取消收藏" : "收藏", systemImage: item.favorite ? "heart.fill" : "heart")
                        .foregroundColor(item.favorite ? .pink : .primary)
                }
            }
            Text(summary(item)).font(.callout).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let snapshot = model.preview {
                ForEach(MotionPart.allCases, id: \.self) { part in
                    group(part, snapshot)
                }
            } else if let error = model.previewError {
                Text("无法预览这份主题。\n\(error)").foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("正在读取图层…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 8) {
                Button("复制…") { naming = .copy(item) }.disabled(model.preview == nil)
                if item.id.isSaved {
                    Button("重命名…") { naming = .rename(item) }
                    Button("删除…", role: .destructive) { deletion = item }
                }
                Button("导出…") { exportFile(item) }.disabled(model.preview == nil)
                Spacer(minLength: 0)
                Button(item.id == .original ? "恢复原版" : "应用主题") { model.applySelected() }
                    .buttonStyle(.borderedProminent).tint(Color(red: 0.67, green: 0.34, blue: 0.09))
                    .disabled(model.preview == nil)
            }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func summary(_ item: Item) -> String {
        switch item.id {
        case .original: return "经典金色爪印与黑猫探头。恢复原版会替换当前作品，保留库中所有手动保存的主题。"
        case .preset(let preset): return preset.summary
        case .saved:
            return item.automatic ? "切换前自动保存。收藏或重命名即可永久保留，复制也能另存一份。"
                : "应用后可在动效工作台继续编辑。修改不会影响库中的原件。"
        }
    }

    private func group(_ part: MotionPart, _ snapshot: LocalThemeLibrary.Snapshot) -> some View {
        let layers = snapshot.settings.layers(for: part)
        let frames = layers.reduce(0) { $0 + $1.frames.count }
        let title = part == .paw ? "爪印" : "猫头"
        let seconds = String(format: "%.2f 秒", snapshot.settings.sceneDuration(for: part))
        return VStack(spacing: 3) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text("\(layers.count) 层" + (frames == 0 ? "" : " · PNG \(frames) 帧") + " · " + seconds)
                    .font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            Canvas { context, size in
                let width = min(112, size.width / CGFloat(layers.count))
                let edge = min(84, width * 0.84, size.height * 0.92)
                let left = (size.width - width * CGFloat(layers.count)) / 2
                context.withCGContext { cg in
                    for (index, layer) in layers.enumerated() {
                        let x = left + (CGFloat(index) + 0.5) * width
                        let y = size.height / 2
                        let image = snapshot.images[layer.id]
                        if part == .paw {
                            HeiziArtwork.drawPaw(in: cg, center: CGPoint(x: x, y: y), size: edge * 0.82,
                                                rotation: 0, opacity: 1, image: image)
                        } else {
                            let rect = CGRect(x: x - edge / 2, y: y - edge / 2, width: edge, height: edge)
                            HeiziArtwork.drawPeek(in: cg, rect: rect, progress: 0.5, opacity: 1, image: image)
                        }
                    }
                }
            }
            .frame(minHeight: 32)
            .accessibilityLabel("\(title)图层缩略图，按图层顺序排列，序列展示首帧")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(card).clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var footer: some View {
        let count = model.catalog.unreadable
        let note = count > 0 ? "有 \(count) 项记录无法读取，原文件已保留。" : "仅保存在本机 · 图层按顺序预览，PNG 序列展示首帧。"
        return HStack {
            Text(model.message ?? note).font(.callout).lineLimit(2)
                .foregroundColor(model.isError || (count > 0 && model.message == nil) ? amber : .secondary)
                .help(model.message ?? note)
            Spacer()
            if model.message != nil {
                Button { model.notify() } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.plain).accessibilityLabel("关闭提示")
            }
        }
        .padding(.horizontal, 18).frame(height: 46)
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.title = "导入到我的主题"
        panel.allowedContentTypes = [UTType(filenameExtension: "cutepower") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        naming = .importFile(url)
    }

    private func exportFile(_ item: Item) {
        let panel = NSSavePanel()
        panel.title = "导出可编辑主题"
        panel.nameFieldStringValue = item.name + ".cutepower"
        panel.allowedContentTypes = [UTType(filenameExtension: "cutepower") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.export(item, to: url)
    }

    private enum Naming: Identifiable {
        case save, importFile(URL), copy(Item), rename(Item)
        var id: String { title }
        var title: String {
            switch self {
            case .save: return "另存当前作品"
            case .importFile: return "导入主题"
            case .copy: return "复制主题"
            case .rename: return "重命名"
            }
        }

        var suggestion: String {
            switch self {
            case .save: return "我的新主题"
            case .importFile(let url): return String(url.deletingPathExtension().lastPathComponent.prefix(40))
            case .copy(let item): return String(item.name.prefix(36)) + " 副本"
            case .rename(let item): return item.name
            }
        }
    }

    private struct NameForm: View {
        let request: Naming
        let model: LocalThemeLibraryModel
        @Environment(\.dismiss) private var dismiss
        @State private var name = ""
        @State private var error: String?
        @FocusState private var focused: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text(request.title).font(.title2.weight(.semibold))
                TextField("主题名称", text: $name).focused($focused).textFieldStyle(.roundedBorder)
                Text(error ?? "最多 40 个字。同名作品也会独立保存。")
                    .foregroundColor(error == nil ? .secondary : .red).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("确定", action: submit).keyboardShortcut(.defaultAction)
                }
            }
            .padding(22).frame(width: 360)
            .onAppear { name = request.suggestion; focused = true }
        }

        private func submit() {
            do {
                let name = try LocalThemeLibrary.checkedName(name)
                switch request {
                case .save: try model.saveCurrent(name: name)
                case .importFile(let url): try model.importFile(url, name: name)
                case .copy(let item): try model.duplicate(item, name: name)
                case .rename(let item): try model.rename(item, name: name)
                }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
