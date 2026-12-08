## 概览

本仓库采用**多层配置文件组合**的配置方案，没有统一的运行时配置框架。不同层次的职责清晰分离：

- **应用元数据与平台接入层**：`capacitor.config.json`（Capacitor CLI），`package.json`（npm scripts / 依赖声明）
- **iOS 构建层**：`ios/TanjiNative/project.yml`（xcodegen 工程定义，含 target 级 Info.plist 注入）、`ios/debug.xcconfig`（构建开关）
- **PWA 清单层**：`www/manifest.webmanifest`
- **发布与 ASC 状态层**：`testflight/app-store-connect.json`（ASC API 快照 + 会话进度记录）
- **双分支同步一致性层**：`scripts/web-sync.lock.json`（main/native 两侧共享文件指纹）

运行期不读取环境变量或远端配置；能力探测通过 Capacitor plugins 的 `isPluginAvailable()` 在 JS 层判断。

---

## 关键配置文件

| 文件 | 作用 | 消费者 |
|------|------|--------|
| `capacitor.config.json` | appId=`com.tanji.hg`、appName=`探记 HG`、webDir=`www` | Capacitor CLI (`cap sync ios`) |
| `package.json` | npm scripts（`sync`、`build:app`、`ios:generate` 等）+ Capacitor 8 系列插件依赖 | npm 脚本、esbuild、CI |
| `ios/TanjiNative/project.yml` | xcodegen 定义 target、deploymentTarget=17.0、Info.plist 属性注入 | `xcodegen generate --spec ...` |
| `ios/debug.xcconfig` | 仅一个 `CAPACITOR_DEBUG = true` | Xcode 编译期宏 |
| `www/manifest.webmanifest` | PWA name/description/lang/display/icon 集 | Safari PWA / iOS「添加到主屏幕」 |
| `scripts/web-sync.lock.json` | `$schema=tanji-web-sync-lock/v1`，记录 mainRef/mainCommit/files.*.main/native 指纹 | `scripts/check-web-sync.cjs` |
| `testflight/app-store-connect.json` | currentProgress / app / developerAccount / release / testFlight / appPrivacy 完整快照 | `scripts/asc-api.mjs`、`scripts/add-internal-tester.mjs` |

---

## 架构与约定

### 1. Capacitor 混合版启动链路
`capacitor.config.json` 把 webDir 指向 `www`，`www/app.js` 是 `src/app/main.js` 经 esbuild ESM 打包产物，由 `package.json` 中 `build:app` 与 `sync` 统一生成。`package.json` 的 `scripts` 同时编排两条路线：
- Web 侧：`npm run serve` → python3 HTTP 服务器；`npm run build:plugins` + `npm run build:app` → www 产物
- iOS 侧：`npm run sync`（先 build 插件与应用，再 `cap sync ios`）→ `xcodebuild -project ios/App/App.xcodeproj`

### 2. SwiftUI 纯原生版配置来源
`ios/TanjiNative/project.yml` 在 `settings.base` 集中声明 `SWIFT_VERSION: 5.0`、`SWIFT_STRICT_CONCURRENCY: minimal`、`IPHONEOS_DEPLOYMENT_TARGET: "17.0"`、`CODE_SIGN_STYLE: Automatic`、`ENABLE_USER_SCRIPT_SANDBOXING: YES`。每个 target 可单独覆写 `PRODUCT_BUNDLE_IDENTIFIER`。

版本字段使用 `${MARKETING_VERSION}` / `${CURRENT_PROJECT_VERSION}` 变量引用，注释明确说明：**写死字面量会导致 `scripts/archive-testflight.sh` 传入的版本号不生效**。这是强制约束，而非建议。同文件中还注入 `CFBundleDisplayName`、`UILaunchScreen`、`NSFaceIDUsageDescription`、`NSPhotoLibraryUsageDescription`、`UIFileSharingEnabled`、`LSSupportsOpeningDocumentsInPlace`、`UIApplicationSupportsIndirectInputEvents` 等 Info.plist 属性，并显式只列出 `UIInterfaceOrientationPortrait` 方向。

最低部署目标为 iOS 17.0（iPhone 15 Pro 首发系统），因此可以安全使用 iOS 17+ API（`onChange(of:initial:)` 双参版、`scrollClipDisabled`、Chart plotFrame），不再需要 `@available` 双轨分支；注释特别指出 Liquid Glass 仅在 iOS 26 可用，需 `#available(iOS 26.0, *)` 回退到模糊材质——这是对异常路径的显式记录。

### 3. 构建开关与环境标记
`ios/debug.xcconfig` 仅一行 `CAPACITOR_DEBUG = true`，被 Xcode scheme 引用后作为编译器标志传递（`OTHER_SWIFT_FLAGS` 已在 CI 的 `xcodebuild` 调用中追加）。这是一个**二元开关**，用于在 debug 和 release 之间切换行为，而不是键值配置表。

### 4. PWA 清单与静态资源
`www/manifest.webmanifest` 声明 `name`、`short_name`、`description`、`lang: zh-CN`、`start_url: ./`、`scope: ./`、`display: standalone`、`orientation: portrait`、背景色与主题色，以及 192/512 图标（其中 512 同时带 `maskable` purpose）。

