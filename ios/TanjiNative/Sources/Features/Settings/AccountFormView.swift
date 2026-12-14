import SwiftUI
import PhotosUI

/// 新建 / 编辑账号（传 nil = 新建）。
///
/// 界面层已换成 `FormSheet`（系统导航栏 + 内嵌分组列表），字段、校验与保存流程的口径没变。
///
/// 复刻 Web 版 `src/app/accounts.js` 的 `sheet-account`：
///   - 头像预览 + 相册选图（先弹 `AvatarCropView` 让用户定取景，再压成 128×128 JPEG dataURL）+ 移除头像；
///   - 昵称必填，手机号与抖音账号选填；
///   - 标识色板 8 色，选中打勾并显示色名；
///   - 保存 / 删除（删除后其名下订单变为「未指定」）。
struct AccountFormView: View {
    let account: Account?
    var onSaved: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var phone: String
    @State private var douyin: String
    @State private var colorIndex: Int
    @State private var avatar: String?
    @State private var pickerItem: PhotosPickerItem?
    /// 表单里的弹窗：校验 / 落盘失败提示、删除账号 / 放弃未保存的修改。
    /// 同一视图只挂一个 alert，所以统一成一个枚举。
    @State private var formAlert: FormAlert?
    /// 打开表单时的内容指纹（用于判断「有未保存的修改」）。
    @State private var initialFingerprint = ""
    @State private var didCaptureBaseline = false
    /// 对外登记等级（Lv.5 / Lv.6 / Lv.7）：只用于对外登记，不参与勋章判定。
    @State private var level: AccountLevel
    /// 新建账号的默认标识色是否已按账号数取过（避免覆盖用户手选）。
    @State private var didApplyDefaultColor = false
    @State private var avatarGeneration = 0
    @State private var processingAvatar = false
    /// 选完图先弹裁剪页，确认后才写进 `avatar`。
    @State private var cropCandidate: CropCandidate?
    @State private var saving = false
    /// 新建账号首次提交时分配的 id：写盘失败后内存里已经有这个账号，重试必须沿用同一个 id。
    @State private var pendingCreatedId: Int?
    /// 新建账号首次提交时的创建时间：重试沿用，避免同一账号被记成另一个时间。
    @State private var pendingCreatedAt: String?
    /// 手机号输入框是否正在编辑：电话键盘没有回车键，靠键盘上方的「完成」浮钮收起。
    @FocusState private var phoneFocused: Bool

    private enum FormAlert {
        case delete
        case discardChanges
        /// 校验 / 落盘失败的提示文字：保存按钮在导航栏上，用户可能停在表单顶部，
        /// 页内红字根本看不见，所以改用系统弹窗（与订单表单同一做法）。
        case validation(String)
    }

    private var isEditing: Bool { account != nil }

    init(account: Account?, onSaved: (() -> Void)? = nil) {
        self.account = account
        self.onSaved = onSaved
        _name = State(initialValue: account?.name ?? "")
        _phone = State(initialValue: account?.phone ?? "")
        _douyin = State(initialValue: account?.douyin ?? "")
        _colorIndex = State(initialValue: account?.color ?? 0)
        _avatar = State(initialValue: account?.avatar)
        // 旧账号没有等级字段时按 Lv.5 兜底（与混合版 accLevel 同口径）。
        _level = State(initialValue: account?.level.flatMap(AccountLevel.init(rawValue:)) ?? AccountLevel.standard)
    }

