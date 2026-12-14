# 探记 · 纯原生 iOS · 开发契约

> 面向所有参与这个工程的实现者（人和 AI）。
> 目标是：**用 SwiftUI 重写混合版（Capacitor + WebView）的全部界面与逻辑**，界面与文案保持一致，并重做导出/导入。

## 0. 基本约束

- 只用系统框架：SwiftUI / UIKit / SQLite3 / Charts / LocalAuthentication / UserNotifications / PhotosUI / CoreLocation。**不引入任何第三方依赖**。
- **最低支持设备：iPhone 15 Pro**（首发系统 iOS 17.0）→ deployment target 锁定 **iOS 17.0**。
  - **不为更低版本做兼容**：不要写 `@available` / `#available` 分支去兼容 iOS 17 以下，
    也不需要为 iPhone 14 及更早机型做适配。iOS 17+ 的 API（`onChange(of:initial:)` 双参版、
    `scrollClipDisabled`、Swift Charts 的 `plotFrame`）可以直接用。
  - 若将来要下调 target，**先量编译错误再动手**：`SWIFT_COMPILATION_MODE=wholemodule` 才会报全
    全部可用性错误（默认分批编译首批失败即中断，会漏报，实测 iOS 16 从「1 处」变成「7 处」，
    iOS 15 从「34 处」变成「108 处」）。
- Swift 5 语言模式；主线程约束用 `@MainActor`。
- 全程简体中文文案，与 Web 版逐句对齐（Web 版原文在 `src/app/` 与 `www/`）。
- 共享文件（`Sources/Model`、`Sources/Logic`、`Sources/Store`、`Sources/Design`、`Sources/Services`、`Sources/App`）除非任务明确要求，**不要改动**；需要新能力时先在回复里说明。
- 视觉走 `Theme` 里的暖纸色系；组件优先复用 `Sources/Design/Components.swift`。
- 构建命令（macOS 27 上 Swift 宏插件的 `sandbox-exec` 不可用，必须带这个开关）：

```bash
cd /Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative
xcodegen generate --spec project.yml
xcodebuild -project TanjiNative.xcodeproj -scheme TanjiNative \
  -sdk iphonesimulator -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' build
```

## 1. 数据模型（`Sources/Model/Models.swift`）

```swift
enum DataSpace { case work, demo }          // 两套数据空间

struct RemindEntry: Codable, Identifiable { var at: String; var note: String }

struct Order: Codable, Identifiable {
    var id: Int
    var store: String          // 品名 / 商家
    var cat: String            // 店铺类型
    var contact: String
    var price: Double
    var deposit: Double
    var appt: String           // 'YYYY-MM-DDTHH:mm' 预约时间
    var shotAt: String?        // 实际拍摄
    var submittedAt: String?   // 提审
    var shortAt: String?       // 副片发出
    var longAt: String?        // 正片发出
    var depositPaidAt: String?
    var finalPaidAt: String?
    var settleVia: String      // "private" 私收 / "douyin" 抖音商单
    var remindAt: String?      // 催收备忘：下次提醒时间
    var channel: String        // 服务商
    var partner: String        // 组队 / 出镜搭档
    var location: String       // 地点
    var gpsPlace: String?      // 到店定位 "lat,lng"
    var deliverMain: Bool      // 需要正片
    var deliverSub: Bool       // 需要副片
    var reviewResult: String   // "" 待审 / "pass" 合格 / "fail" 不合格
    var publishedAt: String?
    var accountId: Int?
    var note: String
    var remindLog: [RemindEntry]?
    var photoThumb: String?    // 随手拍缩略 dataURL
    var expectPayAt: String?   // 平台单预计到账
}

struct Payment: Codable, Identifiable {
    var oid: Int; var kind: String   // "定金" / "尾款"
    var amount: Double; var at: String
    var method: String                // 微信/支付宝/银行卡/抖音商单/其他
    var note: String?
}

struct Account: Codable, Identifiable {
    var id: Int; var name: String; var phone: String; var douyin: String
    var color: Int          // 标识色 0-7
    var avatar: String?     // 头像 dataURL
    var createdAt: String?
    var level: String?      // 对外登记等级 Lv.5/Lv.6/Lv.7；可选，旧备份/旧库没有时按 Lv.5 兜底
}

struct AppData {
    var orders: [Order]; var payments: [Payment]
    var threshold: Int = 15          // 催收阈值
    var notifyEnabled: Bool = true
    var accounts: [Account]
    var providers: [String]
    var medalRules: MedalRules = .standard   // 勋章门槛（两套数据空间各自一份）
}

// 账号对外登记等级（与混合版 ACCOUNT_LEVELS 同口径，便于两版备份互导）
enum AccountLevel: String, CaseIterable, Codable {
    case l5 = "Lv.5"; case l6 = "Lv.6"; case l7 = "Lv.7"
    static let standard: AccountLevel = .l5      // 缺省等级
    static let titles: [String]                   // 合法值集合，导入校验用
}

// 勋章门槛：判定某天拿到哪枚徽标，四档共用一套标准（与混合版 DEFAULT_MEDAL_RULES 同字段同默认值）
struct MedalRules: Codable, Equatable {
    var busyOrders: Int     // ⭐ 忙碌日：当天订单单数 ≥ 即得
    var salesAmount: Double // 💰 千元日：当天订单总价 ≥ 即得（不是实收）
    var hotOrders: Int      // 🔥 爆单：当天订单单数 ≥ 即得
    var aceAmount: Double   // 💎 王牌日：当天订单总价 ≥ 即得
    static let standard = MedalRules(busyOrders: 3, salesAmount: 1000, hotOrders: 5, aceAmount: 2500)
}
```

