## 概述

本仓库存在两套并行的前端风格实现：纯 iOS 原生版使用 SwiftUI 的集中式 `Theme` 设计系统，Capacitor 混合壳承载的 PWA Web 前端则使用一份轻量 CSS + CSS 变量的 design tokens。两者共同服务于“探记”应用，通过 `design-preview/`、`docs/proto/` 下的 HTML/CSS 原型保持视觉对齐。

## 1. SwiftUI 原生端 — 设计系统集中在 `Design/`

核心文件位于 `ios/TanjiNative/Sources/Design/`，采用「枚举 + 全局单例」的组合模式：

- **`Theme.swift`** —— 全部视觉规范的中枢。
  - 品牌色盘以 `Color.dynamic(light:dark:)` 为基本构造器，每支颜色都提供浅色 / 深色两套取值（如 `paper`、`ink`、`brand`、状态色 green/orange/red/blue/purple 及其 `-soft` 变体），深色不是简单把浅色调暗而是重配一套，以保证正文对比度 ≥ 4.5:1。
  - 定义常量形视觉参数：`radius: 22`、`radiusSmall: 14`、`shadow = Color.black.opacity(0.06)`；同时提供 `heroSurface`（深墨绿 `#17352F`）、`onHero`（近白 `#FFFCF6`）、`onAccent` 这类不随外观翻转的语义表面/文字色。
  - 标题字体使用系统衬线体（`.serif`，注释说明中文自动回落到宋体），并通过 `maxScale: 2.0` 封顶放大倍率，避免超大字号把卡片撑破。
  - `ThemeScale` 是一个 `final class` + `ObservableObject` 全局单例，把品牌固定字号接入系统「文字大小」设置：以 `.body` 基准 17pt 计算缩放倍率，默认档严格 1.0（不改变任何像素），用户调大字号时整应用等比放大。注释明确说明：因品牌字号散布在 17 个文件约 256 处调用，且 `Chip.font`、`MoneyText.font` 以默认参数值形式求值，走 Environment 注入行不通，所以使用全局单例只在一处读取当前字号档。
- **`Components.swift`** —— 页面骨架与通用原语组件。复用 `Theme` 的配色与字号，例如 `ScreenBackground` 用 `Theme.paper` 做暖纸底色再加两组径向柔光 `glowTop`/`glowBottom`；`CardBox` 用 `RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)` 统一圆角；`SectionTitle`、`Chip` 等组件一律从 `Theme.body(...)` 取字号、从 `Theme.*` 取前景色。
- **`ToastHost.swift`**、**`WrapLayout.swift`** —— 支撑组件（通知浮层、瀑布流布局）也通过 `Theme` 取值。

约定：业务视图（`Features/*/`）中不再直接写 `Color(red:green:...)` 或字面量字号，应通过 `Theme.xxx` 和 `Theme.body(...)`、`Theme.display(...)` 访问；新增颜色必须同时在 light/dark 两侧给出。`Tests/ThemeTests.swift` 断言字体实际 pt 值，验证字号缩放契约不被破坏。

## 2. PWA Web 前端 — CSS Variables + CSS 类

- **`docs/proto/app.css`** —— 原型预览的完整样式表，定义了与设计稿对齐的一套 design tokens：
  - `--bg`、`--card`、`--ink`、`--sub`、`--line` 等表面与文字 token，以及 `--brand:#FF6A2B`、`--green`、`--orange`、`--red`、`--blue`、`--purple` 及各自 `-soft` 补色。
  - `--r:16px` 作为统一的圆角半径 token。
  - 组件级 BEM 风格类：`.card`、`.row`、`.chip`（`.c-blue/.c-purple/.c-orange/.c-green/.c-gray/.c-red/.c-ink` 变体）、`.btn`（`.primary/.green/.tint/.ghost/.danger-ghost`）、`.btn-pill`、`.mini-btn`、`.seg`、`.search`、`.menu-row`、`.alert-card`、`.bars`、`.mgrid`、`.week`、`.stepper` 等。
  - 手机外壳模拟器 `.phone`、`@media (display-mode: standalone)` 下隐藏刘海与底栏、按 `env(safe-area-inset-*)` 补齐安全区。
- **PWA 入口 `www/index.html` / `www/app.js` / `src/app/ui.js`** —— `ui.js` 集中生成 DOM 结构并内联少量 keyframe 动画；各页面视图放在 `src/app/views/*.js`。
- **`docs/product-design-v0.6.html`、`docs/prototype-v0.1.html`、`docs/design-preview/*.html`** —— 原型与设计评审用 HTML，独立于生产代码但复同套 token。

## 3. 架构约定与约束

- 两层前端共享同一份业务模型与数据格式（SQLite schema），因此视觉 token 是两条实现线对外一致的锚点：原生端 `Theme` 中的 HEX 色值（如 `paper=#F4F1E8`、`brand=#E9683C`、`heroSurface=#17352F`）与 Web 端 `--brand`、`--bg` 需同步维护，文档评审流程会核对这一对齐。
- 深色模式策略：**不是**对浅色做反转，而是每支颜色显式写出 dark 侧新值；`brandAction` 是反例（注释强调两种外观都用同一个深橘 `#C54E2C`），否则近白文字在深色下达不到 4.5:1。
- 无障碍可缩放：原生端 `ThemeScale` 通过 `UIFontMetrics` 以 `.body` 为基准等比放大，并在 `displayFont` 上强制 `maxScale: 2.0` 防止展示字过度膨胀；这是 `Tests/ThemeTests` 的断言目标。
- 排版：原生端使用系统字体族加 `Font.Design.serif` 作标题（中文自动回落到宋体），禁止直接使用自定义字体后再套 weight（会导致动态字号失效）；Web 端 font-family 顺序为 `-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Helvetica Neue", sans-serif`。
- 设计决策来源：大量注释记录了为何选择该方案（字号单例 vs Environment、`maxScale` 取舍、`border-radius` 值来自 HIG Round 规划文档 `hig-round-handoff-*.md`），属于已记录的受约束约定。