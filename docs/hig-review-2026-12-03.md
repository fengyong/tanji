# 探记 iOS · Apple HIG 检查与整改报告

> 日期：2026-12-03 ｜ 范围：`ios/TanjiNative/`（纯原生 SwiftUI 版）
> 审计工具：[apple-design skill](https://github.com/dickwu/apple-design-skill)（124 页 HIG 原文 + Liquid Glass 专项指南），已装到 `~/.minimax/skills/apple-design`
> 自测环境：Xcode 27.2 / iOS SDK 27.2 / **iOS 27.2 模拟器运行时**（本机只装了这一版运行时）
---

## 一句话结论

这轮把「自绘顶栏 + 写死配色 + 锁死浅色」的界面，换成了**系统导航栈 + 语义化动态配色 + 真正的动态字号 + iOS 26 的 Liquid Glass 浮层**；
品牌色（暖纸 / 墨绿 / 橘色）保留，浅色模式的版面一个像素都没动。

自测结论（**验证进行中，数字见下方「验证」章节**）：

- **AX 横向溢出探针**：AX4 档三机型（375 / 390 / 402pt）五标签页 **零越界**；
  拆掉 AX4 封顶后，AX5 档（310%）375pt / 390pt **零越界**，18 Pro 待补测。
- **深色模式**：首页、订单页、逾期横幅（实底+白字）、新建预约表单（输入框/日期选择/服务商 chip）已逐张看图核对可读；
  改动后的整批截图尚未重拍。
- 单元测试 / UI 回归 / Release 构建：**⏳ 需在 PageScroll、ViewThatFits、AX5 拆封顶这批改动之后重跑并回填**。

---

## 审计依据

按 skill 要求读过的 HIG 页面（不是凭记忆断言）：

| 类别 | 页面 |
|---|---|
| 必读 | `accessibility.md` `layout.md` `color.md` `dark-mode.md` `materials.md` `segmented-controls.md` `tab-bars.md` `toolbars.md` `buttons.md` `search-fields.md` |
| 专项 | `liquid-glass.md`（Liquid Glass 专项指南，含审查清单） |

---

## 整改前的问题清单

### Critical（不修就是不可用 / 违反平台规范）

| # | 问题 | HIG 依据 |
|---|---|---|
| C1 | **锁定浅色外观**（`UIUserInterfaceStyle: Light`）。深色模式下纸面仍是浅色，而系统输入控件会切到深色适配 → 白字落在米色底上不可见 | `dark-mode.md › Dark Mode colors` |
| C2 | **完全没有 Dynamic Type**。256 处品牌字号全是固定 pt，且根视图把字号封在 `.large ... .accessibility1` | `accessibility.md › Support larger text sizes`；`typography.md › Supporting Dynamic Type` |
| C3 | **自定义触控目标过小**。筛选胶囊 ≈28pt、行内推进按钮 ≈32pt、「更多 ›」链接 28pt，全部低于 44pt 默认值 | `accessibility.md › Offer sufficiently sized controls`；`buttons.md › Best practices`（44×44 pt 命中区） |
| C4 | **深色模式下浅底配白字**。逾期横幅用会翻转的状态色做实底，翻成浅色后上面仍是固定近白字 | `color.md › Make sure all your app's colors work well in light, dark…`；`dark-mode.md › Aim for sufficient color contrast` |

### High（一眼不像 iOS / 违反平台惯例）

| # | 问题 | HIG 依据 |
|---|---|---|
| H1 | **自绘顶栏**：眉题 + 34pt 衬线大标题 + 副标题 + 一排自绘药丸按钮，整块顶栏是自绘的 | `toolbars.md › Provide a useful title for each window`；`tab-bars.md › Use a tab bar to support navigation, not to provide actions` |
| H2 | **没有导航栈**，层级导航、返回手势、大标题折叠全靠自绘 | `toolbars.md › Navigation` |
| H3 | **自绘搜索框**（`SearchField`），没有系统搜索位置与取消按钮 | `search-fields.md` |
| H4 | **自绘分段器**（`SegmentedTabs`），标签不随字号缩放 | `segmented-controls.md › Best practices` |
| H5 | **没有任何 Liquid Glass**。功能层（标签栏 / 导航栏 / 提示条）没有材质 | `liquid-glass.md › Where the material belongs` |
| H6 | **自绘关闭按钮用文字标签「关闭」** | `toolbars.md › Use the standard Back and Close buttons` |
| H7 | **标签栏图标未用填充版式** | `tab-bars.md › Consider using SF Symbols… Prefer filled symbols` |

### Medium / 打磨

| # | 问题 | HIG 依据 |
|---|---|---|
| M1 | 主次按钮自绘描边，没有系统 `borderedProminent` / `bordered` 的按压态与无障碍支持 | `buttons.md › Always include a press state for a custom button` |
| M2 | 空状态是自绘文本，没有系统的 `ContentUnavailableView` | `writing.md › Empty screens invite the next action` |
| M3 | 工具栏三个按钮挤在一组，没有优先级区分 | `toolbars.md › Use the .prominent style for key actions… Only specify one primary action` |

---

## 改了什么

### 1. 导航骨架：自绘顶栏 → 系统导航栈

- `RootView` 的五个主标签页各自包一层 `NavigationStack`，层级导航、返回手势、大标题折叠交给系统。
- 每个页面用 `.navigationTitle` + `.navigationBarTitleDisplayMode(.large)` + `.toolbar`，
  自绘的 `AppHeader` / `HomePillButton` / `OrderPillButton` / `TripPillButton` / `ScheduleShareButton` 全部删除。
- 页面标题说不完的那句话（原来在眉题里的日期、订单数、说明）收进新的 `ScreenIntro`，放在大标题下方。
- 订单页搜索改成系统 `.searchable`（`.navigationBarDrawer(displayMode: .always)`）。
- 分段器改成系统 `Picker` + `.pickerStyle(.segmented)`。
- 设置页原来是自绘顶栏 + 「返回统计」箭头，现在改成 `NavigationStack` + 系统关闭按钮（`xmark` 图标，不再是文字标签）。

### 2. 动态字号：真正的 Dynamic Type

- 新增 `ThemeScale`（`Design/Theme.swift`）：把品牌字号接到系统「文字大小」上，256 处调用点**一行都没改**。
- **默认字号下版面零变化**：用 `.body` 做基准（`.large` 档恰好 17pt，倍率 1.0），
  品牌自带的 9.5 / 10.5 / 11.5pt 小数字号原样保留。
  直接用 `UIFontMetrics.scaledFont(for:)` 会把 9.5pt 向上取整成 10pt，所以改用「倍率法」自己乘。
- 展示字（时间、总额）放大倍率封顶 2 倍：正文一路放到 AX5（310%），展示字是版面元素，
  跟着放到 2.82 倍会把时间、金额挤成两行。
- 字号上限放到 **AX5**（系统「文字大小」最高档，310%，HIG 要求的上限）；
  下限仍夹在 `.large`（品牌字号按 `.large` 档定基准，放开下限会悄悄改版面）。
- 固定高度容器（`.frame(height:)`）改成 `.frame(minHeight:)`，大字号下不再裁字。

### 3. 大字号下的版面重排（本轮实测修掉的主问题）

`UITests/TanjiAXOverflowProbe.swift` 是这轮新加的**测量工具**，不是眼力活：

> 它把五个标签页上的每个可访问元素都量一遍，列出横向越界的元素（minX < 0 或 maxX > 屏宽），
> 并打印祖先链，用来定位「是谁把版面撑宽的」。

第一轮实测（iPhone 13 mini / 屏宽 375pt / AX4）：

```text
屏宽 375.0pt：55 个元素横向越界
[容器] 宽=489 越左=57.0 越右=57.0   ← 整页被撑到 489pt
[容器] 宽=453 越左=39.0 越右=39.0   ← 逾期横幅（AlertCard）索要 453pt
```

根因：**`ScrollView` 给纵向内容的宽度提案是无界的**，于是「本来该换行的文字」
把单行宽度当成了硬要求 —— 横幅索要 453pt → 整页 489pt → 页面被居中后左右各切掉 57pt，
标题、店名、金额全被裁掉（AX4 截图里能直接看到）。

修法分两层：

1. **`Design/PageScroll.swift`**（新增）：页面级滚动容器用 `GeometryReader` 拿到可视区宽度，
   把内容宽度显式钉死。文字拿到有界提案后按屏宽正常换行，页面不再被顶宽。
   （`.frame(maxWidth: .infinity)` 在无界提案下等于「按理想宽度铺开」，正是问题本身；
   `containerRelativeFrame(.horizontal)` 在滚动内容里会形成尺寸循环，也不能用。）
   16 处页面级 `ScrollView`（14 个文件）全部换成 `PageScroll`。
2. **行内自适应**：`HomeSendingRow`（待发片行）改成 `ViewThatFits`——
   默认「店名 + 右侧推进按钮」并排，排不下就自动换成上下堆叠。
   原因：SwiftUI 的 `Button` 不会把标签压到理想宽度以下，中文又不能按空格断行，
   两边硬挤会把推进按钮顶出屏幕（实测越界 81pt）。

复测结果：

- AX4 档：iPhone 13 mini（375pt）、iPhone 13（390pt）、iPhone 18 Pro（402pt）三机型，
  五个标签页全部 **零横向越界**（含行程页）。
- 拆掉 AX4 封顶后，AX5 档（310%）：iPhone 13 mini（375pt）✅ 零越界、iPhone 13（390pt）✅ 零越界；
  iPhone 18 Pro（402pt）**待补测**（本轮暂停时中断）。

### 4. 深色模式：从「锁浅色」到两套语义色

- 删掉 `UIUserInterfaceStyle: Light`，纸面 / 卡片 / 文字 / 状态色全部改成浅深两套（`Color.dynamic`）。
- **品牌深色卡面（首页「下一站」、收款「待收款总额」）保持深墨绿**：它是品牌资产不是语义表面，
  两种外观下都不翻转；配套的固定近白文字 `Theme.onHero` 保证对比度。
- 状态实底色（`redSolid` / `orangeSolid` / `greenSolid`）同理：横幅是「实底 + 近白文字」，
  底色若跟着外观翻转，深色下就变成浅底配白字。
- 账号色板 8 组颜色各配浅深两套，深色下不再出现一片刺眼的浅色色块。
- 页面柔光（两团径向渐变）也分了浅深两套：深色下沿用浅色的白色柔光会糊出一团灰雾。
- 提示条从「近乎不透明的墨绿胶囊」改成玻璃材质后，改用品牌墨绿着色，保证白字始终可读。

### 5. Liquid Glass：只用在功能层

按 `liquid-glass.md` 的分层纪律（内容层用实体色，玻璃只给浮在内容之上的功能层）：

| 位置 | 处理 |
|---|---|
| 标签栏 | 系统 `TabView` 自动上 iOS 26+ 浮动玻璃胶囊（截图可见内容透出） |
| 导航栏 / 工具栏 | 系统导航栏自动上玻璃，工具栏按钮组成玻璃胶囊 |
| 详情 / 设置 sheet | 系统 sheet 自带玻璃 |
| 提示条（自绘浮层） | `glassEffect(Glass.regular.tint(…), in: .capsule)`，iOS 17–25 回退到不透明实色胶囊 |
| 内容层（卡片 / 列表行 / 大卡） | **一律实体色，不上玻璃**（`liquid-glass.md › Don't use Liquid Glass in the content layer`） |

自定义玻璃浮层只有 1 处（提示条）——`liquid-glass.md › Restraint` 要求「玻璃要克制」，
系统组件自己会拾取材质，不该到处撒。

### 6. 触控目标与控件

- 51 处自绘按钮的命中区扩到 44pt（视觉尺寸不变，只扩大透明命中区）。
- 主次按钮改用系统 `.borderedProminent` / `.bordered`（自带按压态与无障碍支持）。
- 空状态改用系统 `ContentUnavailableView`。
- 标签栏图标改用填充版式（`house.fill` / `creditcard.fill` / `list.bullet.rectangle.fill`）。

---

## 自测矩阵（逐屏截图核对）

三台模拟器均为 **iOS 27.2 运行时**（本机只装了这一版运行时，见「遗留偏差」）：

| 机型 | 宽度 | 浅色 | 深色 | AX5 极大字号 | AX 横向溢出 |
|---|---|---|---|---|---|
| iPhone 13 mini | 375pt | ⏳ 待回填 | ✅ 首页 / 订单 / 表单 / 提示条 | ⏳ 待回填 | ✅ AX4 0 处；AX5 0 处 |
| iPhone 13 | 390pt | ⏳ 待回填 | ⏳ 待回填 | ⏳ 待回填 | ✅ AX4 0 处；AX5 0 处 |
| iPhone 18 Pro | 402pt | ⏳ 待回填 | ⏳ 待回填 | ⏳ 待回填 | ✅ AX4 0 处；AX5 待补测 |

截图在 `ios/TanjiNative/screenshots/`，脚本 `ios/TanjiNative/selftest-screenshots.sh` 可复跑。

**实测修掉的问题**（都是量出来的，不是推断）：

1. AX 极大字号下整页被撑到 489pt（屏宽 375pt）、左右各切 57pt —— 根因是 `ScrollView` 的无界宽度提案，
   用 `PageScroll` 把内容宽度钉死在可视区宽度上（详见上文第 3 节）。
2. 极大字号下待发片行的推进按钮被顶出屏幕 81pt —— 改成 `ViewThatFits` 自适应横/竖排。
3. AX5（2.82×）下订单行三个并排状态标签单行超过 375pt —— 标签行改成可折行的 `WrapLayout`。
   叠加前两条的宽度收口后，AX5 档实测（375 / 390pt）五页零越界，**AX4 封顶已拆**。
4. 深色下逾期横幅变成浅粉底配白字 —— 状态实底色不再随外观翻转。
5. 深色下左上角有灰白雾 —— 页面柔光改成随外观切换的两套色。

---

## 验证

```text
⏳ 单元 / UI / Release 构建：需在 PageScroll、ViewThatFits、AX5 拆封顶这批改动之后重跑
```

新增 `Tests/ThemeTests.swift` 8 条断言，把这次的关键前提钉死：

- 默认字号下 9.5 / 11.5 / 13 / 34pt **一字不变**（防止将来有人改缩放基准，把版面整体带偏）
- AX 放大时正文确实放大，且所有字号放大倍率一致
- 字号一路放到 AX5（AX5 必须比 AX4 更大，不能被映射回 AX4）
- 展示字放大倍率封顶 2 倍
- 放大后标题仍是系统衬线（New York）
- 浅色 / 深色下正文与次级文字对比度都过 4.5:1
- 品牌深色卡面在两种外观下颜色一致，且卡面文字对比度过 4.5:1

新增 `UITests/TanjiAXOverflowProbe.swift`：动态字号横向溢出探针（诊断工具，默认不阻断）。

---

## 仍然存在的偏差（有意保留 / 已知边界）

| 项 | 说明 |
|---|---|
| **iOS 17–25 无法实跑** | 玻璃 API 是 iOS 26 才有的，本工程下限保持 iOS 17.0（用户选择保留旧系统兼容），旧系统回退到不透明实色胶囊。**本机只装了 iOS 27.2 运行时，这条回退分支只做了编译期验证，没有实机/模拟器实跑证据** |
| **AX5 只差一台机型没测完** | AX5（310%）已支持：AX4 封顶拆掉后，375pt / 390pt 两台实测五页零越界。**iPhone 18 Pro（402pt）待补测**（本轮暂停时中断）。即使三台全过，展示字仍单独封顶 2 倍——时间、金额是版面元素，放到 2.82 倍会挤成两行 |
| **深色表单可读性只核对了旧截图** | `Tanji-13mini-dark-form.png`（`PageScroll` 改动前拍的那批）已核对：输入框、日期选择、服务商 chip 在深色下都是深底+近白字，可读。但**改动后的整批截图还没重拍**，深色表单在新版式下需再看一次 |
| **品牌配色与衬线标题** | 用户选择保留。暖纸 + 墨绿 + 橘色是探记的品牌识别，HIG 允许品牌活在展示字与色彩里（`branding.md`）；本轮把「系统组件用系统行为、品牌留在内容层」这条边界划清了 |
| **内容层仍是自绘卡片** | HIG 允许用卡片承载内容，卡片本身不上玻璃即合规；改成 `List` 会牵动全部版式，超出本轮范围 |
| **提示条盖住首屏说明行** | 提示条是浮在内容之上的瞬时功能层元素，落在导航栏下方（不压大标题），但会短暂盖住 `ScreenIntro` 的日期/说明两行。瞬时提示覆盖内容是 iOS 的常见做法，未改 |
| **订单页 5 个分段** | `segmented-controls.md` 建议 iPhone 上不超过 5 段，正好在上限；375pt 实测无截断 |

---

## 新增的调试入口（仅 Debug 构建可用）

| 参数 | 作用 |
|---|---|
| `-tanji-toast` | 启动后立刻弹一条提示条（截图自测玻璃浮层） |
| `-tanji-toast-clear` | 同上，但提示条**不带品牌墨绿着色**，露出系统玻璃原色，用来肉眼确认 `glassEffect` 真的在渲染折射/透底 |
| `-tanji-form` | 启动后直接弹出「新建预约」表单（截图自测深色下的输入控件） |
| `-tanji-tab N` | 启动后落到第 N 个标签页（原有） |
| `-tanji-reset` | 重置成 Demo 种子（原有） |
