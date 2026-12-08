## 1. 构建系统总览

仓库以 npm scripts 为统一编排入口，同时维护两条 iOS 实现线：
- **Capacitor 混合版** (`ios/App/`): 由 Xcode 工程直接管理 (`App.xcodeproj`)，Web 前端源码经 esbuild 打包到 `www/`。
- **SwiftUI 纯原生版** (`ios/TanjiNative/`): Xcode 工程**不入库**，由 `xcodegen generate --spec ios/TanjiNative/project.yml` 从 `project.yml` 生成；归档、签名、导出 IPA 走独立脚本。

两者通过 `package.json` 中的 npm scripts 暴露一致的命令名（如 `build:ios`, `install:ios:device`, `archive:testflight`），屏蔽了底层 `xcodebuild` / `cap sync` / `xcodegen` 的差异。CI (`.github/workflows/ci.yml`) 将 Web 回归、原生漂移校验、隐私清单合规检查串联起来。

## 2. 关键文件

| 文件 | 职责 |
| --- | --- |
| `package.json` | 全部构建/同步/测试/上传入口脚本定义（esbuild、xcodebuild、cap、script 编排） |
| `.github/workflows/ci.yml` | GitHub Actions：web 回归、原生漂移校验、隐私清单检查、上架资产校验、脚本语法检查 |
| `ios/TanjiNative/project.yml` | 纯原生版 Xcode 工程唯一真源（target、bundleId、部署目标 iOS 17.0、Info.plist 属性） |
| `scripts/archive-testflight.sh` | 纯原生版归档 → xcodebuild archive → codesign → xcodebuild exportArchive 出 IPA |
| `scripts/install-device-ios.sh` | 本机无账号登录时的手工签名 + `devicectl` 安装到真机 |
| `scripts/upload-testflight.sh` | 校验证书/描述文件后 `xcrun altool --upload-app` 上传 App Store Connect |
| `scripts/check-release-assets.cjs` | CI 端跨平台上架资产校验（隐私清单 + 图标 PNG + 脚本清单） |
| `scripts/sync-web-assets.cjs` | main ↔ native 资产同步：纯字节拷贝 + 合并文件漂移拦截 |
| `scripts/check-web-sync.cjs` | 共享业务代码指纹锁 (`web-sync.lock.json`)，防分支漂移 |
| `scripts/build-device.sh` | 混合版真机开发安装（自动签名） |
| `scripts/check-testflight-ready.sh` | 上传前本地就绪检查（隐私清单、图标、证书、profile、Xcode 登录态、ASC 凭据、公网法律页） |
| `www/cap-plugins.js`、`www/app.js` | esbuild 生成的构建产物（被 CI 断言必须等于源码编译结果） |
| `testflight/*.json` | App Store Connect API Key 元信息（密钥不在仓库内） |

## 3. 架构与设计决策

### 3.1 Web 资源只有一处真源
`sync-web-assets.cjs` 把 `main` 仓库的 PWA 代码视作权威来源，分两类处理：
- 纯静态资源（`manifest.webmanifest`、`privacy.html`、`support.html`、`icons/`、`vendor/`）→ 直接从 git blob 拷贝到 `www/`。
- 含原生适配的合并文件（`index.html`、`storage.js`、`sw.js`）→ **不做自动拷贝**，仅检测 `main` 自上次登记以来是否有新改动；有改动则中止并提示人工合并，避免混入 Cap 适配层后出错。

变更基线记录在 `scripts/web-sync.lock.json`，其中每个共享文件的 main 与 native 两侧内容指纹（git blob sha）均被比对。

### 3.2 构建产物受护栏保护
`check-web-sync.cjs` 强制：
- `www/cap-plugins.js` 必须等于 `src/cap-plugins.js` 经 esbuild 编译的结果（iife + minify）。
- `www/app.js` 必须等于 `src/app/main.js` 经 esbuild 编译的结果（esm + 非 minify）。
- 任意一侧修改都必须在 CI 中显式触发 `--update` 重写锁文件，否则校验失败。HG 分支默认使用 `--artifact-only` 模式跳过主分支漂移比较。

