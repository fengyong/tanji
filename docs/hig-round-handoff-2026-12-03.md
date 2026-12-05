# 交接报告 · 探记 iOS 界面风格检查与优化（Apple HIG 整改）

> 交接日期：2026-12-04 ｜ 交接人：MiniMax Code（mavis）｜ 接手人：你
> 仓库：`/Users/ola/drax-toolbox/tanji-native-ios` ｜ 分支：`tanji-native-ios`
> 改动范围：**只动 `ios/TanjiNative/`（纯原生 SwiftUI 版）**，`www/` `src/` `ios/App/` 是混合版，不在本轮范围
> 代码状态：**全部未提交、未推送**，工作区就是本轮成果
> 配套文档：① `docs/hig-review-2026-12-03.md`（HIG 检查报告）② `docs/hig-round-plan-2026-12-03.md`（执行计划 + 踩坑清单）

---

## 一、先看这段：本轮做到哪了

把「自绘顶栏 + 写死配色 + 锁死浅色」改成了**系统导航栈 + 语义化动态配色 + 真 Dynamic Type（含 AX5 最高档 310%）+ iOS 26 Liquid Glass**，品牌色（暖纸 / 墨绿 / 橘色）全部保留，**浅色模式版面零变化**。

代码改造**已全部完成并通过 Debug 构建**。还差**三步收尾**（约 15–20 分钟机器时间，全部命令见第五节）：

1. 补跑 **iPhone 18 Pro 的 AX5 溢出探针**（另两台已过）
2. **重跑单元测试 + UI 回归 + Release 构建**（现有数字是最新改动之前跑的，作废）
3. **整批重拍截图**并核对 Liquid Glass 玻璃对照图

---

## 二、已拍板的决策（用户明确选择，不要再翻）

| 决策点 | 结论 |
|---|---|
| 视觉力度 | **保留品牌配色**，只补规范项（导航栈 / 动态字体 / 标准控件 / 玻璃浮层），不做全量换肤 |
| 玻璃与系统下限 | **保留下限 iOS 17**：iOS 26+ 真 Liquid Glass，iOS 17–25 回退不透明实色胶囊 |
| 改造范围 | **设计层 + 全部 6 个模块**（首页 / 行程 / 订单 / 收款 / 统计 / 设置） |
| 深色模式 | **同时支持深色模式**，用语义色适配，修掉锁浅色的根因 |
| 动态字号上限 | **AX5（系统最高档 310%）**。原计划封顶 AX4 是为了绕开一个溢出根因，根因修掉后已拆封顶 |

---

## 三、代码改了什么（按文件）

### 3.1 新增文件

| 文件 | 作用 |
|---|---|
| `ios/TanjiNative/Sources/Design/PageScroll.swift` | **本轮最关键的修复**。页面级滚动容器，用 `GeometryReader` 拿可视区宽度并显式定宽。16 处页面级 `ScrollView`（14 个文件）全部换成它 |
| `ios/TanjiNative/Tests/ThemeTests.swift` | 8 条主题规格断言（默认字号零变化、AX 放大倍率一致、AX5 直通、展示字封顶 2 倍、衬线保持 New York、浅/深对比度 ≥4.5:1、品牌卡面不翻转） |
| `ios/TanjiNative/UITests/TanjiAXOverflowProbe.swift` | **横向溢出测量工具**。逐元素量五个标签页，列出越界元素与祖先链。这是诊断工具，默认不阻断；设环境变量 `TANJI_AX_OVERFLOW_STRICT=1` 可让它断言失败 |
| `ios/TanjiNative/selftest-screenshots.sh` | 三机型 × 浅/深 × AX5 × 提示条 × 玻璃对照 × 深色表单的截图脚本 |
| `docs/hig-review-2026-12-03.md` | HIG 报告（**验证数字待回填**） |
| `docs/hig-round-plan-2026-12-03.md` | 执行计划、踩坑清单、边界说明 |

### 3.2 改动要点

