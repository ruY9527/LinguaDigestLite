# LinguaDigestLite GitHub Actions iOS 自动编译与 CI 规划

- **创建日期**：2026-11-29
- **目标项目**：`LinguaDigestLite`（纯原生 iOS / SwiftUI + UIKit 应用）
- **核心目标**：建立类似前后端项目的自动化构建流水线（CI），在每次代码提交（`push`）或合并请求（`pull_request`）后自动触发 GitHub Actions 在 macOS + Xcode 环境下执行编译验证，确保代码语法、类型检查、资源引用与 `project.pbxproj` 工程配置始终可编译通过。

---

## 1. 当前项目工程现状核查

在设计 CI 之前，已对仓库现有配置进行了核查，关键事实如下（实施时必须严格对齐，避免路径或标识符错误）：

| 检查项 | 当前状态 | 对 CI 配置的影响 |
| --- | --- | --- |
| 默认分支 | `main`（`.git/HEAD` 指向 `refs/heads/main`） | workflow 默认监听 `main` 分支 |
| Xcode 工程文件 | `LinguaDigestLite.xcodeproj/project.pbxproj` | 无 `.xcworkspace`，使用 `-project` 参数 |
| 主 Target 名称 | `LinguaDigestLite` | `PBXNativeTarget` ID 为 `A6000001`，产物为 `LinguaDigestLite.app` |
| 最低部署版本 | `IPHONEOS_DEPLOYMENT_TARGET = 16.0` | iOS 17.4+ 原生翻译已通过条件编译降级 |
| Swift 版本 | `SWIFT_VERSION = 5.0`（兼容 Swift 5.9+） | 使用 macOS runner 自带 Xcode 即可 |
| 第三方依赖 | 无（无 CocoaPods / Carthage / 远程 SwiftPM） | 无需依赖安装缓存步骤，构建极快（约 1–3 分钟） |
| 签名配置 | `CODE_SIGN_STYLE = Automatic`，`DEVELOPMENT_TEAM = ""` | CI 必须显式传入 `CODE_SIGNING_ALLOWED=NO` 跳过签名 |
| 共享 Scheme | **当前缺失**（`LinguaDigestLite.xcodeproj/` 下无 `xcshareddata/`） | 需新增共享 `.xcscheme`（或在 `xcodebuild` 中使用 `-target`） |
| `.gitignore` 规则 | 已包含 `!*.xcodeproj/xcshareddata/`（第 165 行） | 共享 Scheme 可直接被 Git 追踪，无需修改 `.gitignore` |
| 离线词典资源 | `LinguaDigestLite/Resources/ecdict.db`（约 82 MB，未使用 Git LFS） | 直接随 `actions/checkout@v4` 拉取，当前无需 `lfs: true` |
| 国际化文件 | `en.lproj` / `zh-Hans.lproj` 下的 `Localizable.strings` 与 `InfoPlist.strings` | 可在编译前用 `plutil -lint` 做快速语法校验 |
| 本地化/Info.plist | `LinguaDigestLite/Info.plist` + `GENERATE_INFOPLIST_FILE = YES` | 可顺手校验 `Info.plist` XML 合法性 |

---

## 2. CI 流水线总体设计

### 2.1 交付物清单

本次规划包含以下 2 个核心交付物 + 1 个可选文档更新：

1. **共享 Xcode Scheme（推荐创建）**
   - 路径：`LinguaDigestLite.xcodeproj/xcshareddata/xcschemes/LinguaDigestLite.xcscheme`
   - 作用：统一本地 Xcode 与 CI 的构建入口，支持标准的 `-scheme LinguaDigestLite` 调用，也为后续接入单元测试（`xcodebuild test`）和归档（`xcodebuild archive`）打好基础。
2. **GitHub Actions 主编译工作流（核心必选）**
   - 路径：`.github/workflows/ios-build.yml`
   - 作用：在 `push`、`pull_request` 和手动触发（`workflow_dispatch`）时自动执行预检与 Xcode 编译验证。
