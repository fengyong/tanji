import SwiftUI

// MARK: - 页面骨架

/// 页面底：暖纸色 + 两团柔光。
///
/// 两团柔光按外观各配一套：浅色是白与灰绿，深色是极淡的墨绿。
/// 深色下如果沿用浅色的白色柔光，会在纸面上糊出一团发灰的白雾。
struct ScreenBackground: View {
    var body: some View {
        ZStack {
            Theme.paper
            RadialGradient(colors: [Theme.glowTop, .clear],
                           center: .init(x: 0.12, y: 0.08), startRadius: 8, endRadius: 320)
            RadialGradient(colors: [Theme.glowBottom, .clear],
                           center: .init(x: 0.88, y: 0.85), startRadius: 8, endRadius: 340)
        }
        .ignoresSafeArea()
    }
}

/// 导航大标题下方的说明行。
///
/// 原来这里是一整块自绘顶栏（眉题 + 大标题 + 副标题 + 一排自绘按钮），
/// 现在大标题与动作归系统导航栏，本组件只承担「标题说不完的那句话」。
struct ScreenIntro: View {
    @EnvironmentObject private var model: AppModel
    var eyebrow: String?
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // 演示数据用演示种子、日期按今天生成，不标出来很容易被当成真实账本。
            // 工作空间不在这条说明行里重复占位，设置页会明确显示当前空间。
            if model.mode == .demo {
                DataSpaceBadge(mode: .demo)
                    .padding(.bottom, 3)
            }
            if let eyebrow {
                Text(eyebrow)
                    .font(Theme.body(12.5, weight: .semibold))
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let subtitle {
                Text(subtitle)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // 原来这行是自绘顶栏的底部留白；换成系统导航栏后由这里补上，
        // 否则说明行会直接贴住下面第一个分区。
        .padding(.bottom, 16)
    }
}

/// 当前数据空间的小标签：设置页常驻，首页/订单等页面在演示模式显示。
struct DataSpaceBadge: View {
    let mode: DataSpace

    var body: some View {
        Text(mode == .demo ? "演示数据 · 仅供试用" : "工作数据")
            .font(Theme.body(10.5, weight: .bold))
            .foregroundStyle(mode == .demo ? Theme.orange : Theme.ink2)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(mode == .demo ? Theme.orangeSoft : Theme.paperDeep, in: Capsule())
            .overlay(Capsule().stroke(mode == .demo ? Color.clear : Theme.line, lineWidth: 1))
            .accessibilityLabel("当前数据空间：\(mode.title)"
                + (mode == .demo ? "，仅供试用" : ""))
    }
}

/// 分区标题。
struct SectionTitle<Trailing: View>: View {
    let text: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(text)
                .font(Theme.body(12, weight: .heavy))
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.top, 20)
        .padding(.bottom, 10)
        .padding(.horizontal, 2)
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(_ text: String) { self.init(text: text) { EmptyView() } }
}

/// 卡片容器。
struct CardBox<Content: View>: View {
    var padding: CGFloat = 15
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .stroke(Theme.line, lineWidth: 1)
            )
            .shadow(color: Theme.shadow, radius: 14, x: 0, y: 8)
    }
}

// MARK: - 标签与状态

/// 状态小标签。
struct Chip: View {
    let text: String
    var ink: Color = Theme.sub
    var background: Color = Theme.paperDeep
    var font: Font = Theme.body(11, weight: .semibold)

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(background, in: Capsule())
    }
}

extension Chip {
    static func work(_ work: String) -> Chip {
        let tint = Palette.workTint(work)
        return Chip(text: work, ink: tint.0, background: tint.1)
    }

    static func pay(_ pay: String) -> Chip {
        let tint = Palette.payTint(pay)
        return Chip(text: pay, ink: tint.0, background: tint.1)
    }

    static func method(_ method: String) -> Chip {
        let tint = Palette.methodTint(method)
        return Chip(text: method, ink: tint.0, background: tint.1)
    }
}