### 3.3 两个 target 的构建路径并行存在
- 混合版 (`ios/App/App.xcodeproj`):
  - `npm run build:ios` → `cap sync ios` + `xcodebuild -scheme App -sdk iphonesimulator`
  - `npm run build:ios:device` → `xcodebuild -scheme App -sdk iphoneos`
  - `npm run install:ios:device` → `scripts/build-device.sh`（依赖 `-allowProvisioningUpdates` 自动签名）
- 纯原生版 (`ios/TanjiNative/`):
  - `npm run ios:generate` + `npm run ios:build` → xcodegen + `xcodebuild -scheme TanjiNative`
  - `npm run ios:install` → `scripts/install-device-ios.sh`（手工签名，无需 Xcode 登录账号）
  - `npm run ios:test` / `ios:test:layout` → `xcodebuild test`，指定 iPhone 17 模拟器
  - `npm run archive:testflight` → `scripts/archive-testflight.sh`
  - `npm run upload:testflight` → `scripts/upload-testflight.sh`

### 3.4 版本号的注入方式
`project.yml` 中 `CFBundleShortVersionString` 与 `CFBundleVersion` 写为 `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)` 占位符（注释明确说明不能硬编码字面量，否则脚本传入的版本号不生效）。归档脚本要求：
- `MARKETING_VERSION` 匹配 `^[0-9]+\.[0-9]+\.[0-9]+$`（三段式，默认 `1.0.0`）。
- `BUILD_NUMBER` 匹配 `^[0-9]+(\.[0-9]+){0,2}$`（一至三段整数，默认 Asia/Shanghai 时间戳）。
归档时还做三重回读校验：从归档内的 `.app/Info.plist` 取实际值，分别与传入的 BUNDLE、VERSION、BUILD 对比，任一不符即退出。

### 3.5 隐私清单（PrivacyInfo）是构建流程的第一道关口
归档脚本先于导出 IPA 前断言：
- 归档包含 `PrivacyInfo.xcprivacy`。
- plist 解析后 JSON 中 `NSPrivacyAccessedAPITypes` 必须声明 `NSPrivacyAccessedAPICategoryUserDefaults`（因为二进制引用 `_OBJC_CLASS_$_NSUserDefaults`，未声明会被 ITMS-91053 拒收）。
- `get-task-allow` 必须为 `false`；若为 `true` 说明使用了开发 profile，归档不可用于 TestFlight。
- codesign —deep —strict 验证通过后，再用 `security cms -D` 提取 embedded.mobileprovision 核对 TeamIdentifier 与团队变量一致。
上传脚本 `upload-testflight.sh` 进一步校验 IPA 内 Bundle ID 与期望值相等。

### 3.6 签名模式分叉
- 混合版真机安装：默认 `-allowProvisioningUpdates`，需要 Xcode 已登录开发者账号。
- 纯原生版真机安装：`scripts/install-device-ios.sh` 在无账号场景下手工挑选 Apple Development 身份、匹配覆盖设备且未过期的通配符 profile，写入临时 entitlements plist，用 `codesign --entitlements` 手动签名并通过 `devicectl device install app` 安装。脚本注释强调必须设置 `ENABLE_DEBUG_DYLIB=NO`，否则 Debug 拆出的 `TanjiNative.debug.dylib` 未被签名会导致真机 dyld 启动失败。
- 归档：支持两种签名模式。默认 `CODE_SIGN_STYLE=Automatic`（依赖 Xcode 登录账号）；若传 `PROVISIONING_PROFILE_SPECIFIER` 则切 `CODE_SIGN_STYLE=Manual` 并锁定 `CODE_SIGN_IDENTITY="Apple Distribution"`，用于后台手动创建的 App Store 分发 profile 场景。

### 3.7 沙箱与 Swift 宏
归档和真机安装均需传递 `OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'`。脚本注释解释原因：macOS 27 的 sandbox-exec 不可用，SwiftUI 宏展开需关闭沙箱（与 `install-device-ios.sh` 保持一致，否则归档会失败）。

### 3.8 端到端校验链
```mermaid
flowchart LR
  A[git push] --> B[CI web job]
  B --> C[npm test 单元回归]
  C --> D[tests/browser-smoke.cjs 浏览器冒烟]
  B --> E[CI native job]
  E --> F[npm run build:plugins + git diff www/cap-plugins.js]
  F --> G[漂移校验 check-web-sync]
  G --> H[隐私清单合法性]
  H --> I[上架资产 check-release-assets]
  I --> J[bash -n 脚本语法检查]
```

