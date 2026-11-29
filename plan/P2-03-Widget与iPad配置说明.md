# P2-03 Widget 与 iPad 适配 — 配置说明

## 已完成（主 App Target，纯代码）

- **键盘快捷键**（`LinguaDigestLite/Views/ReviewView.swift`）
  - 空格：翻开/显示答案
  - 数字键 `1`–`6`：对应 SM-2 评分 `0`–`5`（显示答案后可用）
  - 右方向键：跳过当前词
  - 依赖 SwiftUI `.keyboardShortcut`，iPad 外接键盘 / Mac（Designed for iPad）可用。
- **iPad 双栏**（`LinguaDigestLite/Views/IPadArticleSplitView.swift` + `LinguaDigestLiteApp.swift`）
  - `horizontalSizeClass == .regular` 时用 `NavigationSplitView`（左文章列表 + 右阅读器），阅读器不再以全屏 sheet 覆盖。
  - iPhone 仍走原 `ArticleListView` 的 sheet 阅读器，行为不变。
- **Widget 数据桥接**（`LinguaDigestLite/Services/WidgetSnapshotService.swift`）
  - 生词/复习/收藏句变化与冷启动时，把「今日待复习数 + 随机 5 词 + 最新 3 金句」写入 App Group 共享容器 `group.com.linguadigestlite.widget`，并调用 `WidgetCenter.shared.reloadAllTimelines()`。
  - 未配置 App Group 时 `refresh()` 静默返回 false，不影响主 App。
- **Widget Deep Link**（`LinguaDigestLiteApp.swift`）
  - `linguadigest://review` → 切到生词页并自动开始复习。
  - `linguadigest://import?url=...` → 抓取网页文章并打开阅读器。

## 需在 Xcode（macOS）手动完成

> 本机为 Windows，无 Xcode / 无法编译运行，以下勾选项必须在 macOS + Xcode 中操作。

### 1. App Group（主 App Target）

1. 打开 Target → **Signing & Capabilities** → `+ Capability` → **App Groups**。
2. 勾选/新建容器：`group.com.linguadigestlite.widget`（必须与 `WidgetSnapshotService.appGroupIdentifier` 一致）。
3. 确认 `LinguaDigestLite.entitlements` 中 `com.apple.security.application-groups` 含该值。

### 2. 新建 Widget Extension Target

1. **File → New → Target → Widget Extension**，命名 `LinguaDigestWidget`，取消勾选 "Include Configuration Intent"（用静态配置即可）。
2. 为新 Target 同样开启 **App Groups**，勾选同一个 `group.com.linguadigestlite.widget`。
3. 在 Widget 代码中用与 `WidgetSnapshot` 相同的 `Codable` 结构读取共享容器里的 `widget-snapshot.json`（`FileManager.containerURL(forSecurityApplicationGroupIdentifier:)` → `appendingPathComponent("widget-snapshot.json")`）。

### 3. 两种小组件

| 组件 | 支持尺寸 | 数据来源 | 点击行为 |
|------|----------|----------|----------|
| 今日复习卡 | Small / Medium | `reviewCount` + `words[0..<5]` | `linguadigest://review` |
| 每日外刊金句 | Medium / AccessoryRectangular | `quotes[0..<3]`（`text` / `translation` / `articleTitle`） | `linguadigest://import?url=<文章URL>` 或扩展里用 `widget.url` 直达文章 |

- `WidgetSnapshot` 字段：`reviewCount: Int`、`words: [String]`、`quotes: [{id,text,translation,articleTitle,articleId}]`、`updatedAt: Date`（`secondsSince1970`）。
- 建议在 Widget 里对 `articleId` 生成 `linguadigest://article?id=<uuid>` 并在主 App `handleIncomingURL` 增加对应分支，即可直达具体文章。

### 4. iPad / Mac

- iPad 分栏为纯 SwiftUI 行为，无需额外 capability。
- 若要在 Apple Silicon Mac 上运行 iPad App，勾选 Target → **General → Deployment Info → Designed for iPad**。

## 已知限制

- 键盘快捷键在真机（无外接键盘）上不显示，属正常。
- Widget 快照为按需刷新（生词/复习/收藏句变化 + 冷启动），非后台定时；如需每日固定刷新，可在 Widget 配置 `WidgetTimeline` 的 `after` 日期。
- App Group 容器路径必须以 `group.` 开头；若改了标识符，需同步修改 `WidgetSnapshotService.appGroupIdentifier` 与两个 Target 的 entitlements。
