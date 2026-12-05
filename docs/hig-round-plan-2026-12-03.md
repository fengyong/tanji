# 探记 iOS 界面风格检查与优化 · 工作计划与状态

> 建档：2026-12-03 ｜ 范围：`ios/TanjiNative/`（纯原生 SwiftUI 版）
> 配套文档：`docs/hig-review-2026-12-03.md`（HIG 检查报告，验证数字随实测回填）
> 分支：`tanji-native-ios` ｜ **本轮未提交、未推送**
> **状态：2026-12-03 00:5x 用户要求暂停开发**，以下第 2 节是恢复时的准确起点

---

## 0. 一句话

把「自绘顶栏 + 写死配色 + 锁死浅色」的界面，改成**系统导航栈 + 语义化动态配色 + 真 Dynamic Type（含 AX5 最高档）+ iOS 26 Liquid Glass**，
品牌色（暖纸 / 墨绿 / 橘色）全部保留，浅色模式版面零变化。

---

## 1. 已确认的决策（用户拍板，别再翻）

| 决策点 | 结论 |
|---|---|
| 视觉力度 | **保留品牌配色**，只补规范项（导航栈 / 动态字体 / 标准控件 / 玻璃浮层），不做全量换肤 |
| 玻璃与系统下限 | **保留下限 iOS 17**：iOS 26+ 真 Liquid Glass，iOS 17–25 回退实色胶囊 |
| 改造范围 | **设计层 + 全部 6 个模块**（首页 / 行程 / 订单 / 收款 / 统计 / 设置） |
| 深色模式 | **同时支持深色模式**，用语义色适配，修掉锁浅色的根因 |
| 动态字号上限 | **AX5（系统最高档，310%）**——原 AX4 封顶是为绕开溢出根因，根因修掉后已拆封顶 |

---

## 2. 当前状态一览

| 阶段 | 状态 |
|---|---|
| HIG 审计（skill + SDK API 核实） | ✅ 完成 |
| 设计层改造（深色语义色 / Dynamic Type / 玻璃 / 标准控件） | ✅ 完成 |
| 导航骨架迁移（NavigationStack 等） | ✅ 完成 |
| 6 个模块顶栏迁移与深色适配 | ✅ 完成 |
| **AX 大字号横向溢出根因修复** | ✅ 完成（`PageScroll` + `ViewThatFits`） |
| AX4 溢出探针（三机型 × 五页） | ✅ 完成：375 / 390 / 402pt 全部 **0 处越界** |
| AX5 溢出探针（拆封顶后） | 🔄 **部分完成**：13 mini（375pt）✅ 0 处越界；iPhone 13（390pt）✅ 0 处越界；**iPhone 18 Pro（402pt）被暂停打断，未出结果** |
| 单元测试 + UI 回归（改动后重跑） | ⬜ 待跑（上一轮 79 + 6 全绿，但那是 `PageScroll` / `ViewThatFits` / 拆封顶之前的数字） |
| Release 构建（TestFlight 归档路径） | ⬜ 待跑 |
| 整批截图重拍（含无着色玻璃对照图） | ⬜ 待跑 |
| `docs/hig-review-2026-12-03.md` 按实测回填 | ⬜ 待做（当前文件里的数字是「⏳ 待回填」占位，**不要当成结论**） |

---

## 3. 本轮关键技术结论（都是量出来的，不是推断）

### 3.1 AX 横向溢出的根因与修法

**现象**：AX4（234%）下整页被撑到 **489pt**（屏宽 375pt），页面居中后左右各切掉 57pt，
标题、店名、金额全被裁掉。

**根因**：`ScrollView` 给纵向内容的**宽度提案是无界的**，
于是「本来该换行的文字」把单行宽度当成硬要求 ——
首页逾期横幅索要 453pt → 整页 489pt → 居中裁切。

**修法两层**：

1. `Sources/Design/PageScroll.swift`（新增）：`GeometryReader` 拿可视区宽度 → 显式定宽。
   文字拿到有界提案后按屏宽正常换行，页面不再被顶宽。
   16 处页面级 `ScrollView`（14 个文件）全部换成 `PageScroll`。
   - `.frame(maxWidth: .infinity)` 在无界提案下等于「按理想宽度铺开」，正是问题本身，不能用。
   - `containerRelativeFrame(.horizontal)` 在滚动内容里会形成尺寸循环（实测 App 卡在载入页），也不能用。
2. `HomeSendingRow`（待发片行）改 `ViewThatFits`：默认「店名 + 右侧推进按钮」并排，
   排不下自动换上下堆叠。原因：SwiftUI 的 `Button` 不会把标签压到理想宽度以下，
   中文又不能按空格断行，两边硬挤会把推进按钮顶出屏幕（实测越界 81pt）。