3. **可选：在 `README.md` 中添加 CI 状态徽章（Badge）**
   - 在 `README.md` 顶部补充编译状态徽章占位（或根据仓库 remote URL 填入实际地址），直观展示主分支编译是否通过。

---

## 3. 详细实施方案

### 步骤一：创建共享 Scheme 文件

创建目录 `LinguaDigestLite.xcodeproj/xcshareddata/xcschemes/`，并在其中新建 `LinguaDigestLite.xcscheme`。

**关键字段约束**（必须与 `LinguaDigestLite.xcodeproj/project.pbxproj` 保持一致）：
- `BlueprintIdentifier`：`A6000001`（对应 `PBXNativeTarget` `LinguaDigestLite`）
- `BuildableName`：`LinguaDigestLite.app`
- `BlueprintName`：`LinguaDigestLite`
- `ReferencedContainer`：`container:LinguaDigestLite.xcodeproj`

标准 XML 内容如下：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "A6000001"
               BuildableName = "LinguaDigestLite.app"
               BlueprintName = "LinguaDigestLite"
               ReferencedContainer = "container:LinguaDigestLite.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "A6000001"
            BuildableName = "LinguaDigestLite.app"
            BlueprintName = "LinguaDigestLite"
            ReferencedContainer = "container:LinguaDigestLite.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "A6000001"
            BuildableName = "LinguaDigestLite.app"
            BlueprintName = "LinguaDigestLite"
            ReferencedContainer = "container:LinguaDigestLite.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