**导航骨架**（`App/TanjiApp.swift` + 6 个 Feature）
- 五个 Tab 各包一层 `NavigationStack`；每页 `.navigationTitle` + `.navigationBarTitleDisplayMode(.large)` + `.toolbar`
- 删除自绘组件：`AppHeader` `SearchField` `HomePillButton` `OrderPillButton` `TripPillButton` `ScheduleShareButton`
- 订单页改系统 `.searchable(.navigationBarDrawer(displayMode: .always))`；分段器改系统 `Picker(.segmented)`
- 设置页改 `NavigationStack` + 系统 `xmark` 关闭按钮（不再是文字「关闭」）
- 标签栏图标改填充版式（`house.fill` / `creditcard.fill` / `list.bullet.rectangle.fill`）

**设计层**（`Design/Theme.swift` `Design/Components.swift` `Design/ToastHost.swift`）
- `ThemeScale`：`@Published sizeCategory` + 全局单例，256 处品牌字号调用点**一行没改**
- `Color.dynamic(light:dark:)`：语义色浅深两套；`Color(hex:)` 支持 8 位 alpha
- 品牌固定色：`heroSurface`（固定深墨绿，**不随外观翻转**）/ `onHero` / `redSolid` / `orangeSolid` / `greenSolid`
- 玻璃修饰器 `glassSurface`；提示条改玻璃浮层
- 主次按钮改系统 `.borderedProminent` / `.bordered`；空状态改 `ContentUnavailableView`

**深色模式**
- `project.yml` 删除 `UIUserInterfaceStyle: Light`（锁浅色的根因），`Resources/Info.plist` 也已确认无该键
- 页面柔光（两团径向渐变）分浅深两套；账号色板 8 组各配两套

**触控目标**：51 处自绘按钮命中区扩到 44pt（视觉尺寸不变）；固定高度改 `.frame(minHeight:)`

**调试入口**（仅 Debug 构建）
- `-tanji-toast` 弹提示条；`-tanji-toast-clear` 弹**不着色**玻璃（用于肉眼验证 `glassEffect` 真在渲染）；`-tanji-form` 直接开新建预约表单；`-tanji-tab N`；`-tanji-reset`

---

## 四、四条「别改回去」的技术决策

这四条是本轮踩坑换来的，改回去会直接重现旧问题。

### 4.1 Dynamic Type 用「倍率法」，不要用 `scaledFont(for:)`

`UIFontMetrics.scaledFont(for:)` 会把 9.5pt 向上取整成 **10pt** —— 默认档就改了品牌版面。
现在的做法：以 `.body` 为基准（`.large` 档恰好 17pt → 倍率严格 1.0），自己乘倍率，
所以默认档下 9.5 / 11.5 / 13 / 34pt **一字不变**。

字号上限：`.dynamicTypeSize(.large ... .accessibility5)`（**下限仍夹 `.large`**，品牌字号按 `.large` 定基准，放开下限会悄悄改版面）。
展示字（时间、金额）单独封顶 2 倍——它们是版面元素，放到 2.82 倍会挤成两行。

### 4.2 滚动内容宽度必须显式收口（`PageScroll`）

**现象**：AX 极大字号下整页被撑到 **489pt**（屏宽 375pt），页面居中后左右各切掉 57pt，标题、店名、金额全被裁。

**根因**：`ScrollView` 给纵向内容的**宽度提案是无界的**，于是「本来该换行的文字」把单行宽度当成硬要求 ——
首页逾期横幅索要 453pt → 整页 489pt → 居中裁切。

**修法**：`PageScroll` 用 `GeometryReader` 拿可视区宽度 → 显式定宽 → 文字拿到有界提案后按屏宽正常换行。

⚠️ 别用这两种写法：
- `.frame(maxWidth: .infinity)` —— 无界提案下等于「按理想宽度铺开」，正是问题本身
- `.containerRelativeFrame(.horizontal)` —— 在滚动内容里形成尺寸循环，**实测 App 永久卡在载入页**

另外 `HomeSendingRow`（待发片行）改成了 `ViewThatFits`：默认「店名 + 右侧推进按钮」并排，排不下自动换上下堆叠。
原因：SwiftUI 的 `Button` 不会把标签压到理想宽度以下，中文又不能按空格断行，两边硬挤会把推进按钮顶出屏幕（实测越界 81pt）。

### 4.3 深色模式：两类颜色不能跟着外观翻转

- **品牌卡面** `heroSurface`（首页「下一站」、收款「待收款总额」）：两种外观下都是同一个深墨绿，
  它是品牌资产不是语义表面；配套固定近白字 `Theme.onHero`。
