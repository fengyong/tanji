import SwiftUI

/// 首次安装时的数据空间选择。
///
/// 演示种子的日期按“今天”生成，不先问一声的话，新用户很容易把真实订单记进演示空间。
/// 这里只做一次选择；之后在 设置 › 数据空间 随时切换，两套数据互不影响。
struct DataSpaceChoiceView: View {
    @EnvironmentObject private var model: AppModel

    @State private var choosing: DataSpace?
    @State private var errorText: String?

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })
    }

    var body: some View {
        ZStack {
            ScreenBackground()
            PageScroll(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("探记")
                            .font(Theme.display(40, weight: .bold))
                            .foregroundStyle(Theme.ink)
                        Text("先选一本账")
                            .font(Theme.body(18, weight: .bold))
                            .foregroundStyle(Theme.ink)
                        Text("工作与演示两套数据完全独立保存，之后可在“设置 › 数据空间”随时切换。")
                            .font(Theme.body(13))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 14) {
                        option(target: .work,
                               title: "开始记工作账",
                               subtitle: "日常接单、拍摄交付和收款都记在这里，从空白开始。",
                               systemImage: "briefcase.fill",
                               background: Theme.greenSoft,
                               ink: Theme.green)
                        option(target: .demo,
                               title: "先看看演示数据",
                               subtitle: "带走动过的示例订单，先熟悉界面；不会发系统通知。",
                               systemImage: "sparkles",
                               background: Theme.orangeSoft,
                               ink: Theme.orange)
                    }

                    Label {
                        Text("数据只保存在这台 iPhone 上，不上传服务器，也没有第三方统计。")
                            .font(Theme.body(12))
                            .foregroundStyle(Theme.sub)
                    } icon: {
                        Image(systemName: "lock.shield")
                            .font(Theme.body(13, weight: .semibold))
                            .foregroundStyle(Theme.green)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 22)
                .padding(.top, 44)
                .padding(.bottom, 32)
            }
        }
        .interactiveDismissDisabled()
        .alert("选择失败", isPresented: errorBinding) {
            Button("好") {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func option(target: DataSpace,
                        title: String,
                        subtitle: String,
                        systemImage: String,
                        background: Color,
                        ink: Color) -> some View {
        Button {
            choose(target)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(Theme.body(20, weight: .semibold))
                    .foregroundStyle(ink)
                    .frame(width: 48, height: 48)
                    .background(background, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(Theme.body(16, weight: .bold))
                        .foregroundStyle(Theme.ink)
                    Text(subtitle)
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if choosing == target {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right")
                        .font(Theme.body(13, weight: .semibold))
                        .foregroundStyle(Theme.lineStrong)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.line, lineWidth: 1))
            .shadow(color: Theme.shadow, radius: 14, x: 0, y: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(choosing != nil)
        .accessibilityIdentifier("space.choose.\(target.rawValue)")
    }

    private func choose(_ target: DataSpace) {
        guard choosing == nil else { return }
        choosing = target
        Task {
            let ok = await model.completeInitialSpaceChoice(target)
            choosing = nil
            if !ok {
                errorText = model.status ?? "没能切换数据空间，请重试。"
            }
        }
    }
}