## 4. 约定与约束（事实性，源自脚本行为与 CI 断言）

1. **`main` 是唯一真源**：`sync-web-assets.cjs` 的注释写明 “main 是唯一真源”，任何 main 侧合并文件改动都必须经人工合入 native 并重新执行同步脚本，否则脚本中止。
2. **Xcode 工程不得手写**：`archive-testflight.sh` 注释写明 “本工程用 xcodegen 生成的 ios/TanjiNative/TanjiNative.xcodeproj”，且注释要求改了 `project.yml` 就别跳 `SKIP_GENERATE`。
3. **Team ID 与环境变量不入库**：`DEVELOPMENT_TEAM`、`BUNDLE_ID`、`MARKETING_VERSION`、`BUILD_NUMBER`、`PROVISIONING_PROFILE_SPECIFIER` 等全部通过环境变量传入（脚本内均有 `exit 1` 空值防护）。
4. **版本号格式强制**：`archive-testflight.sh` 对 MARKETING_VERSION 与 BUILD_NUMBER 执行正则校验，不符合即退出。
5. **归档产物不允许覆盖**：若输出目录已有同名 `.xcarchive`，脚本直接 exit 1，防止误覆盖旧构建。
6. **`ENABLE_DEBUG_DYLIB=NO` 是硬性参数**：两处构建命令（`install-device-ios.sh`、`archive-testflight.sh`）都显式传入该标志，注释指出省略会导致真机 dyld 报错或归档失败。
7. **隐私清单必须声明 UserDefaults**：`archive-testflight.sh` 与 `check-release-assets.cjs` 均以运行时二进制符号 `NSUserDefaults` 为依据，强制要求 plist 声明 `NSPrivacyAccessedAPICategoryUserDefaults` + 原因码 `CA92.1`。
8. **图标必须是 1024×1024 RGB 无 alpha 的 PNG**：`check-release-assets.cjs` 用 Node 直接读取 PNG IHDR 头判定尺寸与 colorType，`check-testflight-ready.sh` 用 `sips` 在同一语义上再判一次。
9. **CI 对 `www/` 构建产物零容忍**：CI 中 `build:plugins` 后立即 `git diff --exit-code www/cap-plugins.js`，结合 `check-web-sync.cjs` 的双产物校验，手改产物或忘重跑构建都会导致 PR 失败。
10. **上传认证二选一且必须齐全**：`upload-testflight.sh` 要求三件套（`ASC_API_KEY` + `ASC_API_ISSUER` + `ASC_PRIVATE_KEY_PATH`）或（`ASC_APPLE_ID` + `ASC_APP_SPECIFIC_PASSWORD`），缺任意一个即 exit 1；上传前还会调用 `npm run testflight:ready` 作为前置检查。
11. **最小部署目标锁定 iOS 17.0**：`project.yml` 的 deploymentTarget 与 settings.base.IPHONEOS_DEPLOYMENT_TARGET 均为 `17.0`，注释说明代价是可以直接使用 iOS 17+ API 而不再写 `@available` 分支（仅 Liquid Glass 一处需 `#available(iOS 26.0, *)`）。
12. **Swift 严格并发设为 minimal**：`SWIFT_STRICT_CONCURRENCY: minimal`。
13. **CI 仅对特定分支触发自带原生任务**：`.github/workflows/ci.yml` 的 `native`、`privacy-native-ios` job 用 `if:` 表达式限定 `native-app` / `tanji-native-hg` / `tanji-native-ios` 分支，PR 阶段也需通过。
14. **覆盖率报告不被产出也不被消费**：CI 与所有脚本均未配置 `gcov` / llvm-cov / lcov 输出，因此本仓库当前构建流程不生成覆盖率数据。

## 5. 尚未发现的内容

仓库不存在 Makefile、Dockerfile、Gradle/CMake/Ninja 等替代构建系统；也没有 CocoaPods / Carthage 或第三方 SDK vendor 目录。依赖管理集中在 `package.json` 的 dependencies/devDependencies 以及 Capacitor 生态（`@capacitor/*`），iOS 原生依赖（如 `@capacitor-community/sqlite` 对应的 C/C++ 部分）由 `npm ci` 与 Xcode 工程间接拉取。