`Order` / `Payment` / `Account` 的字段名与混合版 JSON 备份**完全一致**，旧备份可原样导入。

**新增字段的兼容口径**（`Account.level`、`AppData.medalRules`）：

- 两个字段都是**可选**：旧备份与旧快照里没有它们，直接写成非可选会让整份解码失败、数据读不出来。
- `Account.level` 缺失或非法 → `levelTitle` 回落到 `Lv.5`；备份里出现非法值（如 `Lv.8`）→ 整份拒收。
- `AppData.medalRules` 缺失 → 按 `MedalRules.standard` 兜底；**旧备份导入时沿用当前配置**而不是回落默认值
  （`BackupService.loadImport(from:fallbackMedalRules:)` 靠 `ParsedBackup.hasMedalRules` 区分
  「备份里恰好是默认值」与「备份里根本没这个字段」）。
- `medalRules` 随数据空间独立保存（走 `SnapshotContent` 的 JSON 快照），不单独建 SQLite 列；
  `accounts.level` 需要单独建列（`level TEXT DEFAULT 'Lv.5'`），老库启动时用
  `PRAGMA table_info` 判存在再 `ALTER TABLE` 补列。

## 2. 业务规则（`Sources/Logic/Logic.swift`）

纯函数，逐条对应 Web 版 `www/logic.js`：

```swift
Logic.workOf(order) -> "待拍摄"/"后期中"/"发片中"/"已交付"
Logic.deliveredAll(order) -> Bool
Logic.deliverLate(order, now) -> Bool
Logic.payOf(order, payments:) -> "待定金"/"待尾款"/"平台结算"/"已结清"
Logic.unDep(order, payments:) / Logic.unFin(...) / Logic.owedOf(...)
Logic.overdueDays(order, payments:, today:) -> Int
Logic.isOver(order, payments:, threshold:, today:) -> Bool
Logic.snoozed(order, nowString:) -> Bool
Logic.expectOverdue(order, payments:, today:) -> Int
Logic.remindCount(order) / Logic.lastRemind(order)
Logic.apptOverlap(orders, date, time, excludeId) -> Overlap{same, overlap}
Logic.statsFor(orders:payments:period:list:now:) -> Stats{start,deals,paid,done,dealSum,paidSum}
Logic.upcomingByDay(orders, fromISO:, days:) -> [DaySummary{day,count,sum}]
Logic.dayBadge(count:sum:rules:) -> Badge?   // ⭐忙碌日 🔥爆单 💰千元日 💎王牌日（取当天最高一档）
Logic.validateMedalRules(MedalRules) throws -> MedalRules   // 门槛校验，文案与混合版一致
Logic.isMoneyAmount(Double) -> Bool         // 金额最多两位小数
Logic.moneyCents / Logic.orderMoney / Logic.paymentSpec
```

金额**输入**一律只收整数、用 `.numberPad`（用户 2026-12-12 定，与 Web 版「最多两位小数」不同）：
订单表单 `OrderFormView.parseMoney` / `OrderFormView.moneyCents(text:existing:blankZero:)`、
收款表单 `PaymentFormView.parseAmount`、勋章门槛在 `SettingsView.saveMedalRules` 里按 `Int` 解析。
读旧数据和导入备份仍走 `Logic.moneyCents` / `isMoneyAmount`（接受两位小数），别改成只收整数。
没改动的金额沿用原值：编辑订单时输入框文字等于原金额、收款表单预填的待收额原样确认，都不过整数校验。

## 3. 格式化（`Sources/Logic/Format.swift`）

```swift
Format.today() -> "YYYY-MM-DD"
Format.nowString() / Logic.nowString() -> "YYYY-MM-DDTHH:mm"
Format.dayString(date) / Format.localString(date)
Format.parseLocal(_:) -> Date?      // 严格校验，回读确认
Format.parseDay(_:) -> Date?
Format.fmtD / fmtHM / fmtDT         // "M-DD" / "HH:mm" / "M-DD HH:mm"
Format.fmtMoney(value, masked:)     // "¥1,234.5" 或 "¥✱✱✱"
Format.moneyText(value)             // 不带符号
Format.compactMoney(value)          // "1.28万"
Format.dowOf(dayString) -> "一"…"日"
Format.relativeDayLabel(day, baseDay:) -> "2026-11-28 周五 · 今天"
Format.dayOffset(days) / Format.localOffset(days, hourMinute:)
Format.round2(value)
Format.phoneNumbers(in:) -> [String]       // 联系方式里像电话的片段（5–20 位数字；带 * 的打码号码不算）
Format.dialURL(for:) -> URL?               // "tel:" + 去掉分隔符的号码
```

## 4. 状态中枢（`Sources/App/AppModel.swift`）

`@EnvironmentObject var model: AppModel`