    var body: some View {
        FormSheet(title: isEditing ? "编辑账号" : "新建账号",
                  onCancel: { requestClose() },
                  confirmTitle: isEditing ? "保存" : "添加",
                  confirmDisabled: processingAvatar || saving,
                  confirmIdentifier: "account.save",
                  tools: AnyView(PrivacyToggleButton()),
                  onConfirm: { save() }) {
            avatarSection
            infoSection
            colorSection
            if isEditing {
                deleteSection
            }
        }
        .keyboardDoneOverlay(focused: phoneFocused)
        // 弹层自己的提示条宿主：由 FormSheet 挂在 List 上，这里不再重复挂。
        .storageAlertBar()
        // 有未保存的修改时不让下滑直接关掉：只能点左上角取消，并且会先确认。
        .interactiveDismissDisabled(hasUnsavedChanges)
        .alert(formAlertTitle, isPresented: formAlertBinding) {
            switch formAlert {
            case .delete:
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) { delete() }
            case .discardChanges:
                Button("继续编辑", role: .cancel) {}
                Button("放弃修改", role: .destructive) { dismiss() }
            case .validation:
                Button("好") {}
            case nil:
                EmptyView()
            }
        } message: {
            switch formAlert {
            case .delete:
                Text(deleteMessage)
            case .discardChanges:
                Text("已填的内容不会保存。")
            case .validation(let message):
                Text(message)
            case nil:
                EmptyView()
            }
        }
        .fullScreenCover(item: $cropCandidate) { candidate in
            AvatarCropView(image: candidate.image) { cropped in
                avatar = ImageTools.dataURL(from: cropped, maxBytes: ImageStore.avatarLimit)
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            loadAvatar(from: item)
            // 清掉选择器的值：移除头像后再选同一张，选择器才会再次回调。
            pickerItem = nil
        }
        .onAppear {
            // 新建账号的默认标识色：按已有账号数取色（与 Web 版 openAccount 同口径）。
            let defaultColor = model.accounts.count % AccountPalette.swatches.count
            if account == nil && !didApplyDefaultColor {
                didApplyDefaultColor = true
                colorIndex = defaultColor
            }
            // 基线只取一次：裁剪头像的全屏页关掉后这里会再进来，不能把改动当成「已保存」。
            // 新建账号的默认标识色是程序设的，不算用户改动，所以基线按设完之后的颜色算。
            if !didCaptureBaseline {
                didCaptureBaseline = true
                initialFingerprint = Self.fingerprint(
                    name: account?.name ?? "", phone: account?.phone ?? "", douyin: account?.douyin ?? "",
                    colorIndex: account?.color ?? defaultColor, avatar: account?.avatar,
                    level: account?.level.flatMap(AccountLevel.init(rawValue:)) ?? AccountLevel.standard)
            }
        }
    }

    // MARK: - 未保存的修改

    private var formAlertBinding: Binding<Bool> {
        Binding(get: { formAlert != nil }, set: { if !$0 { formAlert = nil } })
    }

    private var formAlertTitle: String {
        switch formAlert {
        case .delete: return "删除账号"
        case .discardChanges: return "放弃未保存的修改？"
        case .validation: return "请检查一下"
        case nil: return ""
        }
    }

    private var hasUnsavedChanges: Bool {
        initialFingerprint != Self.fingerprint(name: name, phone: phone, douyin: douyin,
                                               colorIndex: colorIndex, avatar: avatar, level: level)
    }

    /// 关闭表单：有改动先确认，没改动直接关。
    private func requestClose() {
        if hasUnsavedChanges {
            formAlert = .discardChanges
        } else {
            dismiss()
        }
    }

    /// 表单内容指纹（用于「有未保存的修改」判定）。
    private static func fingerprint(name: String, phone: String, douyin: String,
                                    colorIndex: Int, avatar: String?, level: AccountLevel) -> String {
        [name, phone, douyin, String(colorIndex), avatar ?? "-", level.rawValue].joined(separator: "\u{1}")
    }

    // MARK: - 分组

    /// 头像组：预览 + 相册选图（先弹裁剪页定取景）+ 移除头像。
    private var avatarSection: some View {
        Section {
            HStack(spacing: 16) {
                avatarPreview
                VStack(alignment: .leading, spacing: 10) {
                    PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                        Text(processingAvatar ? "正在处理头像…" : "从相册选图")
                    }
                    .buttonStyle(.bordered)
                    .disabled(processingAvatar)
                    Button {
                        avatarGeneration += 1
                        processingAvatar = false
                        avatar = nil
                    } label: {
                        Text("移除头像")
                    }
                    .buttonStyle(.bordered)
                    .disabled(avatar == nil)
                    Text("选完可拖动、缩放调整取景，仅存本机")
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.sub)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
        }
    }

    /// 资料组：昵称必填，手机号与抖音账号选填；对外等级整格摆药丸，点一下就选中。
    private var infoSection: some View {
        Section {
            FormFieldRow("昵称 *") {
                TextField("如：饿了才要吃饱饱", text: $name)
                    .multilineTextAlignment(.trailing)
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                    .accessibilityIdentifier("account.field.name")
            }
            FormFieldRow("手机号") {
                TextField("13800006678", text: $phone)
                    .keyboardType(.phonePad)
                    .multilineTextAlignment(.trailing)
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                    .accessibilityIdentifier("account.field.phone")
                    .focused($phoneFocused)
            }
            FormFieldRow("抖音账号") {
                TextField("抖音号或主页链接", text: $douyin)
                    .multilineTextAlignment(.trailing)
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                    .accessibilityIdentifier("account.field.douyin")
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("对外等级")
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                HStack(spacing: 8) {
                    ForEach(AccountLevel.allCases) { item in
                        FormChoiceChip(title: item.title,
                                       selected: item == level,
                                       identifier: "account.level.\(item.rawValue)",
                                       accessibilityLabel: "对外等级 \(item.title)") {
                            level = item
                        }
                    }
                }
            }
        }
    }