### 5. Main/Native 双分支一致性锁
`scripts/web-sync.lock.json` 是一个**漂移检测锁**，不是运行时配置。其 schema 为 `tanji-web-sync-lock/v1`，顶层保存 `mainRef`（默认 `main`）、`mainCommit`、`updatedAt` 与 `files.*` 条目，每条条目含 `main`、`native`、`nativePath`、`note` 四个字段，指纹为 git blob sha。

`scripts/check-web-sync.cjs` 解析出三类断言：
- main 侧变了、native 没变 → **漏同步**，CI 必须失败
- native 侧变更 → **未登记的私自改动**，CI 必须失败
- 两侧都变了 → 已同步但锁文件未更新，**CI 必须失败** 

只有显式执行 `npm run check:update`（等价于 `node scripts/check-web-sync.cjs --update`）才会重写锁文件放行。CI 的 detached HEAD 使用 `--artifact-only` 仅校验构建产物，不参与这套漂移锁。

同时该脚本校验两对构建产物：
- `src/cap-plugins.js` → `www/cap-plugins.js`（iife + minify）
- `src/app/main.js` → `www/app.js`（esm，不 minify）

任何一侧源码改动若未重新构建，都会触发失败。CLI 参数支持 `--update`、`--artifact-only`、`--main-ref <ref>`。

### 6. TestFlight 与 ASC 工作区配置
`testflight/app-store-connect.json` 是唯一保存 App Store Connect API 返回值的本地记录，结构包含 `currentProgress.sessionState/sessionNote/lastCommit/verificationNote/nextSessionStartingPoint/milestones/remainingBlockers`、`app.bundleId/sku/platform/category/ageRating`、`developerAccount.teamId`、`release.marketingVersion/buildNumberFormat`、`appPrivacy.dataCollection/tracking`、`testFlight.groupName/testerType/groupId` 等。它被 `scripts/asc-api.mjs`、`scripts/add-internal-tester.mjs`、`scripts/check-testflight-ready.sh`、`scripts/upload-testflight.sh` 消费。

脚本通过 shell 环境变量加载凭证：`source ~/.config/tanji/asc.env`（`.env` 后缀命名约定，由用户在本机维护，不入库）。相关文档见 `docs/testflight-release-runbook.md` 与 `docs/git-push-guide.md`。

---

## 已观察到的约定与约束

1. **所有 npm 脚本入口集中在 `package.json` 的 `scripts` 段**，`node` / `xcodebuild` / `bash` / `python3` 均通过 npm 脚本统一调用，禁止绕过 `npm run *` 直接操作中间产物。
2. **`www/` 是构建产物目录**，`src/` 才是源代码唯一真源。`check-web-sync.cjs` 通过指纹与重建对比双重校验，手改 `www/app.js` 会立即失败。
3. **Info.plist 版本号必须引用 `${MARKETING_VERSION}` / `${CURRENT_PROJECT_VERSION}` 变量**，由 `archive-testflight.sh` 命令行覆盖；硬编码会被视为失败。出处：`ios/TanjiNative/project.yml` target 内注释。
4. **主 / Native 两套 `index.html`、`storage.js`、`sw.js`、`manifest.webmanifest`、`privacy.html`、`support.html`、`icons`、`vendor` 视为同一份业务逻辑的两份拷贝**，任何一侧改动都必须同步并更新 `scripts/web-sync.lock.json`，否则 CI 失败。出处：`scripts/check-web-sync.cjs` 头部注释与 SHA 比较逻辑。
5. **App Bundle ID 使用 `com.ord.tanji.app`**（xcodegen `bundleIdPrefix` 加 target override），Capacitor 壳则用 `com.tanji.hg`（`capacitor.config.json`），两者在不同产品线上隔离。
6. **最低部署目标锁定 iOS 17.0**，由此换取直接使用 iOS 17+ API 的能力（不再需要 `@available` 双路分支）。iOS 26 以上的 Liquid Glass 是唯一例外，需 `#available(iOS 26.0, *)` 分支。出处：`ios/TanjiNative/project.yml` 顶部注释。
7. **测试员邀请有效期必须在脚本中二次校验**（`scripts/add-internal-tester.mjs` 从 `testerInvitation.expiresAt` 换算北京时间并比对），过期需重发。出处：`testflight/app-store-connect.json` 中的 tester 对象字段及 asc-api 注释。
8. **App Store Connect API 凭据位于 `~/.config/tanji/asc.env`**，以 `.env` 风格的环境变量形式由用户手工导入后再调用各脚本，该文件不在仓库中。

---

## 适用性结论

本仓库不存在传统意义上的「运行时配置中心」（无 .env 管理库、无 FeatureFlag 服务、无后端下发开关）。它通过 **Capacitor CLI 配置 + xcodegen 工程 DSL + JSON 锁文件 + 单行 xcconfig 构建开关 + shell env 凭据** 的组合方式组织全部环境相关的配置信息。因此本类别 **适用**，属于 medium 置信度：配置散落在多个互不关联的文件类型中，但每一层的职责与消费者清晰、有明确的守护脚本校验约束。