/// 账号筛选条。
struct AccountFilterBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.isMultiAccount {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip(title: "全部", id: nil)
                    ForEach(model.accounts) { account in
                        filterChip(title: account.name, id: account.id)
                    }
                }
                .padding(.horizontal, 1)
            }
            .scrollClipDisabled()
        }
    }

    @ViewBuilder
    private func filterChip(title: String, id: Int?) -> some View {
        let on = model.accountFilter == id
        let swatch = AccountPalette.swatch(model.account(id)?.color)
        Button {
            model.accountFilter = on && id != nil ? nil : id
        } label: {
            Text(title)
                .font(Theme.body(12, weight: on ? .bold : .semibold))
                .foregroundStyle(on ? Theme.onAccent : (id == nil ? Theme.ink : swatch.ink))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(on ? (id == nil ? Theme.ink : swatch.ink) : (id == nil ? Theme.card : swatch.background),
                            in: Capsule())
                .overlay(Capsule().stroke(on ? .clear : Theme.line, lineWidth: 1))
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - 金额

/// 金额文本：隐私模式下打码。
struct MoneyText: View {
    let value: Double
    var masked: Bool
    var font: Font = Theme.body(15, weight: .bold)
    var color: Color = Theme.ink

    var body: some View {
        Text(Format.fmtMoney(value, masked: masked))
            .font(font)
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

/// 统计小格。
struct MiniStat: View {
    let value: String
    let label: String
    var valueColor: Color = Theme.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(Theme.body(19, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(Theme.body(10.5))
                .foregroundStyle(Theme.sub)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}

// MARK: - 按钮

/// 主按钮：系统 prominent 样式，品牌橘作为主色。
struct PrimaryButton: View {
    let title: String
    var systemImage: String?
    var tint: Color = Theme.brandAction
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(Theme.body(13, weight: .bold))
                }
                Text(title).font(Theme.body(14, weight: .bold))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
        // 触控目标补到 44pt，必须加在 Button 外层：系统样式会在 label 外面再套一层
        // 内边距，把高度加在 label 里会让整颗胶囊被撑到 74pt（实测）。
        .frame(minHeight: 44)
    }
}

/// 金额隐私开关：各页工具栏里的「眼睛」。
///
/// 六个页面共用一份，图标、粗细、选中态才一致。
/// 金额可见时用细字重的眼睛，和旁边的分享、加号粗细一致；
/// 隐藏后换成实体的「已隐藏」眼睛，一眼看得出金额是打码的。
struct PrivacyToggleButton: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button {
            Task { await model.toggleAmountPrivacy() }
        } label: {
            Image(systemName: model.privacyHidden ? "eye.slash.fill" : "eye")
                .font(.body.weight(model.privacyHidden ? .regular : .light))
        }
        .accessibilityLabel(model.privacyHidden ? "显示金额" : "隐藏金额")
        .accessibilityValue(model.privacyHidden ? "金额已隐藏" : "金额可见")
        .accessibilityIdentifier("privacy.toggle")
    }
}

/// 存储异常横幅：读不出来、写不进去、替换失败时一直挂在页面顶部。
///
/// 之前 `model.status` 只写不读：落盘失败后界面照常提示「已保存」，改动其实只在内存里。
struct StorageAlertBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let alert = model.storageAlert {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(Theme.body(13, weight: .bold))
                        .padding(.top, 1)
                    Text(alert)
                        .font(Theme.body(11, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("storage.alert")
                // 读不出来、写不进去时不必杀掉 App（对应 Web 版横幅上的按钮）：
                // 重试一次，或先把内存里的账目导出来留存。
                HStack(spacing: 8) {
                    Button("重试") {
                        Task { await model.retryStorage() }
                    }
                    .accessibilityIdentifier("storage.retry")
                    Button("导出备份") {
                        model.exportBackupFromBanner()
                    }
                    .accessibilityIdentifier("storage.export")
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.redSolid)
        }
    }
}

extension View {
    /// 顶部挂存储异常横幅：没异常时不占位，不影响布局。
    func storageAlertBar() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            StorageAlertBanner()
        }
    }
}

/// 次按钮：系统 bordered 样式。
struct GhostButton: View {
    let title: String
    var systemImage: String?
    var tint: Color = Theme.ink
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(Theme.body(13, weight: .semibold))
                }
                Text(title).font(Theme.body(13, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(tint)
        // 同 PrimaryButton：44pt 触控目标加在 Button 外层，不撑大胶囊。
        .frame(minHeight: 44)
    }
}

/// 自绘按钮的按压态。
///
/// `.plain` 按下时画面没有任何变化：点列表行、日历格、行内小按钮，要等弹层或提示条
/// 出来才有反应，手指上得不到「点到了」的确认。这里按下时轻微缩小并变淡，松手回弹。
/// 只在按压期间生效，静止时的版面、配色、可访问性标签都不受影响。
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

/// 图标按钮（内容区用；工具栏请直接用 `Button` + `Image`）。
struct IconButton: View {
    let systemName: String
    var active: Bool = false
    var accessibility: String = ""
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(Theme.body(15, weight: .semibold))
                .foregroundStyle(active ? Theme.onHero : Theme.ink2)
                .frame(minWidth: 44, minHeight: 44)
                .background(active ? Theme.heroSurface : Theme.card.opacity(0.76),
                            in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                    .stroke(active ? .clear : Theme.line, lineWidth: 1))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(accessibility)
    }
}

