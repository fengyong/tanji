import SwiftUI

/// 页面纵向滚动容器：把内容宽度钉死在可视区宽度上。
///
/// ## 为什么需要它
///
/// `ScrollView` 给纵向内容的宽度提案是**无界的**。于是「本来该换行的文字」
/// 会把自己的单行宽度当成硬要求：首页的逾期横幅在 AX4（234%）下索要 453pt，
/// 把整页撑到 489pt；页面被居中排布后，左右各切掉 57pt，
/// 标题、店名、金额全被裁掉（`UITests/TanjiAXOverflowProbe.swift` 实测）。
///
/// 把内容宽度显式钉成可视区宽度后，文字拿到的是有界提案，会按屏宽正常换行，
/// 页面也不会被顶宽——这正是 HIG 对大字号的要求：**放大到极限时内容要能重排，
/// 而不是被裁掉**。
///
/// ## 为什么不直接用 `.frame(maxWidth: .infinity)`
///
/// 那个写法在提案无界时等于「按内容理想宽度铺开」，正是问题本身。
/// `containerRelativeFrame(.horizontal)` 在滚动内容里会形成
/// 「内容尺寸 → 滚动尺寸 → 容器尺寸」的循环（实测会让 App 卡在载入页），也不可用。
/// 这里用 `GeometryReader` 拿到可视区宽度后再显式定宽，是唯一不产生循环的写法。
struct PageScroll<Content: View>: View {
    /// 滚动条可见性（统计页原本隐藏滚动条，这里保留同样的行为）。
    var showsIndicators: Bool = true
    @ViewBuilder var content: () -> Content

    init(showsIndicators: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.showsIndicators = showsIndicators
        self.content = content
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content()
                    .frame(width: proxy.size.width, alignment: .leading)
            }
            .scrollIndicators(showsIndicators ? .visible : .hidden)
        }
    }
}