```swift
model.data            // 当前数据空间的 AppData（只读）
model.mode            // DataSpace
model.ready / model.busy
model.status          // 存储状态文案（nil = 正常；保存过程中会短暂是「正在保存…」）
model.storageAlert    // 要一直挂横幅的异常文案（nil = 正常；「正在保存…」不算）
model.privacyHidden   // 金额隐私（只能经 Face ID 切换）
model.accountFilter: Int?   // 全局账号筛选（nil = 全部）
model.orderQuery / model.orderChip / model.payBucket / model.statsPeriod
model.selectedDay / model.tripMonth
model.today             // 当前自然日；跨日/回前台由 refreshDayContext() 刷新
model.needsDataSpaceChoice   // 全新安装尚未选工作/演示空间
model.settingsPresented       // 设置页 sheet

model.filteredOrders / model.filteredPayments   // 已按账号筛选
model.isMultiAccount / model.accounts / model.orders / model.payments / model.threshold
model.medalRules        // 当前数据空间的勋章门槛（MedalRules）
model.overdueBadgeCount
model.account(_:) / model.order(_:) / model.payments(of:)
model.providerList

await model.load()
model.refreshDayContext(now:)   // 午夜、系统时间/时区变化或回前台调用；原“今天”被选中时跟着翻篇
await model.completeInitialSpaceChoice(DataSpace) -> Bool   // 首次启动的空间选择
await model.save() -> Bool            // 是否落盘成功
await model.replaceData(AppData, keepNotifyEnabled:) -> Bool
await model.restoreFromCheckpoint() -> Bool
model.checkpointPayload() -> AppData?
await model.switchMode(DataSpace) -> Bool
await model.upsertAccount(Account) / deleteAccount(Int) -> Bool
await model.assignOrders(ids: Set<Int>, to: Int) -> Bool     // 把勾选的订单改挂到账号
await model.assignUnassigned(to: Int)  // 全部未指定的一把改挂（现在没有调用方，改挂走 assignOrders）
model.nextAccountId() / nextOrderId()
await model.saveOrder(Order) / deleteOrder(Int) -> Bool
await model.saveOrders([Order], discarding: [Int]) -> Bool   // 多账号新建拆单：整批一次落盘；discarding 是上次提交失败留在内存里的那批 id，这次没再用到的先摘掉
model.undoAction(for: Payment) -> ToastAction   // 收款 / 补记后的提示条「撤销」：只回滚这一笔
await model.undoPayment(Payment, marker: ReceiptMarker) -> Bool   // 流水或已收标记落盘后变过就不撤，提示「这笔收款已被改动，无法撤销」
await model.markReceiptPaid(orderId: Int, kind: String) -> Payment?   // 补记某一期已收，返回刚写的那笔（给撤销用）
model.selectTripDay(String)   // 选中行程页的某一天，不在当前月份就翻月
await model.duplicateOrder(id: Int) -> Order?   // 复制订单：照抄商家 / 金额 / 预约时间 / 账号等，进度、流水痕迹、照片、定位不带
GeoStore.mapURL(for: String) -> URL?   // 地点 → Apple 地图链接（https://maps.apple.com/?q=…）
await model.retryStorage() -> Bool   // 存储异常横幅的「重试」：读失败就重新装载，保存失败就再落一次盘
model.exportBackupFromBanner()   // 存储异常横幅的「导出备份」：内存里的数据导成 JSON，和设置页同一份
OrdersView.chipItems(for: [Order]) -> [(String, String)]   // 订单页五段筛选的标题和笔数
await model.advance(order, field: .shot/.submitted/.short/.long) -> Bool
await model.toggleReceipt(orderId:, kind: "定金"/"尾款") -> Bool
await model.revokeReceipt(orderId:, kind: "定金"/"尾款") -> Bool   // 撤销这一期全部痕迹（流水 + 旧标记），部分收款也能撤
await model.addPayment(Payment) / deletePayment(Payment) -> Bool   // deletePayment 只删具体那一条，不按 Payment.id 整批删
model.restoreDeletedPaymentAction(for: Payment) -> ToastAction     // 删除单笔流水后的「撤销」
await model.setRemind(orderId:, days: 1/3/7) / clearRemind(orderId:) -> Bool
await model.addRemindEntry(orderId:, note:) -> Bool
await model.setExpectPayAt(orderId:, value:) / setReviewResult(orderId:, value:) / setPublishedAt(orderId:, value:) -> Bool
await model.setOrderAccount(orderId:, accountId:) -> Bool
await model.changeThreshold(±1) / setNotifyEnabled(Bool) -> Bool
await model.rememberProvider(String)
await model.toggleAmountPrivacy()      // Face ID 校验后切换
try await model.setMedalRules(MedalRules)   // 先校验再落库，改完历史日期立即按新门槛重判
model.showToast("文案")

// 提示条宿主仲裁（ToastHost.swift 用）
nav.registerToastHost(UUID) / nav.unregisterToastHost(UUID)
nav.activeToastHostID: UUID?        // 当前该显示提示条的宿主（栈顶）
TabSwitcher.open(AppTab)            // 页面跨 Tab 跳转；不订阅 selectedTab，避免切页重算页面
```

**写接口统一返回 `Bool`（是否落盘成功）**：落盘失败时返回 `false`，内存里的改动保留，
横幅（`model.storageAlert`）会说明原因。调用方**只在返回 `true` 时弹「已保存 / 已删除」这类成功提示**。

**`advance` 的连击保护**：同一张单在 `AppModel.advanceDebounce`（默认 0.8 秒）内再次推进直接返回 `false`。
「下一步」按钮是原地替换的，不挡的话快速双击会连跳两步。

**`NavigationState`（`nav`）**：标签页选择与提示条宿主栈单独一个 `ObservableObject`，
经 `.environmentObject(nav)` 注入。切 Tab、登记/注销宿主只让订阅它的视图失效，
不会连带把五个标签页里所有读 `model` 的页面全部重算一遍。

```swift
nav.selectedTab          // 当前标签页（AppTab：home/trip/orders/pay/stats）
```