/// 分段切换：用系统 `Picker` 的 segmented 样式，宽度自适应、
/// 系统字体会跟着「文字大小」一起缩放。
struct SegmentedTabs: View {
    let items: [(String, String)]
    @Binding var selection: String

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(items, id: \.0) { item in
                Text(item.1).tag(item.0)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

// MARK: - 行

/// 通用行：标题 + 副标题 + 右侧内容。
struct RowItem<Leading: View, Trailing: View>: View {
    var title: String
    var subtitle: String?
    var titleColor: Color = Theme.ink
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 11) {
            leading
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(Theme.body(15, weight: .bold))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.body(11.5))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 14)
    }
}

/// 账号标识（头像 + 昵称）。
///
/// `compact` 用在列表行的标签堆里。两种模式都带昵称——只画头像的话，
/// 多账号时分不清是哪个号。昵称过长会截断：标签按理想宽度排进流式布局，
/// 不设上限会把整行撑出去。
struct AccountBadge: View {
    let account: Account?
    var compact: Bool = false

    @Environment(\.dynamicTypeSize) private var typeSize

    /// 紧凑模式下昵称最多显示几个字。
    private var nameLimit: Int {
        guard compact else { return Int.max }
        return typeSize.isAccessibilitySize ? 4 : 8
    }

    var body: some View {
        if let account {
            let swatch = AccountPalette.swatch(account.color)
            let side: CGFloat = compact ? 22 : 20
            HStack(spacing: 5) {
                AccountMark(account: account, side: side, fontSize: compact ? 12 : 11)
                Text(account.name.count <= nameLimit
                     ? account.name
                     : String(account.name.prefix(nameLimit)) + "…")
                    .font(Theme.body(11, weight: .semibold))
                    .foregroundStyle(compact ? Theme.ink : swatch.ink)
                    .lineLimit(1)
                    .fixedSize(horizontal: compact, vertical: false)
            }
            .padding(.horizontal, compact ? 8 : 7)
            .padding(.vertical, compact ? 2.5 : 3)
            .background(swatch.background, in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("账号 \(account.name)")
        } else {
            Chip(text: "未指定", ink: Theme.sub, background: Theme.paperDeep)
        }
    }
}

/// 账号标识前面的头像圆点：有头像用图，没有就取昵称首字垫标识色。
/// 标签（`AccountBadge`）和表单里的账号单选共用，头像的画法只写一处。
struct AccountMark: View {
    let account: Account
    var side: CGFloat = 20
    var fontSize: CGFloat = 11

    var body: some View {
        let swatch = AccountPalette.swatch(account.color)
        if let avatar = account.avatar, let image = ImageTools.image(fromDataURL: avatar) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: side, height: side)
                .clipShape(Circle())
        } else {
            Text(String(account.name.prefix(1)))
                .font(Theme.body(fontSize, weight: .bold))
                .foregroundStyle(swatch.ink)
                .frame(width: side, height: side)
                .background(swatch.background, in: Circle())
        }
    }
}

/// 空状态：用系统的 `ContentUnavailableView`，它自带图标位与动效。
struct EmptyState: View {
    let title: String
    var subtitle: String?
    /// 图标跟着场景走（没拍摄安排 = 相机、没待收款 = 钞票）：空白首页会连着出现两三块空状态，
    /// 都用同一个收纳盒，只看图标分不出哪块是哪一栏。
    var systemImage: String = "tray"

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let subtitle {
                Text(subtitle)
            }
        }
        .padding(.top, 18)
    }
}

// MARK: - 订单行