- **状态实底色** `redSolid` / `orangeSolid` / `greenSolid`：横幅是「实底 + 近白文字」，
  底色若跟着外观翻转，深色下就变成浅底配白字（原提交锁浅色就是为了躲这个）。

### 4.4 玻璃只用在功能层

`liquid-glass.md` 的分层纪律：内容层（卡片 / 列表行 / 大卡）一律实体色，玻璃只给浮在内容之上的功能层。

| 位置 | 处理 |
|---|---|
| 标签栏 / 导航栏 / toolbar / sheet | 系统自带玻璃，**不需要自己写** |
| 提示条 | **全 App 唯一自绘玻璃浮层**：`glassEffect(Glass.regular.tint(heroSurface.opacity(0.88)), in: .capsule)` |
| 内容层 | 实体色，不上玻璃 |

---

## 五、还差的三步（精确命令 + 验收标准）

### 步骤 1 · 补跑 iPhone 18 Pro 的 AX5 溢出探针

```bash
cd /Users/ola/drax-toolbox/tanji-native-ios
xcrun simctl ui E874E1B1-36E7-42F6-A315-B7EFB27F5AB0 content_size accessibility-extra-extra-extra-large
xcodebuild test -project ios/TanjiNative/TanjiNative.xcodeproj -scheme TanjiNative \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=Tanji-18Pro' \
  -only-testing:TanjiNativeUITests/TanjiAXOverflowProbe \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'
```

**验收**：输出五行「── X页：无横向越界」。
**若出现越界**：按输出里的元素与越界点数恢复 AX4 封顶（`ThemeScale` 加回 AX5→AX4 映射 + `TanjiApp` 上限改 `.accessibility4` + `ThemeTests` 改回封顶断言），并把实测数据写进报告，**不要沿用旧结论**。

### 步骤 2 · 重跑测试与 Release 构建

```bash
# 单元 + UI 回归（跳过布局探针）
xcodebuild test -project ios/TanjiNative/TanjiNative.xcodeproj -scheme TanjiNative \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17' \
  -skip-testing:TanjiNativeUITests/TanjiLayoutProbe \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'

# Release 构建（TestFlight 归档路径）
xcodebuild -project ios/TanjiNative/TanjiNative.xcodeproj -scheme TanjiNative \
  -sdk iphonesimulator -configuration Release -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'
```

**验收**：单元 **79 项**（含 `ThemeTests` 8 项，其中 `testScaleReachesAccessibilityFive` 断言 AX5 比 AX4 更大）、UI 回归 **6 项**，均 0 失败；Release `** BUILD SUCCEEDED **`。

### 步骤 3 · 整批重拍截图 + 核对玻璃

```bash
cd /Users/ola/drax-toolbox/tanji-native-ios
"/Users/ola/.minimax/bin/mavis-trash" -- ios/TanjiNative/screenshots/*.png   # 旧图必须清空
bash ios/TanjiNative/selftest-screenshots.sh
```

每台 14 张：5 浅色标签页 + 2 深色 + 2 提示条 + 2 **无着色玻璃对照** + 1 深色表单 + 2 AX5。

**验收（关键）**：打开 `ios/TanjiNative/screenshots/Tanji-13mini-light-toast-clear.png`，确认
① 胶囊里确实有「已保存到「文件 › 探记」」这行字；
② 胶囊是**半透明**的，底下的「12月3日 · 周四」能透出来或被边缘折射。

> 正式样式的提示条是墨绿 tint 0.88，静态截图里几乎看不出玻璃与实色胶囊的区别 —— 这是设计取舍（保证白字对比度）。
> **只有对照图能证明 `glassEffect` 真的在渲染**。拿不到这张图之前，不要在报告里写「提示条玻璃已实测」。

### 步骤 4 · 回填报告

把 `docs/hig-review-2026-12-03.md` 里所有「⏳ 待回填」换成实测数字：
开头「一句话结论」、自测矩阵三行、「验证」章节代码块、「遗留偏差」表的 AX5 行。

---

## 六、验证现状（精确到机型与档位，别过度引用）