### 3.2 AX5 封顶已拆

原先 `.dynamicTypeSize(.large ... .accessibility4)` + `ThemeScale.cappedCategory`（AX5→AX4）
是为了绕开上面那个溢出根因。根因修掉后：
拆封顶 → 13 mini 在 AX5（310%）下五页仍 **0 处横向越界** → 封顶删除，
`ThemeTests.testScaleIsCappedAtAccessibilityFour` 改名为 `testScaleReachesAccessibilityFive`。

**下限仍夹在 `.large`**：品牌字号按 `.large` 档定基准，放开下限会悄悄改版面。

### 3.3 动态字号用「倍率法」而不是 `scaledFont(for:)`

- 基准：`.body` 在 `.large` 档恰好 17pt → 默认档倍率严格 1.0，9.5 / 11.5 / 13 / 34pt 一字不变。
- `UIFontMetrics.scaledFont(for:)` 会把 9.5pt 向上取整成 10pt，默认档就改了版面 → 不用。
- 展示字（时间 / 总额）单独封顶 2 倍（版面元素）。

---

## 4. 剩余步骤（照着执行即可）

### 步骤 1：补跑 AX5 探针（只剩 18 Pro 一台）

```bash
cd /Users/ola/drax-toolbox/tanji-native-ios
# 注意：模拟器字号已被复位成 large，跑之前先设 AX5
xcrun simctl ui E874E1B1-36E7-42F6-A315-B7EFB27F5AB0 content_size accessibility-extra-extra-extra-large
xcodebuild test -project ios/TanjiNative/TanjiNative.xcodeproj -scheme TanjiNative \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=Tanji-18Pro' \
  -only-testing:TanjiNativeUITests/TanjiAXOverflowProbe \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'
```

已完成：13 mini（375pt）✅、iPhone 13（390pt）✅，两台五页均「无横向越界」。

判据：五个标签页全部「无横向越界」才算 AX5 通过。
**若出现越界**：按输出里的元素与越界点数恢复 AX4 封顶
（`ThemeScale` 里的 AX5→AX4 映射 + `TanjiApp` 的 `.accessibility4` 上限 + 改回 `ThemeTests`），
并把越界实测数据写进报告，不要沿用旧的结论。

### 步骤 2：重跑测试（改动后必须重跑，旧数字作废）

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

预期：单元 79 项（含 `ThemeTests` 8 项，其中已把封顶那条改成 `testScaleReachesAccessibilityFive`）、
UI 回归 6 项。

### 步骤 3：整批重拍截图

```bash
cd /Users/ola/drax-toolbox/tanji-native-ios
"/Users/ola/.minimax/bin/mavis-trash" -- ios/TanjiNative/screenshots/*.png   # 旧图必须清空
bash ios/TanjiNative/selftest-screenshots.sh
```

脚本已改成拍 **AX5** 档（`accessibility-extra-extra-extra-large`，文件名 `-ax5-`），
每台 14 张：5 浅色标签页 + 2 深色 + 2 提示条 + 2 无着色玻璃对照 + 1 深色表单 + 2 AX5。

### 步骤 4：核对玻璃对照图（关键）

打开 `ios/TanjiNative/screenshots/Tanji-13mini-light-toast-clear.png`，确认：

- 胶囊里确实有「已保存到「文件 › 探记」」这行字（说明 `-tanji-toast-clear` 触发链路通了）；
- 胶囊是**半透明**的，底下的「12月3日 · 周四」能透出来 / 被边缘折射。

**拿到这张图之前，不要在报告里写「提示条玻璃已实测」。**
正式样式（墨绿 tint 0.88）看起来像实色胶囊，这是设计取舍；
对照图（无着色）才证明 `glassEffect` 真的在渲染。

### 步骤 5：回填报告

把 `docs/hig-review-2026-12-03.md` 里所有「⏳ 待回填」换成实测数字：
自测矩阵三行、开头「一句话结论」、「验证」章节的代码块、遗留偏差里的 AX5 那一行。

---

## 5. 关键命令与设备

### 模拟器

| 名称 | UDID | 屏宽 |
|---|---|---|
| Tanji-13mini | 6971754E-5126-41F2-94EE-A6DE9AD657A8 | 375pt |
| Tanji-13 | BC121D8B-C9AB-4501-A5D0-DBE46F527319 | 390pt |
| Tanji-18Pro | E874E1B1-36E7-42F6-A315-B7EFB27F5AB0 | 402pt |