**跨标签跳转**：页面里用注入的 `TabSwitcher.open(.trip)`（`.home` / `.trip` / `.orders` / `.pay` / `.stats`），
不要弹「请在底部切到…」这种提示。**不要为了切 Tab 让页面直接 `@EnvironmentObject var nav: NavigationState`**：
那会让该页面订阅每次 `selectedTab` 变化，点一次底部标签就整页重算一次（首页曾因此重算整套列表）。
`RootView` 负责把 `TabSwitcher` 接到 `NavigationState`；`TabView(selection:)` 和 `ToastHost` 仍订阅 `NavigationState`。
`OrderFormView` 在 sheet 内读取当前 tab 用于保存后的跳转，不受这条规则影响。
跳转前先预置目标页的筛选状态（如 `model.statsPeriod = "M"`、`model.payBucket = "over"`）。

## 4.1 测试约定

- UI 测试启动参数（都只在 Debug 构建生效，见 `Sources/App/DebugSelfCheck.swift`）：
  - `-tanji-reset`：把数据重置成 Demo 种子。UI 测试会推进订单状态、打卡，
    不重置的话后一个用例的起点会被前一个改掉。Debug 下带这个参数还会跳过全新安装的
    数据空间选择页并把当前空间记成演示，保证测试起点仍是 Demo。
  - `-tanji-privacy-hidden` / `-tanji-privacy-visible`：强制金额隐藏 / 可见。
    隐藏状态跨启动保留，上一个用例留下的会影响下一个；要「金额可见」开头的用例带上后者。两个都给时以隐藏为准。
  - `-tanji-notify-denied`：把通知中心换成「系统权限已被拒」的假实现（XCUITest 没法重置通知权限）。
  - `-tanji-tab N` / `-tanji-settings` / `-tanji-form`：启动后直接落到某个 Tab / 打开设置 / 弹出新建预约表单。
  - `-tanji-import`：和 `-tanji-settings` 一起给，打开设置后直接弹出「恢复 JSON 备份」预览
    （系统文件选择器自动化点不进去，截图自测用）。
  - `-tanji-export` / `-tanji-toast` / `-tanji-toast-clear`：导出三份备份 / 立刻弹一条提示条（后者不着色，核对玻璃用）。
- 定位元素**优先用 `accessibilityIdentifier`**：`order.row.<id>`、`export.json` 等。
  当前可用的标识：
  `order.row.<id>`、`order.field.store` / `order.field.price`、`order.save`、`order.account.<id>`（新建表单的账号药丸）、`order.account.multiHint`（选中两个以上账号时的拆单提示）、`share.preview.image`（分享预览图）、`share.confirm`（分享 / 保存图片）、`export.<kind>`、
  `account.add`、`account.row.<id>`、`account.field.name` / `account.field.phone` / `account.field.douyin`、
  `account.level.Lv.5` / `account.level.Lv.6` / `account.level.Lv.7`、`account.save`、
  `medal.busyOrders` / `medal.salesAmount` / `medal.hotOrders` / `medal.aceAmount`、`medal.save`、
  `payment.amount` / `payment.save` / `payment.privacyNotice`、`remind.save`、
  `privacy.toggle`（顶栏金额眼睛）、`privacy.switch` / `notify.switch`（设置页原生开关）、
  `pay.ledger`（全部流水入口）、`space.choose.work` / `space.choose.demo`（首次启动空间选择）、
  `storage.alert`（存储异常横幅）、
  `keyboard.done`（数字键盘上方的「完成」浮钮）、`avatar.crop.confirm`。
- `.plain` 按钮的可访问性标签是「标题 + 副标题」的拼接串，
  只能用 `label CONTAINS` 匹配，**不能等值匹配**。
  （订单行的行内推进按钮例外：标签固定写成「标记提审：商家名」这种格式。）
- 首页首屏卡片有三种形态（下一站 / 今天的店都拍完了 / 今天没有安排），
  取决于当天数据状态，断言要接受任一分支。
- `UITests/TanjiLayoutProbe.swift` 是**人工版面核对工具**：只截图、不断言，
  一轮 5 个 Tab 约 4–5 分钟，因此 `npm run ios:test` 默认用
  `-skip-testing:TanjiNativeUITests/TanjiLayoutProbe` 跳过它。
  需要核对版面时单独跑：

  ```bash
  xcodebuild test -project ios/TanjiNative/TanjiNative.xcodeproj -scheme TanjiNative \
    -destination 'platform=iOS Simulator,name=iPhone 17' \
    -only-testing:TanjiNativeUITests/TanjiLayoutProbe \
    -resultBundlePath /tmp/probe.xcresult \
    OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'
  xcrun xcresulttool export attachments --path /tmp/probe.xcresult --output-path /tmp/probe
  ```

  两条坑：滚动必须用**长距离坐标拖动**（dy 0.5 → 0.05），短 `swipeUp`
  在 iOS 26 浮动标签栏下滚不动，会误判成「内容被标签栏压住」；
  截图按 `suggestedHumanReadableName` 认页面，别按文件名猜。

  探针有两个用例，分别单独跑：
  - `TanjiLayoutProbe/testCaptureScrolledPages`：5 个 Tab 的首屏与滚到底截图（约 4–5 分钟）。
  - `TanjiLayoutProbe/testCaptureSettings`：设置页「勋章门槛」分区、账号表单等级 chip、
    账号行副标题排版（约 30 秒）。

  ```bash
  # 只跑设置页那一段
  xcodebuild test -project ios/TanjiNative/TanjiNative.xcodeproj -scheme TanjiNative \
    -destination 'platform=iOS Simulator,name=iPhone 17' \
    -only-testing:TanjiNativeUITests/TanjiLayoutProbe/testCaptureSettings \
    -resultBundlePath /tmp/probe.xcresult \
    OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'
  ```

