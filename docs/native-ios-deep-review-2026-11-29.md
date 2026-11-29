# 探记原生 iOS 深度 Review

> 评审日期：2026-11-29  
> 评审基线：`e6eadff3bad006677e0c32fd642ed8e4cfcf0053`  
> 评审范围：`ios/TanjiNative/` 的业务规则、资金状态、数据持久化、备份导入导出、隐私、通知、账号与数据空间、UI 动作和平台边界。  
> 评审性质：只读评审，未修复代码、未提交、未推送、未修改混合版或并行目录。

## 0. 结论摘要

共确认 **15 项问题**：

| 严重度 | 数量 | 主要风险 |
|---|---:|---|
| P0 | 1 | 超限金额触发运行时崩溃 |
| P1 | 6 | 资金误判、数据覆盖/丢失、历法错误、隐私绕过、通知失效 |
| P2 | 6 | 设置与空间状态不一致、导航/筛选错误、备份校验过宽 |
| P3 | 2 | 头像异步竞态、测试假阳性与覆盖缺口 |

现有测试全部通过，但关键异常路径没有被覆盖：

- `npm test`：191/191 通过。
- `npm run ios:test`：51 项单元测试 + 5 项 UI 测试通过，0 failure。
- 5 个独立 Swift 探针调用仓库真实源码，确认了金额崩溃、部分收款误判、损坏快照覆盖、保存失败丢改动、非格里高利历问题。

证据等级：

- **探针实测**：独立进程调用真实业务函数、真实 SQLite 存储或故障注入，已观察到实际结果。
- **源码确认**：调用链、状态流或 UI 绑定明确成立，但未做真机操作复现。
- **真机待验**：模拟器/单测不能替代，需在真实设备验收。

---

## 1. P0：超限金额通过校验后触发运行时崩溃

**证据：探针实测。**

### 位置

