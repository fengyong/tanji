import SwiftUI
import UIKit

/// 设置页：账号管理、数据与备份、提醒与隐私、数据空间、危险操作、关于与支持。
///
/// 复刻 Web 版 `src/app/views/settings.js` 的分区与顺序：
///   我的账号 → 数据与备份 → 提醒与隐私 → 数据空间 → 危险操作 → 关于与支持。
/// 顶栏左侧回到统计页，右侧是金额隐私的眼睛按钮（只走 Face ID）。
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    /// 页面自身的弹层：账号表单 / 批量改挂 / 导入确认。
    @State private var sheet: SettingsSheet?

    /// 系统文件选择器（导入用）：单独一层挂载，避免和上面的 sheet 抢同一个挂载点。
    @State private var showPicker = false

    /// 截图自测的导入预览只弹一次：onAppear 可能进来多次，重复弹会顶掉别的层。
    @State private var openedImportPreviewOnce = false

    /// 危险操作与恢复的二次确认。
    @State private var showClearConfirm = false
    @State private var showRestoreConfirm = false

    /// 勋章门槛的输入值：用文本存，保证用户正在输入的内容不会被重绘覆盖。
    @State private var medalBusyOrders = ""
    @State private var medalSalesAmount = ""
    @State private var medalHotOrders = ""
    @State private var medalAceAmount = ""
    @State private var medalError: String?
    /// 当前输入对应的数据空间；切换空间后必须重新填充，不能串用另一套门槛。
    @State private var filledMedalMode: DataSpace?
    /// 正在编辑的门槛输入框：数字键盘没有回车键，靠键盘上方的「完成」浮钮收起。
    @FocusState private var medalField: MedalField?

    /// 系统通知权限是否被拒：app 里的提醒开关开着，提醒其实也发不出去，要如实标出来。
    @State private var notificationDenied = false
    @State private var privacyToggling = false
    @State private var notifySaving = false
    @Environment(\.scenePhase) private var scenePhase

    /// 当前空间的另一边：切换行的标题、toast 都要说清楚会切到哪边。
    private var otherMode: DataSpace { model.mode == .work ? .demo : .work }

    var body: some View {
        NavigationStack {
            ZStack {
                ScreenBackground()
                PageScroll {
                    VStack(alignment: .leading, spacing: 0) {
                        accountSection
                        dataSection
                        reminderSection
                        medalSection
                        spaceSection
                        dangerSection
                        aboutSection
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 40)
                }
                .keyboardDoneOverlay(focused: medalField != nil)
                // 文件选择器：0×0 的透明挂载点，只为拿到一个独立的 sheet 槽位。
                BackupPickerHost(isPresented: $showPicker) { url in
                    handlePickedFile(url)
                }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            }
            // 提示条宿主挂在导航栈内容里：它落在导航栏下方而不是压住导航栏。
            .toastHost()
            // 存储异常横幅挂在导航栏下方、所有设置项上方。
            .storageAlertBar()
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // 系统标准的关闭按钮：HIG 明确说不要用写着「关闭」的文字标签。
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("关闭")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    PrivacyToggleButton()
                }
            }
            .onAppear {
                Task { await refreshNotificationStatus() }
            }
            // 截图自测：系统文件选择器自动化点不进去，用启动参数直接弹预览。只弹一次。
            // DebugSelfCheck 整个只在 Debug 构建里存在，Release 包里这段不能编译进去。
            .onAppear {
                #if DEBUG
                if DebugSelfCheck.showImportPreviewOnLaunch, !openedImportPreviewOnce {
                    openedImportPreviewOnce = true
                    sheet = SettingsSheet(kind: .importPreview(ImportPreview(
                        fileName: "探记-备份-2026-12-10.json",
                        data: model.data,
                        hasNotifyEnabled: model.data.notifyEnabled)))
                }
                #endif
            }
            // 用户可能刚去系统设置里改了通知权限，回到 app 时重查。
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await refreshNotificationStatus() }
                }
            }
        }
        .sheet(item: $sheet) { payload in
            // 子视图各自带提示条宿主，这里不再重复挂。
            switch payload.kind {
            case .account(let account):
                AccountFormView(account: account) {
                    // 账号变动后列表自动刷新（model 是 @Published 数据源）
                }
            case .assign:
                AssignAccountView {
                    // 改挂后统计页的账号筛选由 model 自行重置
                }
            case .importPreview(let preview):
                ImportBackupView(fileName: preview.fileName, payload: preview.data,
                                 hasNotifyEnabled: preview.hasNotifyEnabled)
            case .schema:
                SettingsSchemaView()
            }
        }
        .confirmationDialog("清空当前\(model.mode.title)数据？",
                            isPresented: $showClearConfirm,
                            titleVisibility: .visible) {
            Button("清空\(model.mode.title)空间的订单与流水", role: .destructive) { clearCurrentData() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只会清空当前「\(model.mode.title)」空间；账号与设置保留，替换前会自动备份。")
        }
        .confirmationDialog("恢复当前\(model.mode.title)空间替换前的数据？",
                            isPresented: $showRestoreConfirm,
                            titleVisibility: .visible) {
            Button("恢复", role: .destructive) { restoreCheckpoint() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(restoreConfirmMessage)
        }
    }

    // MARK: - 我的账号

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "我的账号") {
                Button {
                    sheet = SettingsSheet(kind: .account(nil))
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(Theme.body(11, weight: .heavy))
                        Text("添加")
                            .font(Theme.body(11.5, weight: .bold))
                        Image(systemName: "chevron.right")
                            .font(Theme.body(9, weight: .heavy))
                    }
                    .foregroundStyle(Theme.brandInk)
                }
                .frame(minHeight: 44)
                .buttonStyle(.pressable)
                .accessibilityIdentifier("account.add")
            }
            CardBox(padding: 2) {
                VStack(spacing: 0) {
                    if model.accounts.isEmpty {
                        Button {
                            sheet = SettingsSheet(kind: .account(nil))
                        } label: {
                            SettingsMenuRow(title: "添加账号",
                                           subtitle: "订单挂账号，报名资料一键拷贝",
                                           showsDivider: false,
                                           leading: {
                                               SettingsMenuIcon(systemName: "person.crop.circle",
                                                                background: Theme.brandSoft,
                                                                ink: Theme.brandInk)
                                           },
                                           trailing: { SettingsChevron() })
                        }
                        .frame(minHeight: 44)
                        .buttonStyle(.pressable)
                    } else {
                        ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                            accountRow(account, showsDivider: index < model.accounts.count - 1)
                        }
                        if unassignedCount > 0 {
                            assignRow
                        }
                    }
                }
            }
        }
    }

    private func accountRow(_ account: Account, showsDivider: Bool) -> some View {
        HStack(spacing: 12) {
            Button {
                sheet = SettingsSheet(kind: .account(account))
            } label: {
                HStack(spacing: 12) {
                    AccountAvatar(account: account)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(account.name)
                            .font(Theme.body(14, weight: .bold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Text("\(account.levelTitle) · 抖音 \(account.douyin.isEmpty ? "—" : account.douyin) · 手机 \(account.phone.isEmpty ? "—" : account.phone) · \(orderCount(of: account)) 单")
                            .font(Theme.body(10.5))
                            .foregroundStyle(Theme.sub)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    // 这一块点开是编辑账号：加上箭头，不然看着只是资料展示。
                    SettingsChevron()
                }
                .contentShape(Rectangle())
            }
            .frame(minHeight: 44)
            .buttonStyle(.pressable)
            .accessibilityIdentifier("account.row.\(account.id)")
            Button {
                copyAccount(account)
            } label: {
                Text("拷贝")
                    .font(Theme.body(11.5, weight: .bold))
                    .foregroundStyle(Theme.brandInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.brandSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .frame(minHeight: 44)
            .buttonStyle(.pressable)
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 13)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(Theme.line)
                    .frame(height: 1)
                    .padding(.leading, 56)
            }
        }
    }

    /// 拷贝账号资料（昵称 / 等级 / 抖音 / 手机，空字段跳过）——报名表、服务商用。
    private func copyAccount(_ account: Account) {
        var lines: [String] = []
        if !account.name.isEmpty { lines.append("昵称:\(account.name)") }
        // 等级总是带上（与混合版 accountCopyText 同口径）。
        lines.append("等级:\(account.levelTitle)")
        if !account.douyin.isEmpty { lines.append("抖音:\(account.douyin)") }
        if !account.phone.isEmpty { lines.append("手机:\(account.phone)") }
        guard !lines.isEmpty else {
            model.showToast("该账号没有可拷贝的资料")
            return
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        model.showToast("已拷贝「\(account.name)」资料")
    }

    /// 批量改挂入口：只有在存在未指定账号的订单时才出现（与 Web 版一致）。
    private var assignRow: some View {
        HStack(spacing: 10) {
            Text("\(unassignedCount) 笔订单未指定账号")
                .font(Theme.body(11.5, weight: .semibold))
                .foregroundStyle(Theme.orange)
            Spacer(minLength: 0)
            Button {
                sheet = SettingsSheet(kind: .assign)
            } label: {
                Text("批量改挂")
                    .font(Theme.body(11.5, weight: .bold))
                    .foregroundStyle(Theme.brandInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.brandSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .frame(minHeight: 44)
            .buttonStyle(.pressable)
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 13)
    }

    private func orderCount(of account: Account) -> Int {
        model.orders.filter { $0.accountId == account.id }.count
    }

    private var unassignedCount: Int {
        model.orders.filter { $0.accountId == nil }.count
    }

    // MARK: - 数据与备份

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "数据与备份") {
                Text("本机 SQLite · 完全离线")
                    .font(Theme.body(11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
            }
            CardBox(padding: 2) {
                VStack(spacing: 0) {
                    importRow(showsDivider: true)
                    BackupExportMenu(kinds: [.json, .sqlite, .csv], lastShowsDivider: true)
                    schemaRow(showsDivider: true)
                    restoreRow(showsDivider: true)
                    checkpointRow(showsDivider: false)
                }
            }
            Text("导出的文件都存在「文件」App 的「探记」文件夹里（我的 iPhone → 探记）；导入时从同一个文件夹里选 JSON 备份。所有导出和清空都只作用于当前「\(model.mode.title)」空间。")
                .font(Theme.body(10.5))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
                .padding(.top, 8)
        }
    }

    /// 从文件导入备份：调起系统文件选择器，默认定位到「探记」文件夹。
    private func importRow(showsDivider: Bool) -> some View {
        Button {
            showPicker = true
        } label: {
            SettingsMenuRow(title: "从文件导入备份",
                           subtitle: "默认打开「文件 › 探记」；预览后替换，自动留恢复点",
                           showsDivider: showsDivider,
                           leading: {
                               SettingsMenuIcon(systemName: "square.and.arrow.down",
                                                background: Theme.brandSoft,
                                                ink: Theme.brandInk)
                           },
                           trailing: { SettingsChevron() })
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
    }

    /// 数据结构说明：看一眼本机 SQLite 的表结构（对应 Web 版 `sheet-schema`）。
    private func schemaRow(showsDivider: Bool) -> some View {
        Button {
            sheet = SettingsSheet(kind: .schema)
        } label: {
            SettingsMenuRow(title: "数据结构 · SQLite",
                           subtitle: "orders / payments / accounts / settings",
                           showsDivider: showsDivider,
                           leading: {
                               SettingsMenuIcon(systemName: "cylinder",
                                                background: Theme.blueSoft,
                                                ink: Theme.blue)
                           },
                           trailing: { SettingsChevron() })
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
    }

    /// 恢复替换前的数据：撤回最近一次导入或清空。
    private func restoreRow(showsDivider: Bool) -> some View {
        let available = model.checkpointPayload() != nil
        return Button {
            showRestoreConfirm = true
        } label: {
            SettingsMenuRow(title: "恢复替换前的数据",
                           subtitle: available
                               ? "撤回最近一次导入或清空，仅保留最近一份"
                               : "还没有替换前备份；导入或清空数据时会自动留一份",
                           showsDivider: showsDivider,
                           leading: {
                               SettingsMenuIcon(systemName: "arrow.uturn.backward",
                                                background: Theme.orangeSoft,
                                                ink: Theme.orange)
                           },
                           trailing: { SettingsChevron() })
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
        // 没有恢复点时点进去只是一个空的确认框：入口直接置灰，原因写在副标题里。
        .disabled(!available)
        .opacity(available ? 1 : 0.45)
    }

    /// 导出替换前备份：把恢复点另存一份，原存储不动。
    private func checkpointRow(showsDivider: Bool) -> some View {
        let available = model.checkpointPayload() != nil
        return Button {
            exportCheckpoint()
        } label: {
            SettingsMenuRow(title: "导出替换前备份",
                           subtitle: checkpointSummary,
                           showsDivider: showsDivider,
                           leading: {
                               SettingsMenuIcon(systemName: "doc.badge.arrow.up",
                                                background: Theme.orangeSoft,
                                                ink: Theme.orange)
                           },
                           trailing: { SettingsChevron() })
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
        // 和上一行同口径：没有恢复点就置灰，别一行灰一行亮。
        .disabled(!available)
        .opacity(available ? 1 : 0.45)
    }

    /// 导出替换前备份（恢复点的副本，原存储不改动）。
    private func exportCheckpoint() {
        guard let payload = model.checkpointPayload() else {
            model.showToast("没有可用的替换前备份")
            return
        }
        do {
            let url = try BackupService.exportCheckpoint(payload)
            // 这一行没有展示文件名的地方，文件名只在提示里给。
            model.showToast("已导出当前「\(model.mode.title)」空间的替换前备份：\(url.lastPathComponent)")
        } catch {
            model.showToast("导出失败：\(error.localizedDescription)")
        }
    }

    /// 有没有可恢复点：没有时把入口说明写清楚，别让用户点了才被告知。
    private var checkpointSummary: String {
        guard let payload = model.checkpointPayload() else {
            return "还没有可恢复的替换前备份；仅保留最近一份"
        }
        return "导出替换前的数据（\(payload.orders.count) 笔订单），原存储未改动"
    }

    // MARK: - 提醒与隐私

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("提醒与隐私")
            CardBox(padding: 2) {
                VStack(spacing: 0) {
                    settingsSwitchRow(
                        title: "隐私模式",
                        subtitle: "开启后隐藏金额；切换需 Face ID 验证，重启后保留",
                        showsDivider: true,
                        leading: {
                            SettingsMenuIcon(systemName: "eye.slash",
                                             background: Theme.brandSoft,
                                             ink: Theme.brandInk)
                        },
                        accessory: { EmptyView() },
                        isOn: privacyBinding,
                        disabled: privacyToggling,
                        toggleLabel: "隐私模式",
                        toggleIdentifier: "privacy.switch"
                    )

                    thresholdRow

                    settingsSwitchRow(
                        title: "逾期催收每日提醒",
                        subtitle: notifyBlocked
                            ? "系统通知权限已关闭，提醒发不出去"
                            : "每天 09:00 · 只提醒查看催收清单，不含金额",
                        showsDivider: notifyBlocked,
                        leading: {
                            SettingsMenuIcon(systemName: "bell",
                                             background: Theme.blueSoft,
                                             ink: Theme.blue)
                        },
                        accessory: {
                            if notifyBlocked {
                                SettingsTagBadge(text: "未生效", warning: true)
                            }
                        },
                        isOn: notifyBinding,
                        disabled: notifySaving,
                        toggleLabel: "逾期催收每日提醒",
                        toggleIdentifier: "notify.switch"
                    )

                    if notifyBlocked {
                        Button {
                            openSystemNotificationSettings()
                        } label: {
                            SettingsMenuRow(title: "打开系统通知设置",
                                           subtitle: "在 iOS 设置里允许探记发送通知",
                                           showsDivider: false,
                                           leading: {
                                               SettingsMenuIcon(systemName: "gearshape",
                                                                background: Theme.paperDeep,
                                                                ink: Theme.ink2)
                                           },
                                           trailing: { SettingsChevron() })
                        }
                        .frame(minHeight: 44)
                        .buttonStyle(.pressable)
                    }
                }
            }
        }
    }

    /// 设置里的原生开关行：整行不再是按钮，语义交给系统 Toggle（读屏也会念“开关”）。
    private func settingsSwitchRow<Leading: View, Accessory: View>(
        title: String,
        subtitle: String,
        showsDivider: Bool,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder accessory: () -> Accessory,
        isOn: Binding<Bool>,
        disabled: Bool,
        toggleLabel: String,
        toggleIdentifier: String
    ) -> some View {
        HStack(spacing: 11) {
            leading()
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.body(14, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Theme.body(10.5))
                    .foregroundStyle(Theme.sub)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(Theme.brandAction)
                .disabled(disabled)
                .accessibilityLabel(toggleLabel)
                .accessibilityIdentifier(toggleIdentifier)
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 13)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(Theme.line)
                    .frame(height: 1)
                    .padding(.leading, 56)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var privacyBinding: Binding<Bool> {
        Binding(get: { model.privacyHidden }, set: { newValue in
            guard !privacyToggling, newValue != model.privacyHidden else { return }
            privacyToggling = true
            Task {
                await model.toggleAmountPrivacy()
                privacyToggling = false
            }
        })
    }

    private var notifyBinding: Binding<Bool> {
        Binding(get: { model.data.notifyEnabled }, set: { newValue in
            guard !notifySaving, newValue != model.data.notifyEnabled else { return }
            notifySaving = true
            Task {
                let ok = await model.setNotifyEnabled(newValue)
                notifySaving = false
                guard ok else {
                    model.showToast("保存失败：通知开关未落盘，请重试")
                    return
                }
                await refreshNotificationStatus()
                if newValue && notificationDenied {
                    model.showToast("已开启，但系统通知权限是关闭的，暂时收不到提醒")
                } else {
                    model.showToast(newValue ? "已开启每日催收提醒" : "已关闭每日催收提醒")
                }
            }
        })
    }

    private func openSystemNotificationSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// 开关开着、但系统通知权限被拒：提醒发不出去。
    private var notifyBlocked: Bool { model.data.notifyEnabled && notificationDenied }

    private func refreshNotificationStatus() async {
        notificationDenied = await Notifications.center.authorizationStatus() == .denied
    }

    /// 尾款催收阈值：只允许 7 / 15 / 30 / 45 四档（与 Web 版一致）。
    private var thresholdRow: some View {
        SettingsMenuRow(title: "尾款催收阈值",
                       subtitle: "超过该天数未收尾款即标记逾期",
                       showsDivider: true,
                       leading: {
                           SettingsMenuIcon(systemName: "bell.badge",
                                            background: Theme.orangeSoft,
                                            ink: Theme.orange)
                       },
                       trailing: {
                           HStack(spacing: 2) {
                               stepperButton(systemName: "minus", label: "降低催收阈值",
                                             delta: -1, disabled: !canDecreaseThreshold)
                               Text("\(model.threshold) 天")
                                   .font(Theme.body(12, weight: .heavy))
                                   .foregroundStyle(Theme.ink)
                                   .frame(minWidth: 52)
                               stepperButton(systemName: "plus", label: "提高催收阈值",
                                             delta: 1, disabled: !canIncreaseThreshold)
                           }
                           .padding(2)
                           .background(Theme.paperDeep.opacity(0.75),
                                       in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                       })
    }

    private static let thresholdOptions = [7, 15, 30, 45]
    private var thresholdIndex: Int { Self.thresholdOptions.firstIndex(of: model.threshold) ?? 0 }
    private var canDecreaseThreshold: Bool { thresholdIndex > 0 }
    private var canIncreaseThreshold: Bool { thresholdIndex < Self.thresholdOptions.count - 1 }

    private func stepperButton(systemName: String, label: String, delta: Int, disabled: Bool) -> some View {
        Button {
            changeThreshold(by: delta)
        } label: {
            Image(systemName: systemName)
                .font(Theme.body(14, weight: .bold))
                .foregroundStyle(Theme.ink)
                .frame(minWidth: 44, minHeight: 44)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.pressable)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(label)
    }

    /// 阈值按 7 / 15 / 30 / 45 逐档步进。
    private func changeThreshold(by delta: Int) {
        let options = Self.thresholdOptions
        let next = options[min(options.count - 1, max(0, thresholdIndex + delta))]
        guard next != model.threshold else { return }
        let delta = next - model.threshold
        Task {
            let ok = await model.changeThreshold(delta)
            model.showToast(ok ? "催收阈值已设为 \(model.threshold) 天" : "保存失败：催收阈值未落盘，请重试")
        }
    }

    // MARK: - 勋章门槛

    /// 勋章门槛：全账号共用一套标准，改完历史日期立即按新门槛重判。
    ///
    /// 对应混合版设置页的「勋章门槛」子页（`src/app/views/settings.js` 的
    /// `medalSettingsHtml`），四项门槛与校验规则同口径。金额门槛只收整数、用数字键盘（用户 2026-12-12 定）。
    private var medalSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("勋章门槛")
            Text("所有账号共用这一套标准。金额按当天订单总价计算，不是实收；修改后历史日期会立即按新门槛重新判定。")
                .font(Theme.body(10.5))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
            CardBox {
                VStack(spacing: 0) {
                    medalRow(emoji: "⭐", title: "忙碌日", unit: "单",
                             keyboard: .numberPad, text: $medalBusyOrders,
                             field: .busyOrders, identifier: "medal.busyOrders")
                    medalRow(emoji: "💰", title: "千元日", unit: nil,
                             keyboard: .numberPad, text: $medalSalesAmount,
                             field: .salesAmount, identifier: "medal.salesAmount")
                    medalRow(emoji: "🔥", title: "爆单", unit: "单",
                             keyboard: .numberPad, text: $medalHotOrders,
                             field: .hotOrders, identifier: "medal.hotOrders")
                    medalRow(emoji: "💎", title: "王牌日", unit: nil,
                             keyboard: .numberPad, text: $medalAceAmount,
                             field: .aceAmount, identifier: "medal.aceAmount")
                    if let medalError {
                        Text(medalError)
                            .font(Theme.body(11.5))
                            .foregroundStyle(Theme.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                    }
                    PrimaryButton(title: "保存门槛") { saveMedalRules() }
                        .accessibilityIdentifier("medal.save")
                        .padding(.top, 14)
                }
            }
        }
        .onAppear(perform: fillMedalRulesIfNeeded)
        .onChange(of: model.mode) { _, _ in
            fillMedalRulesIfNeeded()
        }
        // 导入 / 恢复 / 清空会把门槛换成另一套值：输入框必须跟着换成新值，
        // 否则页面显示的还是旧门槛，看起来像「恢复没生效」。
        .onChange(of: model.medalRules) { _, _ in
            refillMedalRules()
        }
    }

    private func medalRow(emoji: String,
                          title: String,
                          unit: String?,
                          keyboard: UIKeyboardType,
                          text: Binding<String>,
                          field: MedalField,
                          identifier: String) -> some View {
        HStack(spacing: 9) {
            Text(emoji)
                .font(Theme.body(14))
            Text(title)
                .font(Theme.body(13, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 0)
            if let unit {
                Text(unit)
                    .font(Theme.body(11.5))
                    .foregroundStyle(Theme.sub)
            }
            TextField("", text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .font(Theme.body(15, weight: .bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 96)
                .accessibilityIdentifier(identifier)
                .focused($medalField, equals: field)
        }
        .padding(.vertical, 9)
    }

    /// 进入页面或切换数据空间时填充；同一空间内不覆盖用户正在输入的内容。
    private func fillMedalRulesIfNeeded() {
        guard filledMedalMode != model.mode else { return }
        filledMedalMode = model.mode
        refillMedalRules()
    }

    /// 用模型里的当前门槛重填四个输入框。
    private func refillMedalRules() {
        medalError = nil
        let rules = model.medalRules
        medalBusyOrders = String(rules.busyOrders)
        medalSalesAmount = medalAmountText(rules.salesAmount)
        medalHotOrders = String(rules.hotOrders)
        medalAceAmount = medalAmountText(rules.aceAmount)
    }

    /// 金额输入框的初始文本：整数不带小数点，小数最多两位。
    private func medalAmountText(_ value: Double) -> String {
        var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private func saveMedalRules() {
        let busy = Int(medalBusyOrders.trimmingCharacters(in: .whitespaces))
        let hot = Int(medalHotOrders.trimmingCharacters(in: .whitespaces))
        guard let busy, let hot else {
            medalError = "请填写完整的数字"
            return
        }
        // 金额门槛只收整数（用户 2026-12-12 定：金额不要小数）。
        // 导入的旧备份里可能带着小数门槛，照常读；再保存时要改成整数。
        // 拦下时说清是哪一格、现在填的是什么：只写「金额请填整数」的话，用户改的是单数门槛，看不出该动哪一格。
        let salesText = medalSalesAmount.trimmingCharacters(in: .whitespaces)
        let aceText = medalAceAmount.trimmingCharacters(in: .whitespaces)
        guard let sales = Int(salesText), let ace = Int(aceText) else {
            if Int(salesText) == nil {
                medalError = "千元日金额请填整数（当前是「\(salesText.isEmpty ? "空" : salesText)」）"
            } else {
                medalError = "王牌日金额请填整数（当前是「\(aceText.isEmpty ? "空" : aceText)」）"
            }
            return
        }
        let rules = MedalRules(busyOrders: busy, salesAmount: Double(sales), hotOrders: hot, aceAmount: Double(ace))
        Task {
            do {
                try await model.setMedalRules(rules)
                medalError = nil
                model.showToast("勋章门槛已保存")
            } catch {
                medalError = error.localizedDescription
            }
        }
    }

    // MARK: - 数据空间

    private var spaceSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "数据空间") {
                DataSpaceBadge(mode: model.mode)
            }
            CardBox(padding: 2) {
                Button {
                    let target = otherMode
                    Task {
                        let ok = await model.switchMode(target)
                        model.showToast(ok
                                        ? "已切换到「\(target.title)」数据，原数据未改动"
                                        : "切换失败：当前数据仍保留，请先处理保存错误")
                    }
                } label: {
                    SettingsMenuRow(title: "切换到\(otherMode.title)数据",
                                   subtitle: "当前为「\(model.mode.title)」数据 · 两套数据独立保存，切换不会覆盖另一套",
                                   showsDivider: false,
                                   leading: {
                                       SettingsMenuIcon(systemName: "arrow.left.arrow.right",
                                                        background: Theme.ink,
                                                        ink: Theme.card)
                                   },
                                   trailing: { SettingsChevron() })
                }
                .frame(minHeight: 44)
                .buttonStyle(.pressable)
            }
        }
    }

    // MARK: - 危险操作

    private var dangerSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("危险操作")
            CardBox(padding: 2) {
                Button {
                    showClearConfirm = true
                } label: {
                    SettingsMenuRow(title: "清空当前\(model.mode.title)数据",
                                   subtitle: "清空该空间的订单与流水，账号与设置保留；替换前自动备份",
                                   titleColor: Theme.red,
                                   showsDivider: false,
                                   leading: {
                                       SettingsMenuIcon(systemName: "trash",
                                                        background: Theme.red,
                                                        ink: Theme.card)
                                   },
                                   trailing: { SettingsChevron() })
                }
                .frame(minHeight: 44)
                .buttonStyle(.pressable)
            }
        }
    }

    /// 清空：只清订单与流水，账号、服务商预设、阈值、通知开关都留着。
    private func clearCurrentData() {
        let emptied = AppData(orders: [],
                              payments: [],
                              threshold: model.threshold,
                              notifyEnabled: model.data.notifyEnabled,
                              accounts: model.accounts,
                              providers: model.data.providers,
                              medalRules: model.medalRules)
        Task {
            let ok = await model.replaceData(emptied, keepNotifyEnabled: true)
            model.showToast(ok
                            ? "已清空「\(model.mode.title)」空间，替换前数据可在设置页恢复"
                            : "清空失败：数据未被改动")
        }
    }

    /// 恢复确认文案：把要恢复的笔数写清楚（与 Web 版 restoreCheckpoint 同口径）。
    private var restoreConfirmMessage: String {
        guard let payload = model.checkpointPayload() else {
            return "现在没有可用的替换前备份。"
        }
        return "恢复当前「\(model.mode.title)」空间替换前的 \(payload.orders.count) 笔订单和 \(payload.payments.count) 笔流水？当前数据将作为新的替换前备份保留。"
    }

    /// 恢复替换前的数据（恢复点由 replaceData 内部自动维护）。
    private func restoreCheckpoint() {
        Task {
            let ok = await model.restoreFromCheckpoint()
            model.showToast(ok ? "已恢复当前「\(model.mode.title)」空间的替换前数据" : "没有可用的替换前备份")
        }
    }

    // MARK: - 关于与支持

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("关于与支持")
            CardBox(padding: 2) {
                VStack(spacing: 0) {
                    SettingsMenuRow(title: "版本",
                                   subtitle: "探记 · 纯原生 iOS 版",
                                   showsDivider: true,
                                   leading: {
                                       SettingsMenuIcon(systemName: "info.circle",
                                                        background: Theme.blueSoft,
                                                        ink: Theme.blue)
                                   },
                                   trailing: {
                                       SettingsTagBadge(text: SettingsView.versionText)
                                   })
                    SettingsMenuRow(title: "应用说明",
                                   subtitle: "纯本地运行 · 不收集、不上传任何数据",
                                   showsDivider: false,
                                   leading: {
                                       SettingsMenuIcon(systemName: "lock.shield",
                                                        background: Theme.greenSoft,
                                                        ink: Theme.green)
                                   },
                                   trailing: { EmptyView() })
                    Text("探记 · 数据仅存本机，请定期导出 JSON 备份")
                        .font(Theme.body(10.5))
                        .foregroundStyle(Theme.sub)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                        .padding(.bottom, 3)
                }
            }
        }
    }

    /// 版本号（从 bundle 取，测试包里也能显示）。
    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    // MARK: - 导入

    /// 选中备份文件：读失败只提示，不进确认页；读成功进确认页。
    private func handlePickedFile(_ url: URL) {
        // 文件选择器收起：把挂载点一起关掉，避免留一层空白的 sheet。
        showPicker = false
        do {
            // 旧备份没有勋章门槛时沿用当前配置（不是回落默认值），与混合版同口径。
            let parsed = try BackupService.loadImportDetailed(from: url, fallbackMedalRules: model.medalRules)
            let preview = ImportPreview(fileName: url.lastPathComponent, data: parsed.data,
                                        hasNotifyEnabled: parsed.hasNotifyEnabled)
            // 等文件选择器 dismiss 完再切到确认页，避免两个 sheet 抢同一个挂载点。
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                sheet = SettingsSheet(kind: .importPreview(preview))
            }
        } catch {
            model.showToast("不能导入：\(importErrorText(error))")
        }
    }

    /// 导入失败的原因文案：优先用 BackupError 自带的中文说明。
    private func importErrorText(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let message = localized.errorDescription {
            return message
        }
        return error.localizedDescription
    }
}

// MARK: - sheet 载荷

/// 设置页要弹的几种层：账号表单 / 批量改挂 / 导入确认 / 数据结构说明。
struct SettingsSheet: Identifiable {
    enum Kind {
        case account(Account?)
        case assign
        case importPreview(ImportPreview)
        case schema
    }

    let id = UUID()
    let kind: Kind

    init(kind: Kind) {
        self.kind = kind
    }
}

/// 勋章门槛的四个数字输入框（焦点用）。
private enum MedalField {
    case busyOrders, salesAmount, hotOrders, aceAmount
}

// MARK: - 菜单行

/// 设置页菜单行：左侧圆底图标 + 中间标题/副标题 + 右侧标签或箭头（对应 Web 版 .menu-row）。
struct SettingsMenuRow<Leading: View, Trailing: View>: View {
    var title: String
    var subtitle: String?
    /// 第三行小字（如导出后的文件名）：独占一行，不与右侧标签抢位置。
    var footnote: String?
    var titleColor: Color = Theme.ink
    var showsDivider: Bool = true
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 11) {
            leading
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.body(14, weight: .bold))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.body(10.5))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let footnote {
                    Text(footnote)
                        .font(Theme.body(10, weight: .semibold))
                        .foregroundStyle(Theme.green)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.top, 1)
                }
            }
            // 中间列优先占位：右侧状态标签再长也不许压住标题与副标题。
            .layoutPriority(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 13)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(Theme.line)
                    .frame(height: 1)
                    .padding(.leading, 56)
            }
        }
        .contentShape(Rectangle())
    }
}