## 5. 界面组件（`Sources/Design/Components.swift`）

```swift
ScreenBackground                       // 页面底色
AppHeader(eyebrow:, title:, subtitle:, trailing:)   // 顶栏
SectionTitle("标题") { trailing }       // 分区标题
CardBox { content }                     // 卡片
Chip(text:ink:background:)  / Chip.work(_:) / Chip.pay(_:) / Chip.method(_:)
AccountFilterBar                        // 账号筛选条
MoneyText(value:masked:font:color:)    // 金额（隐私打码）
MiniStat(value:label:valueColor:)
PrimaryButton(title:systemImage:tint:action:) / GhostButton(...)
IconButton(systemName:active:accessibility:action:)
SegmentedTabs(items:selection:)
PrivacyToggleButton()                   // 顶栏的金额眼睛开关（图标与无障碍标签统一在这里）
storageAlertBar()                       // 存储异常横幅：根视图和每个 sheet 内容都要挂
keyboardDoneOverlay(focused:)           // 数字键盘上方的「完成」浮钮；表单挂在 FormSheet 外层
RowItem(title:subtitle:titleColor:leading:trailing:)
AccountBadge(account:compact:)
AccountMark(account:side:fontSize:)     // 账号头像圆点（标识与账号单选药丸共用）
EmptyState(title:subtitle:systemImage:) // 图标跟场景走（camera / banknote / paperplane…）
SearchField(text:$placeholder:)
ToastOverlay(message:)                  // 提示条本体（在 ToastHost.swift）
OrderRow(order:account:work:pay:price:masked:footnote:owedText:owedColor:extraChips:bottomPadding:onTap:)
CompactOrderRow(order:account:work:pay:price:masked:leading:footnote:showAccount:onTap:)
Button 的 .pressable 样式               // 自绘按钮的按压态；自绘按钮一律用它，不用 .plain

// 表单弹层外壳（Sources/Design/FormSheet.swift，约定见 5.3）
FormSheet(title:onCancel:confirmTitle:confirmDisabled:confirmIdentifier:tools:onConfirm:) { Sections }
FormFieldRow("标签") { content }
FormChoiceChip(title:selected:identifier:accessibilityLabel:action:)
```

配色：`Theme.paper / card / ink / sub / line / brand / brandInk / green / orange / red / blue / purple`，
`Theme.display(_:)` 是衬线标题字体，`Theme.body(_:weight:)` 是正文。

**键盘上方的「完成」统一用 `keyboardDoneOverlay(focused:)`**，表单里用 `@FocusState` 判断数字输入框是否聚焦。
不要用 `ToolbarItem(placement: .keyboard)`：表单弹层原先没有导航栈时它根本不渲染（2026-12-07 在 iOS 27.2 模拟器实测）；
现在表单都包在 `FormSheet` 的 `NavigationStack` 里（2026-12-09 起），系统键盘工具条在这批输入框上是否可用**没有重新验证**，
而且输入框底层不是 `UITextField`，挂不了 UIKit 附件栏，所以不换。
原先这里记的「把弹层包进 `NavigationStack` 会让弹层撑成全屏高度」在 2026-12-09 复测**没有复现**
（同一台 iOS 27.2 模拟器，sheet 顶部的留白不变）。

## 5.1 提示条宿主（`Sources/Design/ToastHost.swift`）

提示条会被 `.sheet` 盖住，**不能只挂在 `RootView`**。规则：

```swift
// 任何会弹提示的页面层级，在 body 末尾加：
someView.toastHost()

// 页面顶栏加（上报高度，提示条自动下沉避让，不要写死像素值）：
someHeader.toastTopAnchor()
```

- `toastHost()` 的宿主在 `NavigationState.toastHostStack` 里登记；同一时刻只有栈顶（最上层）宿主渲染提示条。
- 标签页用 `toastHost(tab:)`：宿主常驻、不进栈，靠 `nav.selectedTab` 判定是否渲染。
  只有当前标签页且栈空（没有 sheet / 详情页宿主压着）时才画。
  不要回到「只在当前标签页挂宿主」的条件写法：切 Tab 时 if/else 分支一翻转，
  SwiftUI 认定视图身份变了，旧页销毁、新页从零重建。
- 顶层是 `RootView`，各 sheet 内容各自是独立宿主；sheet 打开时它压过根层宿主，关闭后根层恢复。
- `toastTopAnchor()` 用 `PreferenceKey` 上报顶栏高度，宿主读它决定下沉量；顶栏文案或字号变了也不会压住标题。

## 5.2 排版约定（固定宽度必须先量字宽）

- **文字塞进固定宽度容器前，先实测字宽再定宽**。`Theme.display`（衬线）
  的数字明显比 `Theme.body` 宽：`display(21)` 下「09:00」实测 60pt，
  给 52pt 会被截成「09:…」，给 50pt 还会折成两行「09:3 / 0」。
- 固定宽度里的 `Text` 要加 `.lineLimit(1)` + `.fixedSize(horizontal: true, vertical: false)`，
  让它保持单行，由容器 padding 吸收压缩，而不是把字挤到换行。
- **金额用 `MoneyText` 并加 `.layoutPriority(1)`**：同行还有其它元素时，
  金额不能被压成极小字号或省略号。
- 标签行用 `WrapLayout` 而不是 `HStack`：对齐 Web 版
  `.chiprow{display:flex;gap:6px;flex-wrap:wrap}`，窄容器里折行而不是溢出。