| 项目 | 状态 |
|---|---|
| HIG 审计（依据 `dickwu/apple-design-skill`） | ✅ 完成 |
| Debug 构建 | ✅ `BUILD SUCCEEDED`（含全部最新改动） |
| 单元测试 79 项 | ⚠️ **最后全绿是在 PageScroll / ViewThatFits / AX5 拆封顶之前**，需重跑 |
| UI 回归 6 项 | ⚠️ 同上，需重跑 |
| Release 构建 | ⚠️ 同上，需重跑 |
| AX4 溢出探针 | ✅ 375 / 390 / 402pt × 五标签页 **0 处越界** |
| AX5 溢出探针（拆封顶后） | ✅ 375pt、390pt **0 处越界**；402pt **待补测** |
| 浅色 / 深色截图 | ⚠️ 现有 36 张是 PageScroll 改动**前**拍的，需整批重拍 |
| 深色可读性 | ✅ 已看图核对（首页、逾期横幅、提示条、新建预约表单、订单页）；但基于旧批次截图，改版后需复核 |
| Liquid Glass 自绘浮层 | ❌ **尚未拿到对照图**，不能算已实测 |
| iOS 17–25 的材质回退分支 | ❌ **只做了编译期验证**。本机只装了 iOS 27.2 运行时，无法实跑，报告里必须这么写 |

---

## 七、环境与设备

- Xcode 27.2 / iOS SDK 27.2；**本机只装了 iOS 27.2 运行时**
- ⚠️ 本机 `sandbox-exec` 不可用 → **所有编译与测试必须带**
  `OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'`
- 生成工程：`npm run ios:generate`（xcodegen，改了 `project.yml` 或加了新文件后要跑）

| 模拟器 | UDID | 屏宽 |
|---|---|---|
| Tanji-13mini | 6971754E-5126-41F2-94EE-A6DE9AD657A8 | 375pt |
| Tanji-13 | BC121D8B-C9AB-4501-A5D0-DBE46F527319 | 390pt |
| Tanji-18Pro | E874E1B1-36E7-42F6-A315-B7EFB27F5AB0 | 402pt |

```bash
xcrun simctl ui <udid> appearance dark|light
xcrun simctl ui <udid> content_size large|accessibility-extra-extra-large|accessibility-extra-extra-extra-large
xcrun simctl launch <udid> com.ord.tanji.app -tanji-reset -tanji-tab 0 -tanji-toast|-tanji-toast-clear|-tanji-form
```

> 13 mini 与 iPhone 13 已装最新 Debug 构建；**iPhone 18 Pro 的探针被中断，可能还是上一版**，跑它之前先确认构建已更新。

**开源 HIG 检查 skill**（用户问的那个）
- 来源：`github.com/dickwu/apple-design-skill`（约 988★，124 页 HIG 原文 + Liquid Glass 专项指南）
- 已装到：`~/.minimax/skills/apple-design`；在对话里用 `skill` 工具加载 `apple-design` 即可读它的指南
- 备选：`Neel-Sh/Apple-HIG`、`milistu/agent-skills`、`ahonn/dotfiles`

---

## 八、踩过的坑（别重试）

1. `containerRelativeFrame(.horizontal)` 加在 ScrollView 内容上 → **布局死循环，App 卡在载入页**（已全撤）
2. `Font.uiFont` 在此 SDK 不存在；要用 `scale.uiFont(...)`
3. `UIFontMetrics.scaledFont(for:)` 把 9.5pt 取整成 10pt → 改倍率法
4. SwiftUI `ContentSizeCategory` 的 AX 档名是 `.accessibilityMedium / … / .accessibilityExtraExtraExtraLarge`，**不是** `.accessibility1…5`（那是 `DynamicTypeSize`）
5. `simctl ui content_size` 取值：`accessibility-extra-extra-large`（AX4）、`accessibility-extra-extra-extra-large`（AX5）
6. 系统衬线不暴露 `.family`，判据是 `fontName` 含 `NewYork`
7. 截图必须等够加载时间（首次安装后 ≥6 秒），否则拍到「正在载入探记」
8. `xcrun simctl list devicetypes` 是全局列表，不证明某机型支持某运行时，要实际 `simctl create` 验证
9. 溢出探针最初把**横向滚动容器**（行程页星期条）里的元素误判成越界 → 已按「滚动容器视口在屏内且内容比视口宽 = 横向滚动」排除

---

## 九、边界（违反了会出事）