```

---

### 步骤二：创建 GitHub Actions 编译工作流

在仓库根目录创建 `.github/workflows/ios-build.yml`。

#### 2.1 触发策略设计
- **`push`**：监听 `main` 分支（如需所有分支都触发，可改为 `branches: ['**']`），并配置 `paths` 过滤：
  - `LinguaDigestLite/**`
  - `LinguaDigestLite.xcodeproj/**`
  - `.github/workflows/ios-build.yml`
  - 这样修改 `plan/**`、`README.md`、`sql/**` 等非代码文件时不会触发构建，节省 macOS Runner 额度。
- **`pull_request`**：监听合入 `main` 分支的 PR，同样带 `paths` 过滤。
- **`workflow_dispatch`**：支持在 GitHub Actions 页面随时手动触发，并支持选择构建模式：
  - `configuration`：`Debug`（默认）或 `Release`
  - `export_unsigned_ipa`：`false`（默认）或 `true`（按需打包未签名 `.ipa` 并上传为 Artifact，方便侧载验证）

#### 2.2 并发与超时保护
- **`concurrency`**：按 `${{ github.workflow }}-${{ github.ref }}` 分组，设置 `cancel-in-progress: true`，连续推送多次 commit 时自动取消旧的排队/运行任务。
- **`timeout-minutes: 20`**：防止异常卡死消耗大量 macOS 分钟数。

#### 2.3 执行步骤设计
1. **Checkout 代码**：`actions/checkout@v4`（`fetch-depth: 1` 浅克隆加快速度）。
2. **打印环境信息**：输出当前 macOS 版本、Xcode 版本、Swift 版本以及可用 SDK 列表，方便排查 Xcode 版本差异导致的编译问题。
3. **快速静态预检（Lint）**：
   - 使用 `plutil -lint` 校验 `LinguaDigestLite/Info.plist` 和所有 `.strings` 文件（`en.lproj`、`zh-Hans.lproj`），秒级发现少分号、括号不匹配等低级语法错误。
   - 校验 `LinguaDigestLite/Resources/ecdict.db` 存在。
4. **核心编译（iOS Simulator）**：
   - 使用 `xcodebuild build` 针对 `generic/platform=iOS Simulator` 编译，传入 `CODE_SIGNING_ALLOWED=NO`，验证全部 Swift 源码编译、资源拷贝与链接。
   - 使用 `set -o pipefail` 配合日志落盘（如 `build.log`），若失败则自动将最后报错上下文输出，并将完整日志作为 Artifact 上传以便下载排查。
5. **可选：手动打包未签名 `.ipa`（仅当 `workflow_dispatch` 勾选 `export_unsigned_ipa: true` 时执行）**：
   - 使用 `-sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO` 构建 `.app`，再将 `.app` 打包为 `Payload/LinguaDigestLite.app` -> `LinguaDigestLite-unsigned.ipa`，通过 `actions/upload-artifact@v4` 上传（保留 7 天）。

#### 2.4 完整 YAML 模板

```yaml
name: iOS Build Check

on:
  push:
    branches:
      - main
    paths:
      - 'LinguaDigestLite/**'
      - 'LinguaDigestLite.xcodeproj/**'
      - '.github/workflows/ios-build.yml'
  pull_request:
    branches:
      - main
    paths:
      - 'LinguaDigestLite/**'
      - 'LinguaDigestLite.xcodeproj/**'
      - '.github/workflows/ios-build.yml'
  workflow_dispatch:
    inputs:
      configuration:
        description: 'Build configuration'
        required: true
        default: 'Debug'
        type: choice
        options:
          - Debug
          - Release
      export_unsigned_ipa:
        description: 'Also build and upload unsigned .ipa artifact (for sideloading)'
        required: false
        default: false
        type: boolean

concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true

jobs:
  build:
    name: Build iOS App
    runs-on: macos-15
    timeout-minutes: 20

    steps:
      - name: Checkout repository
        uses: actions/checkout@v4
        with:
          fetch-depth: 1

      - name: Show Xcode and Swift environment
        run: |
          sw_vers
          xcodebuild -version
          swift --version
          xcodebuild -list -project LinguaDigestLite.xcodeproj

      - name: Lint plist and localization strings
        run: |
          plutil -lint LinguaDigestLite/Info.plist
          find LinguaDigestLite/Resources -name "*.strings" -print0 | xargs -0 -n 1 plutil -lint
          test -f LinguaDigestLite/Resources/ecdict.db

      - name: Build for iOS Simulator
        env:
          BUILD_CONFIG: ${{ inputs.configuration || 'Debug' }}
        run: |
          set -o pipefail
          mkdir -p build
          xcodebuild build \
            -project LinguaDigestLite.xcodeproj \
            -scheme LinguaDigestLite \
            -configuration "$BUILD_CONFIG" \
            -sdk iphonesimulator \
            -destination 'generic/platform=iOS Simulator' \
            -derivedDataPath build/DerivedData \
            CODE_SIGNING_ALLOWED=NO \
            2>&1 | tee build/simulator-build.log

      - name: Build unsigned IPA (optional)
        if: ${{ github.event_name == 'workflow_dispatch' && inputs.export_unsigned_ipa }}
        env:
          BUILD_CONFIG: ${{ inputs.configuration || 'Release' }}
        run: |
          set -o pipefail
          mkdir -p build
          xcodebuild build \
            -project LinguaDigestLite.xcodeproj \
            -scheme LinguaDigestLite \
            -configuration "$BUILD_CONFIG" \
            -sdk iphoneos \
            -destination 'generic/platform=iOS' \
            -derivedDataPath build/DerivedDataDevice \
            CODE_SIGNING_ALLOWED=NO \
            CODE_SIGNING_REQUIRED=NO \
            CODE_SIGN_IDENTITY="" \
            2>&1 | tee build/device-build.log

          APP_PATH="build/DerivedDataDevice/Build/Products/${BUILD_CONFIG}-iphoneos/LinguaDigestLite.app"
          test -d "$APP_PATH"
          mkdir -p build/ipa/Payload
          cp -R "$APP_PATH" build/ipa/Payload/
          (cd build/ipa && zip -r -y ../LinguaDigestLite-unsigned.ipa Payload)

      - name: Upload unsigned IPA artifact
        if: ${{ github.event_name == 'workflow_dispatch' && inputs.export_unsigned_ipa }}
        uses: actions/upload-artifact@v4
        with:
          name: LinguaDigestLite-unsigned-ipa
          path: build/LinguaDigestLite-unsigned.ipa
          retention-days: 7

      - name: Upload build logs on failure
        if: failure()
        uses: actions/upload-artifact@v4
        with:
          name: xcodebuild-logs
          path: build/*.log
          retention-days: 7
```

---

### 步骤三：本地静态自检（提交前必须完成）

在没有 Mac 的环境下，执行完文件创建后应做以下本地静态检查：

1. **YAML 语法校验**：检查 `.github/workflows/ios-build.yml` 缩进、表达式 `${{ ... }}`、引号是否合法（可用 Python `yaml.safe_load` 或 Node/正则校验）。
2. **XML 合法性校验**：检查 `LinguaDigestLite.xcodeproj/xcshareddata/xcschemes/LinguaDigestLite.xcscheme` 为合法 XML，且 `BlueprintIdentifier` 与 `project.pbxproj` 中的 `PBXNativeTarget` ID (`A6000001`) 完全一致。
3. **Git 追踪校验**：确认新创建的 `.github/workflows/ios-build.yml` 与 `LinguaDigestLite.xcodeproj/xcshareddata/xcschemes/LinguaDigestLite.xcscheme` 均未被 `.gitignore` 忽略。
4. **不误改业务代码**：确认本次变更仅涉及 CI 与共享 Scheme 配置（及可选 README 徽章），不修改任何 `.swift` 业务逻辑或 `project.pbxproj`。

---

## 4. 推送后的线上验收标准

推送至 GitHub `main` 分支后，在仓库的 **Actions** 标签页确认：

1. 自动触发了名为 **iOS Build Check** 的工作流（若本次仅提交 `.github/workflows/ios-build.yml` 与 `.xcscheme`，由于 `paths` 包含这两类路径，会自动触发）。
2. `Show Xcode and Swift environment` 步骤能正常识别 `Schemes: LinguaDigestLite`。
3. `Lint plist and localization strings` 步骤全部返回 `OK`。
4. `Build for iOS Simulator` 步骤最终以 `** BUILD SUCCEEDED **` 绿勾结束。
5. （可选）在 Actions 页面点击 **Run workflow**，勾选 `export_unsigned_ipa: true`，验证能成功产出 `LinguaDigestLite-unsigned-ipa` Artifact。

---

## 5. 成本控制与后续演进建议

### 5.1 GitHub Actions 额度说明
- **公开仓库（Public）**：macOS Runner **完全免费**。
- **私有仓库（Private）**：Free 账号每月包含 2,000 分钟免费额度，但 **macOS Runner 按 10 倍计费**（相当于每月约 200 分钟实际运行时间）。当前方案已通过 `paths` 过滤、`concurrency` 取消旧任务和 `timeout-minutes: 20` 最大化控制消耗。

### 5.2 后续演进方向（Phase 2）
- **分支保护（Branch Protection）**：在 GitHub 仓库 `Settings -> Branches` 中为 `main` 分支开启 `Require status checks to pass before merging`，勾选 `Build iOS App`，强制所有 PR 必须编译通过才能合并。
- **接入单元测试**：待项目新增 `LinguaDigestLiteTests` Target 后，可在同一 workflow 中追加 `xcodebuild test` 步骤，自动回归核心算法（如 SM-2 间隔重复、RSS/Atom 解析、词典查询）。
- **代码规范检查（SwiftLint）**：可按需新增 SwiftLint 检查步骤。
- **若未来将 `ecdict.db` 迁入 Git LFS**：需在 `actions/checkout@v4` 下补充 `lfs: true`。