```bash
xcrun simctl ui <udid> appearance dark|light
xcrun simctl ui <udid> content_size large|accessibility-extra-extra-large|accessibility-extra-extra-extra-large
xcrun simctl launch <udid> com.ord.tanji.app -tanji-reset -tanji-tab 0 -tanji-toast|-tanji-toast-clear|-tanji-form
```

### 环境事实

- Xcode 27.2 / iOS SDK 27.2；**本机只装了 iOS 27.2 运行时** → iOS 17–25 的材质回退分支**只做了编译期验证，没有实跑**（报告里必须这么写）。
- 本机 `sandbox-exec` 不可用 → 所有编译/测试必须带 `OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'`。

---

## 6. 踩过的坑（别重试）

1. `containerRelativeFrame(.horizontal)` 加在 ScrollView 内容上 → **布局死循环，App 永久卡在载入页**。已全撤。
2. `Font.uiFont` 在此 SDK 不存在；要用 `scale.uiFont(...)`。
3. `UIFontMetrics.scaledFont(for:)` 把 9.5pt 取整成 10pt → 改倍率法。
4. SwiftUI `ContentSizeCategory` 的 AX 档名是 `.accessibilityMedium/…/.accessibilityExtraExtraExtraLarge`，**不是** `.accessibility1…5`（那是 `DynamicTypeSize`）。
5. `simctl ui content_size` 取值：`accessibility-extra-extra-large`（AX4）、`accessibility-extra-extra-extra-large`（AX5）。
6. 系统衬线不暴露 `.family`，判据是 `fontName` 含 `NewYork`。
7. 截图必须等够加载时间（首次安装后 ≥6 秒），否则拍到「正在载入探记」。
8. `xcrun simctl list devicetypes` 是全局列表，不证明某机型支持某运行时，要实际 `simctl create` 验证。
9. 溢出探针最初把**横向滚动容器**（行程页星期条）里的元素也判成越界 → 已按「滚动容器视口在屏内且内容比视口宽 = 横向滚动」排除。

---

## 7. 边界与不可碰的东西

- 纯原生版只动 `ios/TanjiNative/`，**不要碰** `www/`、`src/`、`ios/App/`（混合版）。
- 不得把 Team ID / UDID / 私钥 / 真实数据写进仓库。
- 改动用显式路径，**不要 `git add -A`**。
- 仓库 `AGENTS.md` 两条 Git 硬规则：提交标题必须以 agent/模型名开头；推送必须用 `fengyong` 账号 SSH 别名。
- 用户**未要求提交/推送**；要提交时先问。
- `testflight/app-store-connect.json` 的改动是今天 TestFlight 上传的**真实状态记账**（teamId 等敏感串提交版里本来就有，本次 diff 未新增敏感串），不属于本轮 UI 改造，**不要回退，也不要算进本轮变更清单**。

---

## 8. 交付清单（最终回复要写清楚）

1. 改了哪些文件、按「规范项 / 品牌保留 / 有意偏差」三类说清楚。
2. 自测矩阵：三机型 × 浅色 / 深色 / AX5，**写明系统版本 iOS 27.2**。
3. 验证数字：单元 N 项、UI 回归 N 项、Release 构建结果、溢出探针结果。
4. 开源 skill 的**安装位置与用法**：`~/.minimax/skills/apple-design`，来源 `github.com/dickwu/apple-design-skill`。
5. 遗留偏差：iOS 17–25 回退只做编译期验证（本机只有 27.2 运行时）。
6. 截图目录：`ios/TanjiNative/screenshots/`。

---

## 9. 暂停时的现场快照

- 三台模拟器已复位：字号 `large`、外观 `light`（避免下次跑截图时档位是脏的）。
- 工作区改动**全部未提交**，`git status` 与本文第 0 节口径一致：
  - 改：23 个 `ios/TanjiNative/` 下的文件 + `testflight/app-store-connect.json`（范围外的真实上传记账，保留不回退）。
  - 新增：`Design/PageScroll.swift`、`Tests/ThemeTests.swift`、`UITests/TanjiAXOverflowProbe.swift`、
    `selftest-screenshots.sh`、`docs/hig-review-2026-12-03.md`、本文档、`screenshots/`（旧图，尚未重拍）。
- `screenshots/` 里现在是**改动前 + AX4 旧状态**的 36 张，重拍时整批覆盖。
- 模拟器上装的 App：13 mini 与 iPhone 13 已装最新 Debug 构建（含 `PageScroll` / `ViewThatFits` / 拆封顶 / `-tanji-toast-clear`）；
  **iPhone 18 Pro 的探针被取消，可能还是上一版**，恢复后跑它的探针前先确认构建已更新。