- [Logic.swift:66](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Logic/Logic.swift#L66)
- [BackupValidator.swift:168](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Model/BackupValidator.swift#L168)
- [PaymentFormView.swift:253](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Pay/PaymentFormView.swift#L253)

### 根因

`Double(Int64.max)` 会舍入为 `2^63`。`moneyCents` 和备份金额校验使用 `cents <= Double(Int64.max)`，会放行实际上无法转换为 `Int` 的值，随后执行 `Int(cents.rounded())` 触发 trap。

### 复现步骤

1. 准备包含以下订单的 JSON 备份：

   ```json
   {
     "orders": [
       {
         "id": 1,
         "store": "边界探针",
         "price": 92233720368547758,
         "deposit": 0,
         "appt": "2026-11-28T10:00"
       }
     ],
     "payments": []
   }
   ```

2. 导入备份，校验器接受该金额。
3. 打开订单、详情、统计或导出路径，调用 `orderMoney`。

### 实际结果

```text
accepted price: 9.223372036854776e+16
Fatal error: Double value cannot be converted to Int because the result would be greater than Int.max
probe_exit=133
```

手工收款入口也调用同一金额解析函数，因此不仅异常备份可以触发。

### 预期结果

导入或输入阶段直接拒绝，不允许超限金额进入业务模型。

### 影响

App 崩溃；异常备份或超长手工输入均可触发。

### 修复方向

- 使用精确十进制字符串解析为“分”，转换前做溢出检查。
- 统一修正 `moneyCents`、`isMoneyAmount` 和备份金额校验。
- 增加 `Int64` 上下边界、极大 finite Double、超长小数位测试。

---

## 2. P1：部分收款被误判为全额结清，并生成自拒备份

**证据：探针实测。**

### 位置

- [PaymentFormView.swift:206](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Pay/PaymentFormView.swift#L206)
- [AppModel.swift:394](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/App/AppModel.swift#L394)
- [Logic.swift:120](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Logic/Logic.swift#L120)
- [BackupService.swift:168](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Services/BackupService.swift#L168)

### 根因

收款表单允许金额小于待收额，但 `addPayment` 无条件写入 `finalPaidAt`。资金状态只判断“有没有流水”，不累计金额；备份校验却要求流水总额等于完整款项。

### 复现步骤

1. 创建总价 1000、定金 200 的订单。
2. 先收定金 200。
3. 尾款待收 800，只填写并确认收款 300。

### 实际结果

```text
unFin: 0.0
payOf: 已结清
owedOf: 0.0
backup consistency: rejected: 订单「部分收款探针」的尾款流水与已收状态不一致
```

### 预期结果

两种产品口径二选一：

1. 只允许按完整款项收款；或
2. 正确累计部分收款，保留剩余欠款 500，只有收齐时才结清。

两种口径都不能出现“界面已结清、备份无法导入”的状态。

### 影响

少收款项被误判为已结清，催收和统计失真；App 自己导出的备份无法重新导入。

### 修复方向

当前 UI 已支持修改金额，建议按流水金额累计计算每期已收/未收；只有收齐时才写已结清状态并清除催收备忘。若产品只允许全额收款，则应禁用金额编辑并保持 Web 版口径。

---

## 3. P1：快照损坏被当成空库，启动自动保存并覆盖规范化数据

**证据：探针实测。**

### 位置

- [DataStore.swift:181](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Store/DataStore.swift#L181)
- [DataStore.swift:199](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Store/DataStore.swift#L199)
- [AppModel.swift:101](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/App/AppModel.swift#L101)

### 根因

SQLite 快照和 UserDefaults 镜像都无法解码时，`loadSnapshot` 返回“无快照且不存疑”。即使 orders/payments/accounts 规范化行仍完好，也不会回退读表。随后空 work 空间触发自动保存，先删除规范化行再写空快照。

### 复现步骤

1. 写入 1 笔 work 订单。
2. 删除 UserDefaults 镜像。
3. 将 SQLite settings 中的快照 JSON 改成 `{broken json`。
4. 保留 `rememberMode(.work)`。
5. 执行启动加载。

### 实际结果

```text
before orders: 1
load result: LoadedSnapshot(snapshot: nil, uncertain: false)
normalized rows still present: 1
model loaded orders: 0
after startup save rows: 0
```

### 预期结果

标记数据存疑并停止写入，尝试从规范化表或恢复点读取，不能把损坏误判为空库。

### 影响

单个快照损坏即可导致静默数据覆盖。

### 修复方向

- 区分“确实没有快照”和“存在快照但全部损坏”。
- 启用 `LoadedSnapshot.uncertain` 只读保护。
- 回退读取必须覆盖完整字段，包括通知设置、服务商、勋章门槛和照片缩略图；现有 `readRows` 不能直接当作完整恢复实现。
- 增加两个副本均损坏、只有一个副本损坏、规范化表存在时的测试。

---

## 4. P1：保存失败仍走成功路径，切换空间会丢未落盘改动

**证据：探针实测 + 源码确认。**

### 位置

- [AppModel.swift:130](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/App/AppModel.swift#L130)
- [AppModel.swift:194](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/App/AppModel.swift#L194)
- [OrderFormView.swift:586](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Orders/OrderFormView.swift#L586)
- [PaymentFormView.swift:231](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Pay/PaymentFormView.swift#L231)

### 根因

`save()` 返回 `Void`，失败只设置状态横幅；订单和收款表单仍无条件提示成功并关闭。`switchMode` 不保存当前内存改动，切回时直接读旧快照，还会清空错误状态。

### 复现步骤

1. 通过 SQLite trigger 注入 work 空间 DELETE 失败。
2. 新增订单并保存。
3. 观察内存、磁盘和状态横幅。
4. 切到 demo，再切回 work。

### 实际结果

```text
after save failure, memory orders: ["已落盘订单", "未落盘的新订单"]
after save failure, disk orders: ["已落盘订单"]
switched back work: ["已落盘订单"]
after switching back, status: nil
```

订单/收款表单在保存失败后仍显示成功并关闭，属于源码确认。

### 预期结果

保存失败时保留表单、明确报错、禁止成功提示；存在未落盘改动时阻止切换或先可靠保存。

### 影响

用户以为订单/收款已保存，实际切换或退出后丢失。

### 修复方向

- `save()` 返回成功/失败或抛错，所有调用方检查结果。
- 提交期间禁用按钮，避免并发保存被 `busy` 静默跳过。
- 切换空间前处理 dirty 状态，不能静默丢弃。

---

## 5. P1：非格里高利系统日历破坏预约、逾期、统计和提醒

**证据：探针实测。**

### 位置

- [Format.swift:9](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Logic/Format.swift#L9)
- [Format.swift:38](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Logic/Format.swift#L38)
- [Logic.swift:27](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Logic/Logic.swift#L27)

### 根因

格式化器固定使用 Gregorian，但解析回读、日期输出、自然日差、统计窗口、未来排期和通知组件大量使用 `Calendar.current`。

### 复现步骤

在 `AppleLocale=th_TH` 环境启动独立探针，调用真实时间函数。

### 实际结果

```text
calendar: buddhist
locale calendar: buddhist
nowString: 2569-11-08T08:53
gregorian localString: 2026-11-08T08:53
parseLocal("2026-11-08T08:53"): nil
validDateTime: false
parseDay: nil
```

### 预期结果

业务日期始终按公历计算，只沿用设备时区，不跟随设备展示历法。

### 影响

佛教历等设置下输出错误年份，合法预约无法保存或解析；逾期、统计、行程和通知时间均可能错误。

### 修复方向

建立唯一的业务 Gregorian Calendar，替换所有业务路径中的 `Calendar.current`；增加泰历、希伯来历、伊斯兰历环境测试。

---

## 6. P1：两处确定绕过金额打码

**证据：源码确认。**

### 位置

- [PaymentFormView.swift:28](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Pay/PaymentFormView.swift#L28)
- [PaymentFormView.swift:68](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Pay/PaymentFormView.swift#L68)
- [DailyIncomeChart.swift:125](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Stats/DailyIncomeChart.swift#L125)

### 根因与复现

1. 收款弹层的 `amountText` 初始化时已填真实待收金额。Face ID 隐藏后只改 placeholder 并禁用输入框，不会清除或遮住绑定文本。
2. 统计图中未选中的柱子直接调用 `Format.compactMoney`，没有经过 `maskAmount`；默认 7 天视图会显示真实金额。

### 预期结果

所有金额表面一致打码，包括输入框和图表标注。

### 影响

金额隐私功能可被绕过。

### 修复方向

- 隐藏时使用独立掩码视图，不绑定真实金额。
- 图表所有标注统一经过 `maskAmount`。
- 补充隐私态 UI 测试。

Face ID 只接受 Face ID、拒绝 Touch ID/密码 fallback 的策略本身未发现问题。

---

## 7. P1：通知动作链未接线，提醒遗漏且内容会过期

**证据：源码确认；实际系统送达需真机验证。**

### 位置

- [Notifications.swift:45](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Services/Notifications.swift#L45)
- [Notifications.swift:99](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Services/Notifications.swift#L99)
- [AppModel.swift:338](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/App/AppModel.swift#L338)
- [TanjiApp.swift:25](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/App/TanjiApp.swift#L25)

### 根因与表现

`scheduleSnooze`、`cancelSnooze`、`cancelOrder` 全仓库没有调用者。收款、删除、推进工作线、设置/清除备忘等动作只改数据并保存，不重排通知。

- 设置 1/3/7 天备忘只写 `remindAt`，不会创建本地通知。
- 导入的 `remindAt` 会抑制每日催收，却永远不会收到对应备忘。
- 新打卡不会立即排 24 小时出片提醒；App 在截止时间之后才打开时直接跳过。
- 收款或删除后，已排的每日汇总仍广播旧笔数和旧最长逾期天数。
- 删除订单不会撤销其出片通知。
- 切换空间会撤销旧空间通知，也没有恢复旧空间 snooze 的机制。

### 预期结果

每次相关数据变化后统一协调 pending notifications。

### 影响

核心提醒功能不可靠，可能漏提醒或发送已失效内容。

### 修复方向

增加统一通知协调层，在动作后分别重排 daily/deliver、schedule/cancel snooze、cancel order；启动、导入、恢复和空间切换也走同一入口，并注入通知中心协议测试。

---

## 8. P2：导入备份无条件覆盖通知开关

**证据：源码确认。**

### 位置

- [ImportBackupView.swift:125](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Settings/ImportBackupView.swift#L125)
- [AppModel.swift:152](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/App/AppModel.swift#L152)
- [BackupValidator.swift:63](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Model/BackupValidator.swift#L63)

### 复现与根因

本机通知开启，导入显式 `notifyEnabled:false` 的备份，结果仍被改成开启。确认导入始终调用 `replaceData(payload, keepNotifyEnabled: true)`，而 `ParsedBackup` 没有记录该字段是否存在。

### 预期结果

备份明确带 false 时尊重 false；只有字段缺失才沿用本机设置。

### 修复方向

`ParsedBackup` 增加 `hasNotifyEnabled`，导入时按字段是否存在决定。现有往返测试只验证 `loadImport`，没有覆盖实际 `replaceData` 动作。

---

## 9. P2：清空数据会静默重置自定义勋章门槛

**证据：源码确认。**

### 位置

- [SettingsView.swift:684](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Settings/SettingsView.swift#L684)
- [Models.swift:179](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Model/Models.swift#L179)

### 复现与根因

设置自定义勋章门槛后清空订单与流水，门槛恢复 `.standard`。清空时构造的 `AppData` 遗漏 `medalRules`，与“账号与设置保留”的文案不一致。

### 修复方向

显式传入 `model.medalRules`，并增加清空后的设置保留测试。

---

## 10. P2：勋章设置跨数据空间切换会串值

**证据：源码确认。**

### 位置

- [SettingsView.swift:583](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Settings/SettingsView.swift#L583)
- [SettingsView.swift:628](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Settings/SettingsView.swift#L628)

### 复现与根因

work 空间设置一套门槛，在设置页内切到 demo，再保存勋章门槛，可能把 work 的旧值写到 demo。输入只在首次 `onAppear` 填充，模式切换后视图状态不重置。

### 修复方向

按 mode 重置表单，或在模式变化时重新填充；保存前明确显示当前空间。

---

## 11. P2：首页跨 Tab 跳转使用错误筛选值或错误数据范围

**证据：源码确认。**

### 位置

- [HomeView.swift:509](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Home/HomeView.swift#L509)
- [OrdersView.swift:141](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Orders/OrdersView.swift#L141)
- [HomeView.swift:521](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Home/HomeView.swift#L521)

### 问题 A：待发片跳转实际进入全部订单

首页设置 `orderChip = "sending"`，订单页不支持该值，落入 `default: return true`。

### 问题 B：催收跳转未使用账号筛选

首页展示使用 `scopedOrders`，催收跳转却用全局 `model.orders` 判断分桶；收款页使用筛选后的订单，账号筛选下可能进入错误或空桶。

### 修复方向

改用订单页支持的 `"doing"`；催收分桶使用 `scopedOrders`。补充跨 Tab + 账号筛选导航测试。

---

## 12. P2：删除账号后筛选条消失，可把未指定订单隐藏在 UI 死角

**证据：源码确认。**

### 位置

- [AppModel.swift:305](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/App/AppModel.swift#L305)
- [Components.swift:133](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Design/Components.swift#L133)

### 复现步骤

1. 有 A、B 两个账号。
2. 筛选 A。
3. 删除 B。

### 实际结果

B 的订单变为未指定，但筛选仍是 A；账号数变成 1 后筛选条整个隐藏，用户没有可见入口切回“全部”。

### 修复方向

筛选条隐藏时清空 `accountFilter`，或始终保留“全部/未指定”入口。

---

## 13. P2：时间与备份整数校验过宽，会静默接受或改写脏数据

**证据：源码确认。**

### 位置

- [Format.swift:38](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Logic/Format.swift#L38)
- [BackupValidator.swift:153](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Model/BackupValidator.swift#L153)
- [BackupValidator.swift:194](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Model/BackupValidator.swift#L194)
- [BackupValidator.swift:312](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Model/BackupValidator.swift#L312)

### 问题

- `parseLocal` 只读取前 16 个字符，`2026-11-28T14:00junk`、非法秒数等也会被接受。
- threshold、账号 ID、订单 ID、payment oid 使用 `NSNumber.intValue`，`15.9 → 15`、`1.9 → 1`，不是整份拒收。
- `NSNumber` 还会把 JSON bool 当作数字处理。

### 影响

malformed 备份被静默改写，时间比较和关联关系可能失真。

### 修复方向

完整字符串严格正则校验并回读；整数必须同时满足数值类型、整数值和范围约束。

---

## 14. P3：连续选择头像存在异步覆盖竞态

**证据：源码确认。**

### 位置

- [AccountFormView.swift:112](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Settings/AccountFormView.swift#L112)
- [AccountFormView.swift:207](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Features/Settings/AccountFormView.swift#L207)

### 问题

每次选图创建独立 Task，没有取消或代次校验。连续选择 A、B 时，若 A 后完成会覆盖 B；加载中保存也可能遗漏新头像。

### 修复方向

取消旧 Task 或增加 generation token，只接受最新选择；加载期间禁止保存。

---

## 15. P3：UI 导出测试可能假阳性，关键动作缺少覆盖

**证据：源码确认。**

### 位置

- [TanjiNativeUITests.swift:102](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/UITests/TanjiNativeUITests.swift#L102)

### 问题

导出测试查找任意 `label CONTAINS "探记"` 的 static text，设置页本身已有相关文本，可能无需等待真正导出成功提示就通过。

当前测试还缺少：

- 保存失败与模式切换；
- 部分收款；
- 快照损坏恢复；
- 通知协调；
- 隐私态全表面；
- 账号删除后的筛选恢复；
- 表单双击/重复提交。

### 修复方向

断言唯一且明确的成功提示或生成文件；把上述 P0/P1 路径转成自动化回归测试。

---

## 16. 真机未验证项

以下不能由模拟器或单元测试替代：

- Face ID 成功、取消、失败、锁定、未录入及仅 Touch ID 设备。
- 冷启动金额隐私是否存在短暂明文闪烁；源码上隐私恢复发生在 `load()` 之后，但本轮未实测。
- 通知授权、09:00 每日汇总、24 小时出片提醒、snooze 的实际送达与撤销。
- 文件 App、JSON/SQLite 导入导出、security-scoped URL、相册头像选择。
- 真机后台、强制退出、时区/历法切换后的持久化和提醒恢复。
- 快速连点是否产生重复订单或重复收款；表单没有提交锁，[Components.swift:221](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/Sources/Design/Components.swift#L221) 也没有 disabled 状态，但本轮未做 UI 双击复现，列为待验证风险而非已确认故障。

## 17. 范围说明与未报告项

- 未把“没有相机/定位”列为缺陷，因为 [project.yml:54](file:///Users/ola/drax-toolbox/tanji-native-ios/ios/TanjiNative/project.yml#L54) 已明确声明这是当前平台边界。
- 工作线四态、正副片要求、统计窗口和勋章门槛主体逻辑与混合版基本一致。
- SQLite 直接复制一致性、无调用者的 `deletePayment`、UI 已有前置守卫的 `advance` 等疑点经核对后不列为已确认缺陷。

## 18. 建议修复顺序

1. 修复 P0 金额崩溃，以及两类数据丢失：损坏快照覆盖、保存失败后切换丢改动。
2. 修复资金状态、业务历法、金额隐私和通知协调。
3. 修复导入设置、清空/空间串值、导航筛选和备份严格校验。
4. 补充 P0/P1 回归测试，再进行真机验收。