/// 菜单行左侧的圆底图标。
struct SettingsMenuIcon: View {
    let systemName: String
    let background: Color
    let ink: Color

    var body: some View {
        Image(systemName: systemName)
            .font(Theme.body(13, weight: .semibold))
            .foregroundStyle(ink)
            .frame(minWidth: 33, minHeight: 33)
            .background(background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

/// 菜单行右侧的箭头（对应 Web 版 chevron）。
struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(Theme.body(12, weight: .bold))
            .foregroundStyle(Theme.lineStrong)
    }
}

/// 菜单行右侧的状态标签（对应 Web 版 .tag-badge）。
struct SettingsTagBadge: View {
    let text: String
    /// 关着的状态：用中性灰。「已开启」「已关闭」原先同为蓝色，只差两个字，扫一眼分不出哪一行是关的。
    var off = false
    /// 警示色：开关开着、但实际上没生效的时候用。
    var warning = false

    private var ink: Color {
        if warning { return Theme.orange }
        if off { return Theme.sub }
        return Theme.blue
    }

    private var background: Color {
        if warning { return Theme.orangeSoft }
        if off { return Theme.paperDeep }
        return Theme.blueSoft
    }

    var body: some View {
        Text(text)
            .font(Theme.body(9.5, weight: .heavy))
            .foregroundStyle(ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// 账号头像（对应 Web 版 .acc-avatar）：有头像用图，没有就取昵称首字。
struct AccountAvatar: View {
    let account: Account
    var size: CGFloat = 42

    var body: some View {
        let swatch = AccountPalette.swatch(account.color)
        Group {
            if let avatar = account.avatar, let image = ImageTools.image(fromDataURL: avatar) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                // 首字大小跟着头像走（约四成），换尺寸时不用再单独配字号。
                Text(String(account.name.prefix(1)))
                    .font(Theme.body(size * 0.4, weight: .bold))
                    .foregroundStyle(swatch.ink)
            }
        }
        .frame(width: size, height: size)
        .background(swatch.background)
        .clipShape(Circle())
        .overlay(Circle().stroke(Theme.line, lineWidth: 1))
    }
}

// MARK: - 数据结构说明

/// 数据结构说明弹层（对应 Web 版 `sheet-schema`）。
///
/// 说明本机 SQLite 的四张表：两套数据空间靠 mode 列区分。
struct SettingsSchemaView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // 信息类弹层：叉号关闭，没有主操作。
        FormSheet(title: "数据结构 · SQLite", cancelTitle: "关闭", cancelSystemImage: "xmark",
                  onCancel: { dismiss() }, confirmTitle: nil) {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(SettingsSchemaView.schema)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Color(hex: "#D9E3DA"))
                        .lineSpacing(3)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.heroSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                // 深色代码块自己就是一张卡：不要列表的行底色和内边距，否则会变成卡里套卡。
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            } header: {
                Text("orders / payments / accounts / settings")
            }
        }
    }

    /// 结构说明文本：与 `DataStore` 实际建表语句一致。
    static let schema = """
    -- 探记 · 本机 SQLite 结构
    -- 两套数据空间靠 mode 列区分（work / demo）；本页是去掉 mode 的单数据集视图。
    -- 跨设备搬运请用 JSON 备份，不要直接对拷 .db。

    CREATE TABLE orders (
      id              INTEGER NOT NULL,  -- 订单号
      store           TEXT NOT NULL,     -- 品名 / 商家
      category        TEXT,              -- 店铺类型
      contact         TEXT,              -- 联系人 / 电话
      price           REAL NOT NULL,     -- 成交总价
      deposit         REAL DEFAULT 0,    -- 定金
      appt_at         TEXT,              -- 预约时间
      shot_at         TEXT,              -- 实际拍摄时间
      submitted_at    TEXT,              -- 提审时间
      short_sent_at   TEXT,              -- 副片（短片）发出
      long_sent_at    TEXT,              -- 正片（长片）发出
      deposit_paid_at TEXT,              -- 定金到账时间
      final_paid_at   TEXT,              -- 尾款到账时间
      settle_via      TEXT DEFAULT 'private',  -- private 私收 / douyin 抖音商单
      remind_at       TEXT,              -- 催收备忘：下次提醒时间
      channel         TEXT,              -- 服务商
      partner         TEXT,              -- 组队 / 出镜搭档
      location        TEXT,              -- 地点
      gps_place       TEXT,              -- 到店定位 "lat,lng"
      deliver_main    INTEGER DEFAULT 1, -- 需要正片
      deliver_sub     INTEGER DEFAULT 1, -- 需要副片
      review_result   TEXT DEFAULT '',   -- '' 待审 / pass 合格 / fail 不合格
      published_at    TEXT,              -- 发布时间
      account_id      INTEGER,           -- 所属账号，空 = 未指定
      note            TEXT,
      remind_log      TEXT,              -- 催收跟进痕迹：JSON 数组
      expect_pay_at   TEXT,              -- 平台单预计到账
      created_at TEXT, updated_at TEXT,
      PRIMARY KEY(mode, id)
    );

    CREATE TABLE payments (
      mode     TEXT NOT NULL,
      id       INTEGER PRIMARY KEY AUTOINCREMENT,
      order_id INTEGER,  -- 对应 orders.id
      kind     TEXT,     -- 定金 / 尾款
      amount   REAL,
      paid_at  TEXT,
      method   TEXT,     -- 微信 / 支付宝 / 银行卡 / 抖音商单 / 其他
      note     TEXT
    );

    CREATE TABLE accounts (
      mode       TEXT NOT NULL,
      id         INTEGER NOT NULL,
      name       TEXT NOT NULL,     -- 昵称
      phone      TEXT,              -- 手机号
      douyin     TEXT,              -- 抖音账号
      color      INTEGER DEFAULT 0, -- 标识色 0-7
      avatar     TEXT,              -- 头像 dataURL
      created_at TEXT,
      level      TEXT DEFAULT 'Lv.5', -- 对外登记等级 Lv.5/Lv.6/Lv.7
      PRIMARY KEY(mode, id)
    );

    CREATE TABLE settings (
      scope TEXT NOT NULL,  -- mode（数据空间）
      key   TEXT NOT NULL,  -- json / backup
      value TEXT,
      PRIMARY KEY(scope, key)
    );
    """
}