- 顶栏右侧的胶囊按钮（首页/行程/订单的「+ 预约」）文字必须单行：
  按钮宽度会被标题挤掉，文字若可换行就会排成「+ 预 / 约」两行。

```swift
WrapLayout(spacing: 6, lineSpacing: 6) { ... }   // 标签行折行（Sources/Design/WrapLayout.swift）
```

## 5.3 表单弹层（`Sources/Design/FormSheet.swift`）

订单、收款、催收跟进、到账日、账号五个表单，加上改挂账号、批量改挂、恢复备份、数据结构说明、行程分享预览五个弹层，
都是「系统导航栏 + 内嵌分组列表」，外壳统一用 `FormSheet`。
用户明确要的是正宗 iOS 风格，不要再改回自绘顶栏 + 下划线平铺行。

- **导航栏**：左「取消」· 标题居中 · 右主操作（加粗）。主操作的可访问性标识用 `confirmIdentifier` 传
  （`order.save` / `payment.save` / `remind.save` / `account.save`），表单底部不再放 `PrimaryButton`。
- **`.toolbar` 必须挂在 `NavigationStack` 里面的 `List` 上**。挂在栈外面时 sheet 没有可挂的导航栏，
  标题还在、左右按钮却整组不出现（2026-12-09 实测，自动化仍找得到「取消」，截图才发现）。
- **附加按钮（`tools`）和主操作之间放 `ToolbarSpacer(.fixed, placement: .topBarTrailing)`**（iOS 26+，
  包在 `#available` 里），两个按钮才各占一个玻璃胶囊。只拆成两个同 placement 的 `ToolbarItem` 不够，
  系统照样并进同一个胶囊，主操作就和不相干的按钮挤在一起（账号表单的「隐私开关 + 添加」，2026-12-10 实测）。
- **校验和落盘失败用系统 `.alert`**（标题「请检查一下」，只有「好」）：保存按钮在导航栏上，
  用户可能停在表单顶部，页内红字不在屏幕里。同一视图只挂一个 alert，所以并进各表单原有的 `FormAlert` 枚举。
- **不写装饰性的分组小标题**（「去哪拍」「什么时候 · 怎么结」这类只把字段名重说一遍的都算）。
  字段自己说不清时用 Section footer。
- **选项少的单选直接摆出来**（`FormChoiceChip` + `WrapLayout`），不用 `Menu` / `Picker` 让用户多点一下。
  「账号归属」只能在已有账号里选，没有「未指定」；新建时可多选（选中的每个账号各建一笔独立订单，编号连续；选中的药丸带对勾，标签行右侧写「可多选」，选中两个以上时下面提示「保存后给这 N 个账号各建一笔订单」），编辑时仍是单选。「结算方式」「送审结果」同样是摆出来的单选。
  选项多且文字短的（「类型」16 个）才用原生 `Picker` 行。
- **一行放不下的内容别硬塞**：insetGrouped 每行内容宽约 320pt（393pt 机型），超宽的行系统会居中摆放，
  左右各凸出一截、和上下行对不齐（2026-12-09「预约时间」实测）。`FormFieldRow` 只适合「短标签 + 窄控件」；
  标签加多个控件 / 药丸放不进一行时，标签独占一行、控件另起一行
  （订单表单的 `appointmentRow` / `providerBlock` / `settleViaBlock`，收款表单的 `paidAtRow`）。日期和时间保持两个独立的紧凑 `DatePicker`：
  UI 测试按系统标签「日期选择器」定位，合并成一个会找不到。
- **关闭按钮是「取消」**：UI 测试里关这些表单找 `app.buttons["取消"]`。没有主操作的弹层传 `confirmTitle: nil`
  （改挂账号、批量改挂、恢复备份）；信息类弹层用叉号：`cancelTitle: "关闭", cancelSystemImage: "xmark"`（数据结构说明）。
- **会替换数据的操作不放导航栏**：批量改挂的「改挂选中的 N 笔」、恢复备份的「确认替换并恢复」钉在底部，
  用 `.safeAreaInset(edge: .bottom)` 挂在 `FormSheet` 外面，底板 `.regularMaterial`。
- **行程分享是一张图片**（`Features/Trip/ScheduleShareSheet.swift`）：`ImageRenderer` 把 1080pt 宽的版面渲染成
  2160px 的 PNG，颜色、字号全部写死（不跟深色模式、文字大小变）；先预览，再点钉在底部的 `ShareLink`
  「分享 / 保存图片」，文件名「拍摄行程-YYYY-MM-DD.png」。不含金额。首页分享今天，行程页分享选中日。
- **订单详情和设置页是系统导航栏**：详情标题「订单 #N」，左边叉号（标签「关闭」）、右边「编辑订单」；
  店名抬头放在内容里占满整行。提示条宿主（`toastHost()`）和 `storageAlertBar()` 挂在导航栈里面的内容上。
- **不写标语式的副标题**（「钱要收回，过程也要留得清。」这类只重复页面用途的句子）；
  说明行只放信息（首页的日期和数量、订单页的笔数）或操作提示。
- **分组列表里屏幕外的行不会实例化**：UI 测试找第二屏的输入框要先滚到它出现再断言（详情拨号用例）。
- **收款卡片的跟进状态整行可点**，行尾是不带底色的「记一次跟进」文字链接；这五个字 UI 测试按包含匹配。
- **详情页的「收定金 / 收尾款」并排各占一半**（用户 2026-12-12 定：通栏的大按钮太大，与 Web 版一颗占一行不同）：
  42pt 高，和下面「补记 / 撤销」一行对齐；只剩一颗时占左半边，不撑回整行。
  字号放大到并排放不下时（`ViewThatFits`）退回竖着叠、各占整行。按钮上仍带金额，按文案包含匹配。
