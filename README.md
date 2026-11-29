# LinguaDigestLite

[![iOS Build Check](https://github.com/ruY9527/LinguaDigestLite/actions/workflows/ios-build.yml/badge.svg)](https://github.com/ruY9527/LinguaDigestLite/actions/workflows/ios-build.yml)

<p align="center">
  <img src="LinguaDigestLite/Resources/Assets.xcassets/AppIcon.appiconset/icon.png" alt="LinguaDigestLite Logo" width="120">
</p>

<p align="center">
  <strong>一款纯本地、原生沉浸式外刊阅读器 iOS 应用</strong>
</p>

<p align="center">
  <a href="#功能特性">功能特性</a> •
  <a href="#技术架构">技术架构</a> •
  <a href="#快速开始">快速开始</a> •
  <a href="#隐私说明">隐私说明</a>
</p>

---

## 功能特性

### 📰 RSS内容聚合
- **内置30+优质英语外刊RSS源**：BBC、The Guardian、NPR、MIT Technology Review、Nature、Scientific American、Harvard Business Review、The Economist 等
- **自定义订阅源**：支持用户手动添加RSS链接，或通过分享扩展导入
- **智能管理**：启用/禁用订阅源（明确的开关控件，避免误触），设置更新频率
- **Atom 支持**：同时解析 RSS 2.0 与 Atom 订阅，支持命名空间与自动字符集识别（UTF-8 / ISO-8859-1 / Windows-1252）
- **强制刷新**：下拉或点击刷新按钮即时拉取活跃订阅源，刷新日志按日期倒序查看
- **备注功能**：为订阅源添加自定义备注，方便管理

### 📖 沉浸式阅读体验
- **纯净排版**：简洁优雅的阅读界面，专注于内容本身
- **个性化设置**：
  - 字体大小调节（12-24pt）
  - 行间距调节（1.0-2.0倍）
  - 段间距与页边距调节
  - 音标显示开关
- **主题切换**：日间、夜间、护眼、绿色四种主题（含语义化背景/文字/卡片/描边配色，实时生效）
- **发音人选择**：可记忆并持久化偏好的系统语音（美式/英式/澳式/爱尔兰/南非），支持后台朗读
- **选区保留**：双击查词与长按选区不会因设置变更而丢失
- **离线阅读**：文章缓存到本地，无网络也能阅读

### 🔍 即时查词
- **系统词典集成**：双击单词即可调用 iOS 系统词典查词（可点击查看详细释义）
- **浮动释义卡片**：不打断阅读流程，快速查看音标、释义、原文上下文；离线词典无释义时仍可发音、查系统词典、加入生词本
- **智能分词**：正确处理连字符（well-known）与智能引号，按双击位置精确定位上下文
- **生词本添加**：一键添加到生词本，自动保存音标与原文上下文

### 📚 生词本与学习
- **多分类支持**：生词可同时属于多个分类，方便从不同维度组织生词
- **分类管理**：
  - 7个默认分类：全部、科技、政治、经济、文化、日常、写作
  - 支持创建自定义分类文件夹
  - 10种颜色、20种图标可选
- **间隔重复算法（SRS）**：基于标准 SM-2 算法智能安排复习；答错后间隔归零并重新走 1→6→6×EF 的复习序列
- **掌握度追踪**：5级掌握程度（未学习 → 精通），随复习表现动态升降
- **复习会话隔离**：复习期间列表变化不打断当前会话，支持跳过与平滑翻卡
- **复习提醒**：本地通知提醒复习到期词汇，点击通知直达生词本并自动进入复习；旧请求丢失时冷启动自动恢复
- **分类管理**：分类可编辑；生词可批量移动到多个分类
- **上下文记忆**：保存原文句子，加深记忆

### 🔤 本地离线词典
- **ECDICT集成**：内置英文词典，支持离线查词
- **多义词分组**：按词性分组展示释义，清晰明了
- **英文释义**：提供英文解释，助力沉浸式学习

### 🌐 翻译与理解
- **iOS 17.4+ 原生翻译**：长按选中句子，调用系统原生翻译（完全设备端执行，支持离线）
- **多翻译服务**：支持系统翻译、Google翻译、百度翻译、DeepL翻译
- **段落总结**：利用Apple Intelligence或第三方API

### 🎧 语音学习
- **TTS朗读**：使用 AVSpeechSynthesizer 进行文本/单词朗读，支持后台播放（锁屏不断音）
- **语速调节**：0.5x - 2.0x 可调
- **多种音色**：美式/英式/澳式/爱尔兰/南非英语，选择会被持久化记住
- **播放控制**：暂停/继续、按句跳转（切换句子不丢失播放队列）、朗读进度显示

---

## 技术架构

| 技术栈 | 说明 |
|--------|------|
| **开发语言** | Swift 5.9+ |
| **UI框架** | SwiftUI + UIKit (UITextView封装) |
| **架构模式** | MVVM |
| **数据存储** | SQLite + FileManager (纯本地) |
| **RSS解析** | 自定义XMLParser实现 |
| **NLP分析** | NaturalLanguage框架 |
| **词典数据** | ECDICT SQLite数据库 |
| **最低版本** | iOS 16.0+（原生翻译功能需 iOS 17.4+，通过 `canImport`/`可用性检查` 条件编译，低版本自动降级到网页翻译） |
| **国际化** | 中/英双语，key 集合一致、占位符匹配 |

---

## 项目结构

```
LinguaDigestLite/
├── LinguaDigestLite/
│   ├── Models/
│   │   ├── Article.swift              # 文章模型
│   │   ├── Feed.swift                 # RSS源模型（含备注功能）
│   │   ├── Vocabulary.swift           # 生词模型（含SRS算法、多分类支持）
│   │   ├── VocabularyCategory.swift   # 生词分类模型
│   │   ├── ReadingSettings.swift      # 阅读设置
│   │   ├── RefreshLogEntry.swift      # 刷新日志模型
│   │   ├── SavedSentence.swift        # 收藏句子模型
│   │   └── DictionaryEntry.swift      # 词典条目模型
│   ├── Views/
│   │   ├── ArticleListView.swift      # 文章列表视图
│   │   ├── ReaderView.swift           # 沉浸式阅读器
│   │   ├── FeedListView.swift         # RSS源管理
│   │   ├── AddFeedSheetView.swift     # 添加订阅源
│   │   ├── VocabularyListView.swift   # 生词本（多分类管理）
│   │   ├── SettingsView.swift         # 设置页面
│   │   ├── RefreshLogView.swift       # 刷新日志查看
│   │   ├── SentenceDetailView.swift   # 句子详情
│   │   ├── ArticleReaderTextView.swift  # 阅读器文本视图（UIViewRepresentable）
│   │   ├── ReaderTextView.swift       # 自定义UITextView（长按菜单）
│   │   ├── CategoryViews.swift        # 分类列表与添加视图
│   │   ├── VocabularyRowView.swift    # 生词条目行视图
│   │   ├── SentenceRowView.swift      # 句子条目行视图
│   │   ├── ReviewView.swift           # 闪卡复习视图
│   │   ├── SentenceSaveSheet.swift    # 句子收藏表单
│   │   ├── SentenceTranslationSheet.swift # 翻译服务选择
│   │   ├── SystemDictionarySheetView.swift # 系统词典集成
│   │   ├── FontPickerView.swift       # 字体选择器
│   │   ├── ThemePickerView.swift      # 主题选择器
│   │   ├── VoicePickerView.swift      # 语音选择器
│   │   ├── VocabularyLevelPickerView.swift # 词汇等级选择器
│   │   ├── Components/
│   │   │   ├── ReaderMetaPill.swift   # 阅读器元数据胶囊标签
│   │   │   └── StatItem.swift         # 统计数据展示组件
│   │   └── DictionaryImport/
│   │       ├── DictionaryImportSheet.swift    # 词典导入界面
│   │       ├── DictionaryFormatGuideSheet.swift # 格式指南
│   │       └── DictionaryExportSheet.swift    # 词典导出界面
│   ├── ViewModels/
│   │   ├── ArticleViewModel.swift     # 文章数据管理
│   │   ├── FeedViewModel.swift        # RSS源数据管理
│   │   ├── VocabularyViewModel.swift  # 生词数据管理
│   │   ├── ReaderViewModel.swift      # 阅读器状态管理
│   │   ├── TextTranslationViewModel.swift # 文本翻译状态管理
│   │   └── SentenceViewModel.swift    # 句子数据管理
│   ├── Services/
│   │   ├── DatabaseManager.swift      # SQLite数据库初始化与迁移
│   │   ├── FeedStorage.swift          # RSS源 CRUD 操作
│   │   ├── ArticleStorage.swift       # 文章 CRUD 操作
│   │   ├── VocabularyStorage.swift    # 生词 CRUD 操作
│   │   ├── CategoryStorage.swift      # 分类 CRUD 操作
│   │   ├── SentenceStorage.swift      # 句子 CRUD 操作
│   │   ├── RefreshLogStorage.swift    # 刷新日志 CRUD 操作
│   │   ├── FeedService.swift          # RSS拉取服务
│   │   ├── RSSParser.swift            # XML解析器（RSS 2.0/Atom、XMLParserDelegate）
│   │   ├── HTMLContentExtractor.swift # HTML内容提取（BBC/Guardian/NPR等）
│   │   ├── HTMLEntityDecoder.swift    # HTML实体解码器（命名/十进制/十六进制）
│   │   ├── DictionaryService.swift    # ECDICT词典查询服务
│   │   ├── DictionaryDatabaseManager.swift # 词典数据库管理
│   │   ├── DictionaryDownloadService.swift # 词典下载服务
│   │   ├── DictionaryImportService.swift  # 词典导入服务
│   │   ├── TranslationService.swift   # 翻译服务
│   │   ├── NotificationService.swift  # 本地通知服务
│   │   └── SpeechService.swift        # TTS 朗读服务（发音人持久化/后台播放）
│   ├── Utils/
│   │   ├── SQLiteHelper.swift         # SQLite辅助工具
│   │   └── L10n.swift                 # 国际化辅助
│   ├── Resources/
│   │   ├── Assets.xcassets/           # 应用图标和颜色资源
│   │   ├── en.lproj/                  # 英文本地化
│   │   └── zh-Hans.lproj/             # 中文本地化
│   ├── LinguaDigestLiteApp.swift      # 应用入口
│   └── Info.plist                     # 应用配置
├── LinguaDigestLite.xcodeproj/        # Xcode项目文件
├── sql/
│   └── schema.sql                     # 数据库Schema
├── download/                          # 词典下载缓存
└── README.md
```

---

## 快速开始

### 环境要求
- macOS 14.0+
- Xcode 15.4+
- iOS 16.0+ 设备或模拟器（原生翻译功能需 iOS 17.4+）

### 编译运行

1. **克隆仓库**
   ```bash
   git clone https://github.com/yourusername/LinguaDigestLite.git
   cd LinguaDigestLite
   ```

2. **打开项目**
   ```bash
   open LinguaDigestLite.xcodeproj
   ```

3. **运行应用**
   - 选择目标设备（模拟器或真机）
   - 点击运行按钮 (⌘R) 或选择 Product > Run

---

## 内置RSS源列表

应用预置了以下优质英语外刊RSS源：

| 类别 | 来源 |
|------|------|
| **科技** | BBC Technology, The Guardian Tech, NPR Tech, MIT Tech Review, Ars Technica, Wired, TechCrunch |
| **科学** | Science Daily, Nature, Scientific American |
| **商业** | Harvard Business Review, The Economist |
| **世界新闻** | BBC World, NPR World, The Guardian World |
| **文化** | NPR Culture, The Guardian Books, Smithsonian Magazine |
| **健康** | NPR Health, BBC Health |
| **环境** | The Guardian Environment |
| **政治** | NPR Politics |
| **体育** | BBC Sport |
| **艺术** | The Guardian Art and Design |
| **旅行** | BBC Travel |
| **未来** | BBC Future |
| **心理** | Psychology Today |

---

## 核心功能详解

### 生词本分类系统

支持创建自定义分类文件夹管理生词：
- **多分类支持**：每个生词可同时属于多个分类
- **默认分类**：全部、科技、政治、经济、文化、日常、写作
- **自定义创建**：自定义名称、描述、颜色和图标
- **分类统计**：查看各分类下的生词数量
- **灵活切换**：快速在不同分类间切换

### SRS间隔重复算法

采用经典的 **SM-2 算法** 智能安排复习：
```
复习质量评分 (0-5):
0 = 完全忘记
1 = 错误但感觉熟悉
2 = 错误但记得意思
3 = 正确但费劲
4 = 正确略有迟疑
5 = 完美回忆

间隔计算:
- 第1次: 1天
- 第2次: 6天
- 之后: interval = previous_interval × ease_factor
```

### 阅读主题

| 主题 | 背景色 | 适用场景 |
|------|--------|----------|
| 日间模式 | 浅灰白 | 日间阅读 |
| 夜间模式 | 深黑灰 | 夜间护眼 |
| 护眼模式 | 米黄色 | 长时间阅读 |
| 绿色模式 | 淡绿色 | 柔和护眼 |

每种主题均定义了背景、主文字、卡片、次要文字与描边等语义色，切换后全局实时生效。

---

## 隐私说明

LinguaDigestLite 是一款**纯本地应用**，高度重视用户隐私：

- ✅ **无用户注册**：无需账户，打开即用
- ✅ **纯本地存储**：所有数据存储在用户设备上
- ✅ **无后端服务器**：应用不经过任何中间服务器
- ✅ **用户控制API**：如需使用AI功能，用户自行配置API Key直接调用第三方服务
- ✅ **数据不上传**：阅读记录、生词本、笔记等敏感数据永不离开设备

---

## 未来计划

- [ ] iCloud 同步支持
- [ ] 更多阅读主题
- [ ] 生词自动高亮（基于词汇等级）
- [ ] 长难句语法解析
- [ ] 用户自定义 API Key (OpenAI/DeepL)
- [ ] iPad 优化适配
- [ ] Widget 快捷入口
- [ ] Apple Watch 生词复习

---

## 最近更新

### v1.5.0 (2026-11-27) - 全面 Bug 修复与功能整改

按整改方案完成 P0 / P1 / P2 共 21 项任务及 4 项收尾修复，共 43 个文件变更：

- **稳定性**：SQLite 引入递归锁与事务封装、busy_timeout；修复 RSS 源外键冲突、词典悬空指针与嵌套事务；消除字符串越界与强制解包
- **通知闭环**：冷启动不主动索要权限、每日提醒可自恢复、点击通知直达复习、兼容 iOS 16 badge API
- **朗读体验**：发音人持久化、合成器持有化、delegate 身份校验、后台音频、播放控制与进度显示
- **阅读器**：四种主题语义色实时生效、字体/段距/边距/音标设置透传、双击选区保留、智能分词与词边界修正、查词悬浮卡音标
- **学习功能**：标准 SM-2 复习算法、复习会话隔离、通知风暴消除、生词分类编辑与批量移动、统计口径修正
- **数据解析**：RSS/Atom 双解析与字符集识别、HTML 实体解码补全、正文提取去误杀、CSV/TXT 词典导入导出
- **性能**：SQL COUNT 计数缓存、刷新日志 O(1) 查找、共享日期格式化器、列表渲染优化
- **国际化**：中英双语 key 集合完全一致（415/449），占位符全匹配，面向用户硬编码中文全部迁移到 `L(...)`
- **工程**：Info.plist `armv7`→`arm64`、新增后台音频模式、删除死代码、版本号动态读取

> 注：本次修复已通过静态自检；编译与真机行为验证需在 Xcode 环境完成。

### v1.4.0 (2026-05-03) - 代码架构优化

对5个超大文件进行拆分重构，提升代码可维护性和可读性：

| 文件 | 重构前 | 重构后 | 缩减 |
|------|--------|--------|------|
| SettingsView.swift | 1083行 | ~501行 | -54% |
| FeedService.swift | 1249行 | ~203行 | -84% |
| VocabularyListView.swift | 1502行 | ~458行 | -69% |
| ReaderView.swift | 1685行 | ~419行 | -75% |
| DatabaseManager.swift | 1012行 | ~230行 | -77% |

**新增27个文件：**

- **Services层拆分**：DatabaseManager 的 CRUD 操作按实体拆分为独立文件（FeedStorage、ArticleStorage、VocabularyStorage、CategoryStorage、SentenceStorage、RefreshLogStorage），DatabaseManager 仅保留初始化与迁移逻辑
- **FeedService拆分**：RSS解析逻辑提取为 RSSParser，HTML内容提取独立为 HTMLContentExtractor，HTML实体解码独立为 HTMLEntityDecoder
- **Views层拆分**：ReaderView 的 UIViewRepresentable 封装、系统词典、句子保存/翻译等Sheet拆分为独立文件；VocabularyListView 的分类管理、条目行视图、复习视图独立提取；SettingsView 的字体/主题/语音/词汇等级选择器及词典导入相关视图独立提取
- **组件化**：新增 Components/ 目录存放可复用UI组件（StatItem、ReaderMetaPill），新增 DictionaryImport/ 目录存放词典导入相关视图
- **Xcode项目同步**：所有新文件已添加到 .pbxproj 构建目标

### v1.3.0 (2026-05-03)
- ✨ **原生句子翻译**：长按选中句子，调用 iOS 17.4+ 系统原生翻译（完全设备端，支持离线）
- ✨ 多翻译服务支持：系统翻译、Google翻译、百度翻译、DeepL翻译
- 🔧 重构翻译功能代码，翻译逻辑与阅读器解耦

### v1.2.0 (2026-05-03)
- ✨ 生词本多分类支持：生词可同时属于多个分类
- ✨ ECDICT离线词典集成，支持离线查词和多义词分组
- ✨ 新增刷新日志功能，可查看RSS源更新历史
- ✨ 优化文章列表空状态显示
- 🐛 修复生词分类切换时数据刷新的问题

### v1.1.0 (2026-04-24)
- ✨ 新增生词本分类功能，支持自定义分类文件夹
- ✨ 新增RSS源备注功能，用户可为订阅源添加自定义备注
- 🐛 修复SettingsView中语音速度滑块绑定错误
- 🐛 修复FontPickerView中nil字体处理
- 🐛 修复SpeechService中录音文件路径字符串插值错误

---

## 许可证

MIT License

---

## 致谢

感谢以下优秀的RSS源提供者：
- [BBC News](https://www.bbc.co.uk/news)
- [The Guardian](https://www.theguardian.com/)
- [NPR](https://www.npr.org/)
- [MIT Technology Review](https://www.technologyreview.com/)
- [Nature](https://www.nature.com/)
- [Harvard Business Review](https://hbr.org/)
- 以及所有其他列出的内容提供商

---

<p align="center">
  Made with ❤️ for language learners
</p>