## 1. 总体思路

仓库包含两条代码线，各自采用与其语言惯例相符的错误处理方式：

- SwiftUI 原生端 (`ios/TanjiNative`)：使用 Swift 错误枚举 + `LocalizedError` 表达语义化错误，通过 `throws` / `try?` 向上冒泡，UI 层捕获后通过 `ToastHost` / `model.showToast()` 提示。
- Capacitor Web Shell 前端 (`src/app`)：大量使用裸 `throw new Error('…')` 做参数/备份校验；存储落盘失败则不抛错，改写入 `Store.status` 并在页面 banner 上显示文案。

## 2. 关键文件

| 模块 | 关键文件 | 职责 |
| --- | --- | --- |
| SwiftUI 数据校验 | `ios/TanjiNative/Sources/Model/BackupValidator.swift` | 定义 `enum BackupError: LocalizedError { case invalid(String) }`，校验 JSON/CSV/SQLite 导入并抛出带人类可读消息的错误 |
| SwiftUI 备份入口 | `ios/TanjiNative/Sources/Services/BackupService.swift` | `exportJSON/exportCSV/exportSQLite/loadImport/loadImportDetailed` 均标注 `throws`，调用时统一 `try?` / `do-catch`，用户可见错误用 `toastMessage` 呈现 |
| SwiftUI 生物识别 | `ios/TanjiNative/Sources/Services/AmountPrivacy.swift` | 封装 `authenticate(reason:) async throws`，把系统 `LAContext` 异常归一为 `AmountPrivacyError.unavailable/cancelled/failed(...)` |
| SwiftUI UI 提示 | `ios/TanjiNative/Sources/Design/ToastHost.swift` + `NavigationState` | 全局轻提示宿主栈（`toastHostStack`、`activeToastHostID`），同一时刻仅栈顶宿主渲染提示条，同时上报 `toastTopAnchor()` 避让标题 |
| Web 数据校验 | `src/app/storage.js` → `validateState()` | 白名单校验 version/v/threshold/order/payment/account，不合法即 `throw new Error('…')`；失败路径回落到 `Store.status` + DOM banner |
| Web 存储落盘 | `src/app/storage.js` → `persistSnapshot()` | SQLite 写成功但 localStorage 镜像失败时用 `setStorageStatus()` 提示第二副本写入失败；两者都失败则提示「改动仅在当前页面」 |
| 测试约束 | `tests/native-reliability.test.cjs` / `tests/export-schema.test.cjs` | 断言 `validateState` 的非法输入会 throw；明确记录 `buildSqliteBytes()` 内部 `catch` 吞异常的静默行为作为已知偏差 |

## 3. 架构约定

**Swift 侧**
- 业务级校验/导入错误集中定义为 `BackupError`，实现 `LocalizedError`（`errorDescription` 直接返回中文消息）。`
- 需要区分原因的二选一错误（如生物识别未配置/被取消/失败）归一化为专用枚举 `AmountPrivacyError`，外层 `catch let error as AmountPrivacyError` 透传、其他未知异常映射为 `.failed(localizedDescription)`。
- 外部可失败 API 一律标注 `throws`；调用方优先 `try?`（如 `DataStore.swift` 目录创建、JSON 解码回退默认值 `?? .standard`、通知注册）或显式 `do { try } catch` 再 `model.showToast(…)`。`fatalError`、`precondition`、`recover` 在当前产物中未见使用。

**JS 侧**
- 数据完整性校验集中在 `validateState()`，对字段名、版本白名单、金额范围、日期格式、头像 MIME 逐一检查，校验失败 `throw new Error('…')`；错误信息由 `main.js` 包装后在 UI 上展示。
- 非致命 I/O（IndexedDB、localStorage）采用 `try{…}catch{return false}` 模式，返回 `{ok:true/false}` 而不是抛错，上层 `isNative ? nativePersistSnapshot(payload) : …` 后再以 `setStorageStatus()` 反馈给用户——这是有意的容错策略，避免单副本失败导致整份快照不可读。

**Web ↔ Native 对齐点**
- `BackupValidator.swift` 的注释与 `validateState()` 逐条对应：字段名、版本白名单（0.2~0.6）、报错文案保持一致，旧版备份两端都必须能导入。
- `CONTRACT.md` 定义了跨语言契约：JS 侧 `model.showToast(msg)`、`nav.registerToastHost(UUID)/unregisterToastHost(UUID)/activeToastHostID`、以及 `-tanji-export` / `-tanji-toast` / `-tanji-toast-clear` 启动参数，两侧都必须遵守。

## 4. 约定与约束（描述性观察）

- **错误以文本消息为主**：Swift 的 `BackupError.invalid`、JS 的 `throw new Error('…')` 均以字符串消息承载原因，未见统一的错误码/错误码表结构。
- **I/O 失败不崩溃**：`backupFileSize` 读取失败回退到 0（不抛错）、`FileManager.createDirectory` 用 `try?`、`UNNotificationRequest` 注册用 `try?`、`JSONDecoder` 解析失败回退为默认 `MedalRules.standard`——这类“降级”是刻意实现的鲁棒性。
- **用户可见错误必须告知**：`storage.js` 的 `persistSnapshot` 明确要求“无论 SQLite 写成功与否都先落一份 localStorage 镜像……SQLite 写失败若静默吞掉，用户会以为账目已经存上”，因此失败的副本状态通过 `Store.status` 和 `#storage-status` 元素展示。
- **提示条走集中宿主**：SwiftUI 侧所有 `showToast` 必须通过 `ToastHost` 宿主栈（`toastHost()` / `toastHost(tab:)` + `toastTopAnchor()`），`CONTRACT.md` 将其列为跨语言契约的一部分；测试脚本 `selftest-screenshots.sh` 也会通过 `-tanji-toast` 启动 App 并截图核对玻璃样式。
- **验证入口强制抛错**：`validateState()` 是唯一允许批量 `throw new Error` 的位置，其余业务层应消费其返回值而非自行构造校验逻辑——这一点在 `BackupValidator.swift` 与 `storage.js` 的双实现注释中被强调。