- **收款后的提示条带「撤销」**：收款表单确认、详情页「补记…已收」之后，提示条右侧有「撤销」
  （标识 `toast.action`，可访问性标签「撤销这笔收款」，和确认弹窗的「撤销」区分开），停 5 秒（普通提示 2.4 秒）。点一下只回滚刚记的那一笔；
  那一笔流水或订单的已收标记落盘后变过就不撤。
- **新建预约保存后跳到行程页**：选中表单里填的预约日期、翻到那个月、切到行程页，再弹
  「已添加预约：商家名」。编辑保存不跳。UI 测试要等它跳完（`waitForTripJump()`）再点别的标签。
- **复制订单只放详情页右上角**（`order.duplicate`，用户 2026-12-12 定：订单列表不做左滑）：
  点了先落库一笔副本、详情页切到副本并打开编辑表单，提示「已复制订单，正在编辑副本」；
  不保存直接关掉，副本也留着。编号取最大编号加 1。
- **地点有值时详情页「地点」格右侧有「导航」**（`order.navigate`）：用 Apple 地图查这个地点，
  不需要权限。「记录当前位置 / 看位置」不做，不申请定位权限。
- **存储异常横幅带两个按钮**：`storage.retry`（重新装载或再存一次）、`storage.export`（导出 JSON 备份）。
  横幅只把图标和文字合成一个元素，两个按钮各自独立。
- **订单页筛选五段各带笔数**（用户 2026-12-12 定：保持五段，不恢复 Web 版的六段）：
  笔数在账号筛选后的全部订单里数，不受搜索词和当前选中段影响。UI 测试找分段按「label BEGINSWITH」匹配，不能等值匹配。
- **收款页「最近收款」旁有「导出流水 ›」**（`pay.export`）：导出的是和设置页「导出 CSV」同一份文件；
  卡片底部有「全部流水」入口（`pay.ledger`），订单详情也列出这张单的逐笔流水。
- **单笔流水可删**：详情页流水行与「全部流水」行尾的「…」菜单确认后只删那一笔，提示条带「撤销」；
  整期「撤销定金/尾款记录」仍保留，但文案明确写「全部」。
- **数据空间必须始终可辨**：全新安装先弹空间选择页；设置页「数据空间」标题带当前空间徽标；
  切换行标题直接写「切换到工作/演示数据」；清空、导入、恢复确认与备份说明都要带当前空间名。
  演示模式在五个主页面的大标题下方显示「演示数据 · 仅供试用」。
- **设置页的开关原生化**：隐私模式、每日提醒用真正的 `Toggle`（不再是整行按钮），
  权限被拒时卡片里另起一行「打开系统通知设置」；阈值 ± 到边界时禁用并带读屏标签。
- **选中态药丸不要用系统 `borderedProminent` + 动态浅色 tint**：深色下主题 `Theme.ink` 会接近白色，
  系统仍按浅底取白字，整颗药丸无法阅读。统一用 `Theme.ink` 背景 + `Theme.onAccent` 文字的自绘样式
  （或固定深墨绿），并标 `.accessibilityAddTraits(.isSelected)`。
- **账号色板用 4×2 网格**，每格命中区 ≥ 44pt；账号色 `ink` 在浅色下已加深，和自身 `background`、
  选中态 `onAccent` 都要过 4.5:1（`ThemeTests` 有逐色断言）。
- **订单表单的字段顺序**：第一组是商家、总价、定金、预约时间（高频录入首屏完成）；地点、类型、账号归属、
  结算、服务商放第二组；组队、正片/副片、送审、联系方式、备注放第三组。
- **订单页行内也支持「标记已拍摄」**；首页、详情、列表都只写「标记已拍摄」——原生版不拍照、不取定位，
  不使用容易误解的「到店打卡」。
- **金额隐藏时图表整体换成说明**：每日实收图在打码状态下不渲染柱子、摘要、最高单日日期，
  也不留给 Swift Charts 自动生成无障碍数值的机会；渠道占比条在隐藏时只留中性轨道。
- **行程页左右滑切日**：横向位移 ≥ 56、纵向 ≤ 48、横向 ≥ 纵向 × 1.35、0.8 秒内滑完；左滑去后一天。
  手势只挂在月历和当日行程两块上，「未来 7 天」横条上的滑动是横条自己的滚动。
- **每日实收图在没有实收时显示 `EmptyState`**，不画空图，也不显示全 0 的摘要格。
- `.toastHost()` 由 `FormSheet` 挂在 List 上（提示条落在导航栏下方），表单不要再挂一次；
  `keyboardDoneOverlay(focused:)`、`storageAlertBar()`、`interactiveDismissDisabled`、`.alert` 挂在 `FormSheet` 外层。
- `listRowBackground(Theme.card)` 挂在内容上会透传给 footer；页脚要露出纸色底时，在页脚的 `Text` 上加 `.listRowBackground(Color.clear)`。

## 6. 服务（`Sources/Services/`）

