## 依赖管理体系概览

本仓库采用**分层的多包管理器策略**，按技术栈分别管理：

| 层级 | 工具 | 声明文件 | 用途 |
|---|---|---|---|
| Node/构建脚本层 | npm | `package.json` + `package-lock.json` | esbuild、Capacitor CLI、测试运行器、发布脚本等 Node 依赖 |
| Capacitor 运行时层 | npm → SwiftPM（默认） | `capacitor.config.json` + `ios/App/CapApp-SPM/Package.swift` + `Package.resolved` | JS 侧 Capacitor SDK → iOS 侧 SPM 原生库映射 |
| SwiftUI 纯原生层 | xcodegen + SwiftPM | `ios/TanjiNative/project.yml` | 不引入外部 Swift 包，仅含三方 SPM 的 pinning 文件 |

## 关键文件与来源

1. **`package.json`** — 唯一 Node 依赖清单。
   - `dependencies` 固定列出 8 个 Capacitor 运行时：`@capacitor-community/sqlite`、`@capacitor/clipboard`、`@capacitor/core`、`@capacitor/filesystem`、`@capacitor/geolocation`、`@capacitor/ios`、`@capacitor/local-notifications`、`@capacitor/share`（均 `^8.x.x`）。
   - `devDependencies` 为 `@capacitor/cli@^8.6.2` 和 `esbuild@^0.28.2`。
   - 通过 `allowScripts.esbuild@0.28.2: true` 显式允许 esbuild 的 postinstall prebuild 脚本执行。
   - 无私有 registry / `NPM_CONFIG_...` 环境变量声明；安装走官方 registry。

2. **`capacitor.config.json`** — 仅声明 appId (`com.tanji.hg`)、appName 与 `webDir: www`，不参与依赖声明。

3. **`ios/App/CapApp-SPM/Package.swift`** — Capacitor CLI 自动生成并注释 `// DO NOT MODIFY THIS FILE - managed by Capacitor CLI commands`。它把每个 `@capacitor/*` JS 包以 path package 形式挂到 `../../../node_modules/@capacitor/<plugin>`，并将 `capacitor-swift-pm` 设为远程 SPM 包，使用 exact version `8.6.2`。

4. **`ios/App/App.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`** — SwiftPM 的 lockfile，精确固定了 5 个 remoteSourceControl 包的 commit:
   - `capacitor-swift-pm` @ v8.6.2 (revision `b9457...`)
   - `ion-ios-filesystem` @ v2.0.1 (revision `549c1...`)
   - `ion-ios-geolocation` @ v3.0.0 (revision `549c1...`)
   - `sqlcipher.swift` @ v4.20.0 (revision `e7415...`)
   - `zipfoundation` @ v0.9.21 (revision `e7048...`)

5. **`ios/TanjiNative/project.yml`** — xcodegen 定义 pure native target，未列 `externalSwiftPackage`，其第三方库解析由该 workspace 级 `Package.resolved` 提供。

6. **`.github/workflows/ci.yml`** — CI 用 `npm ci --no-audit --no-fund` 严格基于 `package-lock.json` 安装；同时对 `www/cap-plugins.js` 做 `git diff --exit-code` 校验，确保桥插件未被手动编辑或漂移。

## 架构与约定

- **JS 到 iOS 的 SPM 桥是单点生成**：新增 Capacitor plugin 必须经 `cap sync ios` / Capacitor CLI，它同步更新 `CapApp-SPM/Package.swift` 中的 path 依赖条目。禁止直接手改 `Package.swift`。
- **SwiftPM 产物可复现**：`Package.resolved` 同时固定 git revision 与 semantic version，配合 CI 的 checkout 使远端依赖构建确定。
- **Node 版本约束由文档强制**：`docs/native-app-notes.md` 记录 Capacitor 8 要求 Node ≥ 22，CLI 启动时硬校验；且 `@capacitor/cli` 必须与 `core` 同大版本（8.6.2），否则行为不一致——这条是通过笔记约定的，非工程内 type-level 强断言。
- **构建链隔离两条路线**：Web/混合路径统一走 npm 脚本（`build:plugins`、`sync`），iOS 原生路径走 `xcodegen generate` + `xcodebuild`，二者互不引入对方的依赖。

## 约定与约束

- `package.json` 的 `scripts.build:test-harness` 会先调用 esbuild 打包 `tests/harness-entry.mjs` 到 `tests/.harness.bundle.js`，CI 在跑 `npm test` 之前依赖该产物存在（CI job 直接调 `npm test`，因此实际构建顺序需保证 harness 已预建）。
- `allowScripts.esbuild@0.28.2` 表示只有该版本的 prebuild 脚本被授权执行，属于 npm 的 allowScripts 白名单机制。
- CI 中 `npm ci --no-audit --no-fund` 固定依赖安装模式并跳过网络审计，提升离线/安全环境下的稳定性。
- `.gitignore` 中未出现 `node_modules/`（根目录无 `.gitignore` 覆盖说明，但仓库提交物不含 node_modules），安装必须在本机或 CI 中执行；Lockfile 作为版本锚定依据提交回仓库。