/// 订单列表行（订单页 / 收款页 / 搜索结果共用）。
///
/// 脚注行右侧可以带一句收款摘要（「待收 ¥x」/「已结清」）：没有推进按钮的卡片把它收进
/// 脚注行，不必为了这一句再单空出一行。
struct OrderRow<ExtraChips: View>: View {
    let order: Order
    var account: Account?
    var work: String = ""
    var pay: String = ""
    var price: Double = 0
    var masked: Bool = false
    var footnote: String?
    /// 脚注行右侧的收款摘要；nil = 不显示。
    var owedText: String?
    var owedColor: Color = Theme.sub
    /// 底部内边距：外层还要接行内按钮时调小，避免「待收 + 按钮」那一行上方空隙过大。
    var bottomPadding: CGFloat = 14
    /// 追加进标签堆的状态标签（服务商、欠款天数、已设提醒），排不下时跟着一起折行。
    @ViewBuilder var extraChips: ExtraChips
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 11) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(order.store)
                            .font(Theme.body(15, weight: .bold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        WrapLayout(spacing: 6, lineSpacing: 6) {
                            // 账号标签带昵称，放在标签堆里而不是行首：行首会挤掉店名的宽度。
                            if let account {
                                AccountBadge(account: account, compact: true)
                            }
                            if !work.isEmpty { Chip.work(work) }
                            if !pay.isEmpty { Chip.pay(pay) }
                            Chip(text: order.cat)
                            extraChips
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 3) {
                        MoneyText(value: price, masked: masked, font: Theme.body(15, weight: .heavy))
                        Text("总价")
                            .font(Theme.body(10.5))
                            .foregroundStyle(Theme.sub)
                    }
                }
                if footnote != nil || owedText != nil {
                    HStack(spacing: 6) {
                        if let footnote {
                            Text(footnote)
                                .font(Theme.body(11.5))
                                .foregroundStyle(Theme.sub)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        if let owedText {
                            // 摘要不能被挤成省略号：真要让位的应该是前面的脚注。
                            Text(owedText)
                                .font(Theme.body(11.5, weight: .semibold))
                                .foregroundStyle(owedColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .layoutPriority(1)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.top, 14)
            .padding(.bottom, bottomPadding)
            .contentShape(Rectangle())
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
        // 稳定的可访问性标识：订单行按 id 命名，UI 测试与辅助功能都能精确定位到某一行。
        .accessibilityIdentifier("order.row.\(order.id)")
    }
}

/// 首页 / 行程用的紧凑行：左侧预约时间。
struct CompactOrderRow: View {
    let order: Order
    var account: Account?
    var work: String = ""
    var pay: String = ""
    var price: Double = 0
    var masked: Bool = false
    var leading: String?
    var footnote: String?
    var showAccount: Bool = false
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 11) {
                if let leading {
                    Text(leading)
                        .font(Theme.display(17))
                        .foregroundStyle(Theme.brandInk)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 54, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(order.store)
                        .font(Theme.body(15, weight: .bold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    WrapLayout(spacing: 6, lineSpacing: 6) {
                        if let account, showAccount { AccountBadge(account: account, compact: true) }
                        if !work.isEmpty { Chip.work(work) }
                        if !pay.isEmpty { Chip.pay(pay) }
                    }
                    if let footnote {
                        Text(footnote)
                            .font(Theme.body(11.5))
                            .foregroundStyle(Theme.sub)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                MoneyText(value: price, masked: masked, font: Theme.body(15, weight: .heavy))
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
    }
}

// MARK: - 键盘

extension View {
    /// 数字 / 金额键盘没有回车键，填完收不起来，会挡住下面的按钮。
    /// 数字输入框聚焦时，在键盘正上方浮一个「完成」，点一下收起键盘。挂在页面的滚动区上。
    func keyboardDoneOverlay(focused: Bool) -> some View {
        overlay(alignment: .bottom) {
            if focused {
                KeyboardDoneButton()
                    .padding(.bottom, KeyboardDoneButton.bottomPadding)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // 浮钮占的那一条不给内容用：否则正在填的输入框可能正好被它盖住。
            if focused { Color.clear.frame(height: KeyboardDoneButton.reservedHeight) }
        }
        .animation(.easeInOut(duration: 0.2), value: focused)
    }
}

/// 键盘上方的「完成」浮钮。
///
/// 没用系统的键盘工具条（`ToolbarItem(placement: .keyboard)`）：表单弹层原先没有导航栈时
/// 它根本不渲染（iOS 27 实测）。现在表单都包在 `FormSheet` 的 `NavigationStack` 里，
/// 但系统工具条在这批输入框上好不好用没有重新验证，输入框底层也不是 `UITextField`（iOS 27 实测），
/// 挂不了附件栏，所以各处统一用这个浮钮，不单独给表单换。
struct KeyboardDoneButton: View {
    /// 浮钮底部离键盘的距离。
    static let bottomPadding: CGFloat = 10

    /// 浮钮本身 + 上下留白：滚动区要给它让出的高度。
    static let reservedHeight: CGFloat = 64

    var body: some View {
        Button {
            // 不逐个字段管焦点：让当前第一响应者直接放弃。
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                            to: nil, from: nil, for: nil)
        } label: {
            Text("完成")
                .font(Theme.body(14, weight: .semibold))
                .foregroundStyle(Theme.brand)
                .padding(.horizontal, 20)
                .padding(.vertical, 11)
                .keyboardDoneSurface()
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier("keyboard.done")
    }
}

private extension View {
    /// iOS 26+ 用 Liquid Glass；iOS 17–25 回退到系统材质胶囊。
    @ViewBuilder
    func keyboardDoneSurface() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }
}