- 只动 `ios/TanjiNative/`；**不要碰** `www/` `src/` `ios/App/`
- **不得**把 Team ID / UDID / 私钥 / 真实数据写进仓库
- 改动用显式路径，**不要 `git add -A`**
- 仓库 `AGENTS.md` 两条 Git 硬规则：**提交标题必须以 agent/模型名开头**；**推送必须用 `fengyong` 账号的 SSH 别名**
- 用户**未要求提交/推送**；要提交前先确认，且用显式路径 `git add`
- `testflight/app-store-connect.json` 的改动是本轮范围外：它是今天 TestFlight 上传（build `20261203.223247`）的真实状态记账，
  `teamId` 等敏感串**提交版里本来就有**、本次 diff 未新增敏感串。
  **不要回退**（回退会让仓库记录与线上 ASC 状态不符），也**不要算进本轮变更清单**。

---

## 十、做完之后的验收清单

- [ ] iPhone 18 Pro 在 AX5 档五标签页 0 处横向越界
- [ ] 单元 79 + UI 回归 6 全绿，Release `BUILD SUCCEEDED`
- [ ] `screenshots/` 整批重拍（42 张），无旧图残留
- [ ] `Tanji-13mini-light-toast-clear.png` 确认玻璃真在渲染（透底 / 折射可见）
- [ ] `docs/hig-review-2026-12-03.md` 无「⏳ 待回填」残留，所有数字都能指到具体命令
- [ ] 报告里写明 iOS 17–25 回退分支**只有编译期验证**
- [ ] 需要的话按 `AGENTS.md` 规则提交（标题带 agent/模型名），推送用 `fengyong` SSH 别名

---

## 附：改动文件清单（`git status` 实测）

```text
 M ios/TanjiNative/Resources/Info.plist          # 去掉锁浅色
 M ios/TanjiNative/Sources/App/AppModel.swift
 M ios/TanjiNative/Sources/App/DebugSelfCheck.swift   # 新增 -tanji-toast-clear
 M ios/TanjiNative/Sources/App/TanjiApp.swift          # 导航骨架 + AX5 上限
 M ios/TanjiNative/Sources/Design/Components.swift
 M ios/TanjiNative/Sources/Design/Theme.swift          # ThemeScale + 动态色 + 拆 AX4 封顶
 M ios/TanjiNative/Sources/Design/ToastHost.swift      # 玻璃提示条
 M ios/TanjiNative/Sources/Features/Home/HomeView.swift
 M ios/TanjiNative/Sources/Features/Orders/OrderDetailView.swift
 M ios/TanjiNative/Sources/Features/Orders/OrderFormView.swift
 M ios/TanjiNative/Sources/Features/Orders/OrdersView.swift
 M ios/TanjiNative/Sources/Features/Pay/ExpectPayView.swift
 M ios/TanjiNative/Sources/Features/Pay/PayView.swift
 M ios/TanjiNative/Sources/Features/Pay/PaymentFormView.swift
 M ios/TanjiNative/Sources/Features/Pay/RemindLogView.swift
 M ios/TanjiNative/Sources/Features/Settings/AccountFormView.swift
 M ios/TanjiNative/Sources/Features/Settings/AssignAccountView.swift
 M ios/TanjiNative/Sources/Features/Settings/ImportBackupView.swift
 M ios/TanjiNative/Sources/Features/Settings/SettingsView.swift
 M ios/TanjiNative/Sources/Features/Stats/StatsView.swift
 M ios/TanjiNative/Sources/Features/Trip/TripView.swift
 M ios/TanjiNative/Sources/Model/Models.swift           # AccountPalette 浅深两套
 M ios/TanjiNative/project.yml                         # 去掉 UIUserInterfaceStyle: Light
 M testflight/app-store-connect.json                   # 范围外：真实上传记账，保留不回退
?? docs/hig-review-2026-12-03.md
?? docs/hig-round-plan-2026-12-03.md
?? ios/TanjiNative/Sources/Design/PageScroll.swift
?? ios/TanjiNative/Tests/ThemeTests.swift
?? ios/TanjiNative/UITests/TanjiAXOverflowProbe.swift
?? ios/TanjiNative/screenshots/                        # 旧图，待重拍
?? ios/TanjiNative/selftest-screenshots.sh
```