    /// 标识色组：八色色板 + 当前色名（说明一句话就够，不另设分组页脚）。
    private var colorSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                palette
                paletteName
            }
        }
    }

    /// 删除入口只在编辑态出现；删除前先弹确认（formAlert = .delete）。
    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                formAlert = .delete
            } label: {
                Text("删除账号")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - 头像

    /// 头像预览：圆形裁切（数据本身是 128×128 正方裁剪后的 dataURL）。
    private var avatarPreview: some View {
        let swatch = AccountPalette.swatch(colorIndex)
        return Group {
            if let avatar, let image = ImageTools.image(fromDataURL: avatar) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)))
                    .font(Theme.display(30))
                    .foregroundStyle(swatch.ink)
            }
        }
        .frame(width: 96, height: 96)
        .background(swatch.background)
        .clipShape(Circle())
        .overlay(Circle().stroke(Theme.line, lineWidth: 1))
    }

    /// 选完图 → 弹裁剪页，让用户自己定取景范围。
    private func loadAvatar(from item: PhotosPickerItem) {
        avatarGeneration += 1
        let generation = avatarGeneration
        processingAvatar = true
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                await MainActor.run {
                    guard generation == avatarGeneration else { return }
                    processingAvatar = false
                    model.showToast("这张图不能用，换一张试试")
                }
                return
            }
            await MainActor.run {
                guard generation == avatarGeneration else { return }
                processingAvatar = false
                cropCandidate = CropCandidate(image: image)
            }
        }
    }

    // MARK: - 色板

    private var palette: some View {
        // 8 个颜色排成一行时，每个命中区只有约 31pt 宽；改成 4×2，每格都满 44pt。
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                  spacing: 10) {
            ForEach(Array(AccountPalette.swatches.enumerated()), id: \.offset) { index, swatch in
                Button {
                    colorIndex = index
                } label: {
                    ZStack {
                        Circle()
                            .fill(swatch.ink)
                        if colorIndex == index {
                            Image(systemName: "checkmark")
                                .font(Theme.body(12, weight: .heavy))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 46, height: 46)
                    .overlay {
                        if colorIndex == index {
                            Circle().stroke(Theme.ink, lineWidth: 2)
                        }
                    }
                    .overlay {
                        Circle().stroke(Color.black.opacity(0.06), lineWidth: 1)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(swatch.name)
                .accessibilityAddTraits(colorIndex == index ? .isSelected : [])
            }
        }
    }

    private var paletteName: some View {
        let swatch = AccountPalette.swatch(colorIndex)
        return Text("当前标识色：\(swatch.name) · 列表色条与行内小标同步跟随")
            .font(Theme.body(13))
            .foregroundStyle(Theme.sub)
    }

    // MARK: - 保存 / 删除

    private func save() {
        guard !processingAvatar, !saving else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            formAlert = .validation("请填写昵称")
            return
        }
        let createdId: Int
        let createdAt: String
        if let account {
            createdId = account.id
            createdAt = account.createdAt ?? Logic.nowString()
        } else {
            if pendingCreatedId == nil {
                pendingCreatedId = model.nextAccountId()
                pendingCreatedAt = Logic.nowString()
            }
            createdId = pendingCreatedId ?? model.nextAccountId()
            createdAt = pendingCreatedAt ?? Logic.nowString()
        }
        let target = Account(id: createdId,
                             name: trimmedName,
                             phone: phone.trimmingCharacters(in: .whitespacesAndNewlines),
                             douyin: douyin.trimmingCharacters(in: .whitespacesAndNewlines),
                             color: colorIndex % AccountPalette.swatches.count,
                             avatar: avatar,
                             createdAt: createdAt,
                             level: level.rawValue)
        saving = true
        Task {
            let ok = await model.upsertAccount(target)
            saving = false
            guard ok else {
                formAlert = .validation("保存失败，修改仍保留在当前页面，请勿关闭并重试。")
                return
            }
            model.showToast(isEditing ? "已保存账号" : "已添加账号")
            dismiss()
            onSaved?()
        }
    }

    private var deleteMessage: String {
        guard let account else { return "" }
        let count = model.orders.filter { $0.accountId == account.id }.count
        return "删除「\(account.name)」？其名下 \(count) 笔订单将变为「未指定」，可再改挂。"
    }

    private func delete() {
        guard let account else { return }
        Task {
            let ok = await model.deleteAccount(account.id)
            guard ok else {
                formAlert = .validation("删除失败，账号仍保留，请勿关闭并重试。")
                return
            }
            model.showToast("已删除账号")
            dismiss()
            onSaved?()
        }
    }
}