```swift
// 导出：写进沙盒 Documents（「文件」App 里的「探记」文件夹）
BackupService.exportJSON(AppData) throws -> URL        // 探记-备份-YYYY-MM-DD.json
BackupService.exportCSV(AppData) throws -> URL         // 探记-导出-YYYY-MM-DD.csv
BackupService.exportSQLite() throws -> URL              // 探记-YYYY-MM-DD.db
BackupService.exportCheckpoint(AppData) throws -> URL   // 探记-替换前备份-YYYY-MM-DD.json
BackupService.loadImport(from: URL, fallbackMedalRules: MedalRules = .standard) throws -> AppData
                                         // 读取 + 校验（不落库）；旧备份无门槛时沿用当前配置
BackupService.exportFolder() -> URL                    // Documents 目录

// 通知
Notifications.ensurePermission() async -> Bool
Notifications.syncDaily(orders:payments:threshold:notifyEnabled:mode:) async
Notifications.syncDeliver(orders:mode:) async
Notifications.scheduleSnooze(order:days:mode:) async
Notifications.cancelSnooze(orderId:mode:) / cancelOrder(...) / cancelMode(...)

// 金额隐私
AmountPrivacy.isHidden / setHidden(_:) / authenticate(reason:) async throws

// 图片
ImageTools.image(fromDataURL:) -> UIImage?
ImageTools.avatarDataURL(from: UIImage) -> String?    // 正方裁剪 128px，≤200KB
ImageTools.croppedSquare(_:zoom:offset:viewport:) -> UIImage   // 按头像裁剪页的缩放 / 偏移取正方形
ImageTools.doorThumbDataURL(from: UIImage) -> String? // ≤12KB

// 定位串
GeoStore.parse(_:) / isValid(_:) / label(_:)
```

## 7. 弹层 API（各页面共用，签名固定，不要改动）

```swift
// 新建 / 编辑订单（传 nil = 新建）
struct OrderFormView: View {
    let order: Order?
    var presetAppt: String?
    var onSaved: (() -> Void)?
}

// 订单详情
struct OrderDetailView: View {
    let order: Order
    var onChanged: (() -> Void)?    // 数据变化后回调（详情内部自行刷新）
}

// 确认收款（金额可改）
struct PaymentFormView: View {
    let order: Order
    var kind: String                // "定金" / "尾款"
    var onSaved: (() -> Void)?
}

// 全部流水（当前账号筛选范围内）；单笔删除有确认与提示条撤销
struct PaymentLedgerView: View {}

// 记一次催收跟进
struct RemindLogView: View {
    let order: Order
    var onSaved: (() -> Void)?
}

// 平台单预计到账日
struct ExpectPayView: View {
    let order: Order
    var onSaved: (() -> Void)?
}

// 新建 / 编辑账号（传 nil = 新建）
struct AccountFormView: View {
    let account: Account?
    var onSaved: (() -> Void)?
}

// 批量改挂：逐单勾选未指定账号的订单（默认全选），再选目标账号
struct AssignAccountView: View {
    var onSaved: (() -> Void)?
}

// 头像裁剪页（选完图先弹它，确认后才写进账号）
struct AvatarCropView: View {
    let image: UIImage
    let onConfirm: (UIImage) -> Void
}

// 系统原生文件选择器（导入用），默认定位到「探记」文件夹
struct DocumentPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
}
```

详情页「送审结果」点到的是当前结果就清掉，提示「已清除送审结果」（与 Web 版 set-review 一致）。

弹层统一用 `.sheet(item:)` / `.sheet(isPresented:)` 呈现，内部 `@Environment(\.dismiss) private var dismiss` 关闭。
其中 `OrderFormView` / `PaymentFormView` / `RemindLogView` / `ExpectPayView` / `AccountFormView` 的界面层是
`FormSheet`（见 5.3）；`AssignAccountView` / `ImportBackupView` / `PaymentLedgerView` / `SettingsSchemaView`
和详情里的改挂账号弹层也是。
这些 `init` 签名和回调不变。

## 8. Web 版对应源码（写界面前必读）

| 页面 | Web 源码 | 原生文件 |
|---|---|---|
| 首页 | `src/app/views/home.js` | `Sources/Features/Home/HomeView.swift` |
| 行程 | `src/app/views/trip.js` | `Sources/Features/Trip/TripView.swift` |
| 订单 | `src/app/views/orders.js` + `src/app/detail.js` + `src/app/order-forms.js` | `Sources/Features/Orders/` |
| 收款 | `src/app/views/pay.js` + `src/app/order-actions.js` | `Sources/Features/Pay/` |
| 统计 | `src/app/views/stats.js` + `src/app/stats.js` | `Sources/Features/Stats/` |
| 设置 | `src/app/views/settings.js` + `src/app/accounts.js` + `src/app/export.js` | `Sources/Features/Settings/` |
| 视觉 | `www/index.html` 的 `<style>` 段 | `Sources/Design/` |
| 规则 | `www/logic.js` | `Sources/Logic/Logic.swift` |

**勋章门槛与账号等级的参照位置**（本轮从混合版迁移过来，口径以此为准）：

- 门槛默认值与校验：`src/app/storage.js` 的 `DEFAULT_MEDAL_RULES`、`validateMedalRules`、`isMoneyAmount`。
- 门槛设置页：`src/app/views/settings.js` 的 `medalSettingsHtml`（四行输入 + 说明文案）。
- 账号等级：`src/app/storage.js` 的 `ACCOUNT_LEVELS`（`Lv.5`/`Lv.6`/`Lv.7`）、
  `src/app/accounts.js` 的 `accLevel`（缺失回落 `Lv.5`）、`accountCopyText`（拷贝文本带「等级:」行）。
- 徽标判定：`src/app/accounts.js` 的 `dayBadge`（取当天最高一档：💎 > 🔥 > 💰 > ⭐）。

页面骨架与弹层在 `www/index.html` 的 `<body>` 段（`<section class="view" id="v-xxx">`、`.sheet` 弹层）。
