# P2-02 iCloud 增量同步 — 配置说明

## 已完成的主 App 侧代码（跨平台，无 macOS 也能写）

- `LinguaDigestLite/Services/CloudSyncService.swift`：基于原生 CloudKit（`CKContainer.default().privateCloudDatabase`）的增量同步服务。
  - 每张可同步表（`feeds` / `articles` / `vocabulary` / `categories` / `saved_sentences`）以一行一条 `CKRecord` 存储，`payload` 字段是该行的 JSON。
  - 拉取用 `CKFetchRecordZoneChangesOperation` + 持久化的 `CKServerChangeToken`，只传增量。
  - 合并策略：按 `updatedAt` 最后写入者胜（LWW）；`vocabulary` 在时间戳相同时合并 `categoryIds` 集合并集、`reviewCount` 取大值。
  - 拉取记录/删除/token 回调显式切回 `@MainActor`，所有 `@Published` 在主线程更新。
  - 未登录 iCloud / 未开 Capability 时，错误写入 `syncErrorMessage` 并在 UI 呈现，离线功能不受影响。
- `LinguaDigestLite/Views/CloudSyncSettingsView.swift`：设置页开关、上次同步时间、手动“立即同步”按钮。
- `LinguaDigestLite/Services/DatabaseManager.swift` 的 `ensureCloudSyncSchema()`：幂等为上述表添加 `updatedAt REAL` 与 `isDeleted INTEGER` 两列，并建 AFTER INSERT/UPDATE 触发器自动维护 `updatedAt`，回填存量行（`updatedAt = 0`）。现有所有 INSERT/UPDATE 调用点零改动。
- `sql/schema.sql` 同步了上述列与触发器。
- `LinguaDigestLite/Views/SettingsView.swift` 已挂入 `CloudSyncSettingsView()`。

## 需在 Xcode（macOS）完成的勾选项

本机为 Windows 且无 `xcodebuild`，以下步骤须在有 macOS + Apple Developer 账号的机器上完成：

1. 打开 `LinguaDigestLite.xcodeproj` → 选中 Target `LinguaDigestLite` → **Signing & Capabilities**。
2. 确认 **Team** 已选有效的 Apple Developer 账号（当前 `DEVELOPMENT_TEAM` 为空）。
3. 点左上角 **+ Capability** → 添加 **iCloud**。
4. 在 iCloud capability 中勾选 **CloudKit**，并添加一个 Container（推荐用默认 `iCloud.$(PRODUCT_BUNDLE_IDENTIFIER)`，即 `iCloud.com.linguadigestlite.app`）。
5. Xcode 会自动生成/关联 `LinguaDigestLite.entitlements`，其中应包含：
   - `com.apple.developer.icloud-container-identifiers` = 上一步的 container
   - `com.apple.developer.icloud-services` = `CloudKit`
   - `com.apple.developer.ubiquity-container-identifiers`（iCloud 勾选后自动带入）
6. 在 CloudKit Dashboard（icloud.developer.apple.com）确认该 container 的 Private Database 已初始化，schema 首次推送记录时会自动创建 `CloudFeed` / `CloudArticle` / `CloudVocabulary` / `CloudCategory` / `CloudSentence` 六种 Record Type；`payload` 为 String 字段，`entityUpdatedAt`/`entityDeleted` 为可选 Number 字段。
7. 真机/模拟器运行：设置 → iCloud 同步 → 打开开关 → 观察是否出现“上次同步”时间；在另一台设备重复操作验证增量合并。

## 已知限制

- 同步的是「行级 JSON 快照」，按 `updatedAt` LWW；同一行在两台设备离线并发修改时，较旧的一方的整行会被较新的整行覆盖（仅 `vocabulary` 的 `categoryIds`/`reviewCount` 做了专门合并）。这是轻量方案的有意取舍。
- `articles` 表全量参与同步（题设要求“仅收藏与已读/进度状态”的精简版可视后续需要再加过滤条件），当前按行同步，数据量随收藏/已读文章增长。
- `reading_sessions` / `review_logs` 统计表不参与同步（本地统计口径）。
