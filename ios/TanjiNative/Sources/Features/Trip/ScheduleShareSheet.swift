import SwiftUI
import UIKit

/// 行程分享图：版面、渲染和预览弹层（对应 Web 版 `src/app/share-image.js`）。
///
/// Web 版用 canvas 画一张 PNG、先预览再「分享 / 保存图片」；原生用 `ImageRenderer` 渲染同一张版面。
/// 不含金额；筛了账号时只画当前账号的单（调用方传进来的订单已经是筛过的）。

// MARK: - 版面

/// 分享图的版面：固定 1080pt 宽，高度随当天单数增长。
///
/// 尺寸、字号、颜色照 Web 版 canvas 的数值搬过来，并且全部写死：这张图是发出去给别人看的，
/// 不能跟着系统的深色模式、文字大小变。所以这里不用 `Theme.body` 和 `Theme` 的动态色。
struct ScheduleShareCard: View {
    let day: String
    let orders: [Order]

    static let width: CGFloat = 1080
    private static let headHeight: CGFloat = 212
    private static let rowHeight: CGFloat = 112
    private static let rowGap: CGFloat = 18
    private static let pad: CGFloat = 56

    private static let paper = Color(hex: "#F4F1E8")
    private static let hero = Color(hex: "#17352F")
    private static let card = Color(hex: "#FFFCF6")
    private static let ink = Color(hex: "#17352F")
    private static let sub = Color(hex: "#7B837B")
    private static let brand = Color(hex: "#E9683C")

    /// 整张图的高度：没有单的那天也留一行写「今天不排片」。
    static func height(orderCount: Int) -> CGFloat {
        240 + CGFloat(max(orderCount, 1)) * (rowHeight + rowGap) + 110
    }

    /// 某一天的订单，按预约时间升序。
    static func orders(onDay day: String, in orders: [Order]) -> [Order] {
        orders.filter { $0.appt.hasPrefix(day) }.sorted { $0.appt < $1.appt }
    }

    /// 'YYYY-MM-DD' → 「2026年12月12日 周六」。
    static func dateTitle(_ day: String) -> String {
        let parts = day.split(separator: "-")
        guard parts.count == 3 else { return day }
        return "\(parts[0])年\(Int(parts[1]) ?? 0)月\(Int(parts[2]) ?? 0)日 周\(Format.dowOf(day))"
    }

    var body: some View {
        let list = ScheduleShareCard.orders(onDay: day, in: orders)
        VStack(alignment: .leading, spacing: 0) {
            header(count: list.count)
            VStack(alignment: .leading, spacing: Self.rowGap) {
                if list.isEmpty {
                    Text("今天不排片，给自己留点余量。")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(Self.sub)
                        .frame(height: Self.rowHeight, alignment: .leading)
                } else {
                    ForEach(list) { order in
                        row(order)
                    }
                }
            }
            .padding(.horizontal, Self.pad)
            .padding(.top, 28)
            Text("由「探记」生成 · 不含金额信息")
                .font(.system(size: 24))
                .foregroundStyle(Self.sub)
                .padding(.leading, Self.pad)
                .padding(.top, 14)
            Spacer(minLength: 0)
        }
        .frame(width: Self.width,
               height: ScheduleShareCard.height(orderCount: list.count),
               alignment: .top)
        .background(Self.paper)
    }

    private func header(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("探记 · 拍摄行程")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
            Text(ScheduleShareCard.dateTitle(day))
                .font(.system(size: 58, weight: .heavy))
                .foregroundStyle(.white)
            Text(count == 0 ? "当天暂无拍摄安排" : "\(count) 个拍摄安排")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(.horizontal, Self.pad)
        .padding(.bottom, 16)
        .frame(width: Self.width, height: Self.headHeight, alignment: .bottomLeading)
        .background(Self.hero)
    }

    private func row(_ order: Order) -> some View {
        HStack(spacing: 0) {
            Text(Format.fmtHM(order.appt))
                .font(.system(size: 40, weight: .heavy))
                .foregroundStyle(Self.brand)
                .frame(width: 126, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                Text(order.store)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Self.ink)
                    .lineLimit(1)
                HStack(spacing: 28) {
                    Text("● \(Logic.workOf(order))")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Self.workColor(Logic.workOf(order)))
                    Text(order.cat)
                        .font(.system(size: 24))
                        .foregroundStyle(Self.sub)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 30)
        .frame(width: Self.width - Self.pad * 2, height: Self.rowHeight)
        .background(Self.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Self.ink.opacity(0.14), lineWidth: 1)
        )
    }

    /// 工作线状态色，照 Web 版分享图的取值（和 App 内列表用的色板不同：这张图是独立发出去的）。
    private static func workColor(_ work: String) -> Color {
        switch work {
        case "待拍摄": return Color(hex: "#E9683C")
        case "后期中": return Color(hex: "#4B7092")
        case "发片中": return Color(hex: "#B87924")
        default: return Color(hex: "#2F6F58")
        }
    }
}

// MARK: - 渲染

enum ScheduleShareImage {
    /// 把某一天的行程画成一张图（版面 1080pt 宽 × 2 倍 = 2160px）。`ImageRenderer` 只能在主线程用。
    @MainActor
    static func make(day: String, orders: [Order]) -> UIImage? {
        let renderer = ImageRenderer(content: ScheduleShareCard(day: day, orders: orders)
            .environment(\.colorScheme, .light)
            .dynamicTypeSize(.large))
        renderer.scale = 2
        return renderer.uiImage
    }
}

/// 分享出去的那张图：做成 PNG 文件，文件名「拍摄行程-YYYY-MM-DD.png」（与 Web 版同名）。
struct ScheduleShareItem: Transferable {
    let image: UIImage
    let day: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .png) { item in
            // 拿不到 PNG 数据时要报错：写成可选链的话不抛错也照样把路径交出去，
            // 系统分享面板就会拿到一个不存在的文件（或上一次留在同一路径的旧图）。
            guard let data = item.image.pngData() else { throw CocoaError(.fileWriteUnknown) }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("拍摄行程-\(item.day).png")
            try data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// 行程分享预览：先看图，再「分享 / 保存图片」（对应 Web 版的 `sheet-share` 弹层）。
struct ScheduleShareSheet: View {
    let day: String
    let orders: [Order]

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        FormSheet(title: "\(day) · 行程分享",
                  cancelTitle: "关闭",
                  cancelSystemImage: "xmark",
                  onCancel: { dismiss() },
                  confirmTitle: nil) {
            Section {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Theme.line, lineWidth: 0.5)
                        )
                        .accessibilityIdentifier("share.preview.image")
                        .listRowBackground(Color.clear)
                        .padding(.vertical, 4)
                }
            }
        }
        // 按钮钉在底部：图长的时候不用滚到最后才够得着（与改挂账号、恢复备份两个弹层同一做法）。
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let image {
                ShareLink(item: ScheduleShareItem(image: image, day: day),
                          preview: SharePreview("拍摄行程 \(day)", image: Image(uiImage: image))) {
                    Text("分享 / 保存图片")
                        .font(Theme.body(14, weight: .bold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.brandAction)
                .frame(minHeight: 44)
                .accessibilityIdentifier("share.confirm")
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background(.regularMaterial)
            }
        }
        .task {
            if image == nil {
                image = ScheduleShareImage.make(day: day, orders: orders)
            }
        }
    }
}
