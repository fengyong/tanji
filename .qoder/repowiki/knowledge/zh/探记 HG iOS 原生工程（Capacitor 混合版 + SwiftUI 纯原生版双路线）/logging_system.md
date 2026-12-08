## 概览

本仓库**没有统一的日志抽象或第三方日志框架**。Swift 原生端与 JS 前端分别使用各自的底层输出 API，形成两条互相独立的输出通道。

- Swift（iOS/TanjiNative）：直接调用 `print`，并通过 `#if DEBUG` 编译开关控制调试相关逻辑；未见 `os_log` / `NSLog` 的使用。
- JS（src/www + scripts）：全部使用 `console.log / console.warn / console.error`，并以 `[TanJi]` 作为错误/警告消息的统一前缀。

## Swift 侧观察到的约定

1. **仅一处 `print`**，位于 `ios/TanjiNative/UITests/TanjiAXOverflowProbe.swift:95`，用于 UI 测试报告横向溢出信息，属于测试用例内部诊断输出。
2. **`DEBUG` 条件编译是主要的运行时开关**：
   - `ToastHost.swift` 在 `ToastOverlay.isPlainGlass` 中使用 `#if DEBUG return DebugSelfCheck.showPlainGlassToast`，在 Debug 构建下以原色玻璃浮层做渲染自测。
   - `TanjiApp.swift`、`NavigationState.swift`、`DebugSelfCheck.swift`、`AppModel.swift` 均以 `#if DEBUG` 包裹测试入口、调试自检参数解析等，Release 构建完全不含这些分支。
3. **`DebugSelfCheck`**（`ios/TanjiNative/Sources/App/DebugSelfCheck.swift`）是唯一被集中管理的调试钩子集合，通过 `ProcessInfo.processInfo.arguments` 解析 `-tanji-*` 启动参数，提供 `tab / openSettings / exportOnLaunch / resetOnLaunch / forceAmountHidden / forceAmountVisible / showToastOnLaunch / showPlainGlassToast / openOrderForm / forceNotifyDenied` 等能力。该枚举整体用 `#if DEBUG` 包裹，因此不进入 Release 产物。
4. **未使用** `os_log` / `OSLog` / `NSLog`，也没有任何封装的 Logger 类型、log level 管理或 sink 路由配置。

## JS 侧观察到的约定

1. **所有业务代码均使用 `console.warn / console.error`**，并强制以 `[TanJi]` 前缀开头，便于在 DevTools 中按模块筛选：
   - `src/app/storage.js`：SQLite 连接残留清理失败、写入失败、读取失败、副本内容无效、到期定位格式无效等场景均输出 `[TanJi] ...` 提示，并用 `warn` / `error` 区分严重程度。
   - `src/app/main.js`：`[TanJi] SQLite 初始化失败`。
   - `src/app/native-tabs.js`：`[TanJi] 原生底栏状态同步失败`。
   - `src/app/notify.js`：催收提醒 / 出片提醒 / 单次提醒排程失败，统一 `[TanJi] ...排程失败`。
   - `src/app/export.js`：导出失败输出原始 `console.error('导出失败',e)`（无前缀，为历史例外）。
   - `src/app/sqlite-bytes.js`：`sqlite build fail`（无前缀）。
2. **同一份源码被复制到 `www/app.js` 并由 webpack/esbuild 产出二进制**，因此在 `www/app.js` 中存在与 `src/app/*` 语义一致但已压缩编码的内容，包括对应位置的 `[TanJi]` warn/error 行。
3. **`scripts/*.mjs`**（`add-internal-tester.mjs`、`asc-api.mjs`）直接使用 `console.log` / `console.error` 输出 CLI 结果，无 `[TanJi]` 前缀。
4. **`www/vendor/sqlite3.mjs`** 是第三方库（wasm-bindgen 生成的 sqlite3 绑定），其中大量 `console.log`/`console.debug`/`console.warn`/`console.error` 由第三方自身驱动；其顶部将 `console.log.bind(console)` / `console.debug.bind(console)` / `console.warn.bind(console)` / `console.error.bind(console)` 暴露给上层通过 `config.log / config.debug / config.warn / config.error` 注入，这是仓库对第三方输出的可配置点，不属于业务方自行实现的日志子系统。

## 结论

- **日志框架**：不存在。Swift 端用 `print`（仅测试用）+ `#if DEBUG` 条件编译；JS 端用浏览器 `console.*`。
- **结构化字段**：无日志记录器对象、无日志级别常量、无结构化字段模型；仅有以 `[TanJi]` 开头的字符串前缀作为人类可读的分隔标记。
- **Sink / 路由**：无任何中间层——Swift 输出到 Xcode console / system log（由 `print` 默认行为决定），JS 输出到 Web Console，三方库（sqlite3）可通过 `config.*` 注入自己的输出函数。
- **约束**：无 lint 规则或脚本强制要求统一日志接口；`#if DEBUG` 包裹的调试钩子是唯一被集中管理的调试边界。