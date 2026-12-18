<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="112" height="112" alt="云卷 App Icon" />
</p>

<h1 align="center">云卷 · LegadoReader-iOS</h1>

<p align="center">
  <strong>云卷云舒 · 展卷听书</strong><br />
  纯原生 <b>Swift + SwiftUI + CoreText</b> 打造的宋韵宣纸鎏金美学 iOS & iPhone Duo 个人自用阅读器
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Visibility-Private%20%E7%A7%81%E6%9C%89%E8%87%AA%E7%94%A8-334155?style=flat-square" alt="Visibility" />
  <img src="https://img.shields.io/badge/Platform-iOS%2016.0%2B-4F46E5?style=flat-square" alt="Platform" />
  <img src="https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square" alt="Swift" />
  <img src="https://img.shields.io/badge/Edition-iPhone%20%26%20iPhone%20Duo-0284C7?style=flat-square" alt="Edition" />
  <a href="https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/tag/v5.0.1">
    <img src="https://img.shields.io/badge/Release-v5.0.1-16A34A?style=flat-square" alt="Release v5.0.1" />
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-GPL--3.0-0D9488?style=flat-square" alt="License" />
  </a>
</p>

<p align="center">
  <a href="#-实机运行预览">实机预览</a> ·
  <a href="#-最新版本-v501-书源全链路强化版">最新版本</a> ·
  <a href="#-私有分发与安装说明">私有安装</a> ·
  <a href="#-核心特性全景">核心特性</a> ·
  <a href="#-工程结构">工程结构</a> ·
  <a href="#-免责与开源声明">免责声明</a>
</p>

---

**云卷（LegadoReader-iOS）** 是面向个人 iPhone 与折叠双屏 **iPhone Duo** 深度打磨的原生阅读器（**本仓库为个人私有仓库，仅限个人设备自用，不对外公开分发**）。软件以「宋韵宣纸鎏金」为核心视觉语言，原生兼容 **Legado 3.0** 书源规范——支持 HTML/CSS 选择器、原生 **JSONPath（`$.` / `@json:`）** 高速接口源、`exploreUrl` 分类发现、全局正文净化规则与安全沙盒表达式求值，并整合了本地 `.txt / .epub` 离线书库、WebDAV 跨设备云同步与多角色智能剧场听书，提供 **标准 iPhone 通用版（云卷）** 与 **iPhone Duo 折叠双屏专享版（云卷 Duo）** 双版本安装包。

---

## 📸 实机运行预览

> 以下为 **云卷 Duo** 在 iPhone Duo 内屏展开状态下的实机运行截图：

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/preview-explore.jpg" alt="探索·书海 实机运行图" />
      <br />
      <sub><b>探索 · 书海</b> — 并发多源搜书、相关度优先排序与「书源分类」入口</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/preview-sources.jpg" alt="书源·藏经 实机运行图" />
      <br />
      <sub><b>书源 · 藏经</b> — 原生 JSON API 极速源、一键测速排序与全局正文净化</sub>
    </td>
  </tr>
</table>

---

## 🆕 最新版本 (`v5.0.1` 书源全链路强化版)

- **🔎 同书聚合搜索 & 滑动窗口并发**：搜索结果按「书名 + 作者」合并为单张书卡并标注多源数量（如 `23 源`），默认选用健康度最优源打开，点「换源」秒开已命中备选源；搜索与换源升级为 10 路真滑动窗口并发，单个慢源不再阻塞批次，精确匹配不足时自动向后续批次续搜。
- **🌐 书源请求头全链路透传**：目录、正文与分类发现全面继承书源自定义请求头，放开自用必需的 `Referer` / `Cookie` / `Origin`（兼容单引号字典并隔离系统 Cookie 覆盖），恢复依赖特定请求头的站点可用性。
- **🧹 三段验活、一键整理与私有书源订阅**：书源中心升级为「搜索 → 目录 → 正文」三段验活并精准标记失败阶段；新增「一键整理」支持删不兼容源、停用连续失败源与合并同站点重复源（自动保护书架书源并留存撤销快照）；支持导出书源 JSON 及通过私有 Cloudflare Worker `/<ACCESS_KEY>/sources.json` 实现 12 小时启动自动静默同步。
- **🛡️ 阅读正文失败自动借源补全**：当前书源正文抓取异常时，自动从其他健康书源严格匹配同书同章临时补全正文与听书连播，不破坏主书源目录，可在阅读设置中自由开关。

> 内置 40 个三段实测精选书源可在书源中心离线补充；应用升级仅追加首次出现的内置地址，完整保留个人自定义书源、启停开关与藏书进度。[查看新书源验收说明](Tests/README.md#live-validation-for-new-bundled-book-sources)

---

## 📦 私有分发与安装说明

> **重要提示**：本仓库已设为 **Private（私有）**，公开 `raw.githubusercontent.com` 与匿名 Release 下载链接不可直接访问。保持默认 Bundle ID `com.qunquanrui.LegadoReader` 与同一证书签名即可**直接覆盖升级，无损保留书架、进度、书源、本地藏书与离线缓存**。

### 方式一：Cloudflare Worker 私有软件源（推荐，全能签 / 轻松签 / AltStore 自动检测更新）

仓库内置私有网关脚本 [scripts/cloudflare-private-source-worker.js](scripts/cloudflare-private-source-worker.js)，通过 Cloudflare Worker 代理本私有仓库的软件源 JSON、应用图标与 Release `.ipa`（通过 GitHub API 换取一次性 302 临时下载直链，不暴露 GitHub Token）：

1. **Worker 加密机密配置（Settings → Variables and Secrets → 均勾选 Secret 加密）**：
   - `GITHUB_TOKEN`：仅授予本私有仓库 `Contents: Read-only`（含 `Metadata: Read-only`）的 Fine-grained PAT（到期前需定期轮换）。
   - `ACCESS_KEY`：个人随机长路径密钥（**请妥善保管，切勿写入代码或外泄**）。
2. **个人私有软件源与书源订阅地址格式**（替换 `<域名>` 与 `<ACCESS_KEY>` 后使用）：
   - **iPhone Duo 专享版（云卷 Duo）**：`https://<你的Worker或自定义域名>/<ACCESS_KEY>/apps-duo.json`
   - **标准 iPhone 版（云卷）**：`https://<你的Worker或自定义域名>/<ACCESS_KEY>/apps.json`
   - **私有书源自动订阅**：`https://<你的Worker或自定义域名>/<ACCESS_KEY>/sources.json`（优先读取仓库 `Resources/custom_sources.json`，不存在时回退 `Resources/default_sources.json`）
3. 每次推送新 `v*` 标签完成 CI 发版后，GitHub Actions 会自动同步本私有仓库中的 `apps.json` / `apps-duo.json`，私有网关无需重新部署即可自动生效。

### 方式二：登录 GitHub 手动下载私有 Release 安装包 (`v5.0.1`)

登录本人 GitHub 账号前往 [Releases v5.0.1](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/tag/v5.0.1) 手动下载未签名 `.ipa`：

| 安装包 | 适用设备与特性 |
| :--- | :--- |
| `LegadoReader-unsigned.ipa` | **标准 iPhone 版（云卷）**：适配全部 iPhone 机型，单页沉浸阅读 |
| `LegadoReader-iPhoneDuo-unsigned.ipa` | **iPhone Duo 专享版（云卷 Duo）**：内屏横展自动双页对开，外屏及内屏竖立自动切回单页 |

下载后可通过 **全能签 / 轻松签**、**TrollStore（巨魔商店）** 或 **Sideloadly / 爱思助手** 导入签名安装。

### 私有仓库维护备忘

- **Actions 额度控制**：私有仓库使用 macOS runner 会按 10 倍扣减免费分钟数。仅修改文档或非构建文件时，提交信息请附带 `[skip ci]` 以跳过不必要构建；发版时可只保留 `v*` tag 触发的构建任务。

---

## ✨ 核心特性全景

| 能力模块 | 核心亮点 |
| :--- | :--- |
| **🎨 宋韵宣纸鎏金美学** | 日间「青竹远山宣纸」与夜间「玄墨鎏金」双尺寸手绘水墨底图、描金角花双框、胡桃木实木立体书架隔板、四孔线装古籍绢布封面、古铜鎏金/宣纸云锦/朱砂云锦高清按钮与曜石金丝通栏音浪浮岛，支持一键切换深浅外观，全站对比度遵循 WCAG AA 标准。 |
| **📖 沉浸排版与深度阅读** | 6 套纸张主题、3 种内置字体 + 自定义 `.ttf / .otf` 字体导入、`上下滚动 / 左右翻页 / Duo 双页对开` 三大模式 + `平滑 / 仿真卷页 / 无动画` 动效；支持书签、三色划线批注、离线系统词典、书内全文搜索、自动阅读、繁简转换与防息屏常亮。 |
| **📱 iPhone Duo 深度适配** | 严格区分外屏竖屏（含非对称右侧安全区满宽避让与精简工具栏）、内屏竖立与内屏横展双页对开（左页 $2k+1$ + 纸页折痕书脊 + 右页 $2k+2$）；折展切屏时同帧恢复精确段落与字符偏移。 |
| **🔎 开放书源生态与净化** | 原生支持 HTML/CSS 与 **JSONPath（`$.` / `@json:`）** 高速接口源、自动跳过不兼容规则、健康度智能优先调度、单源编辑与实网测搜、`exploreUrl` 书源分类书城，以及支持导入 Legado JSON 的全局正文净化引擎。 |
| **🎧 智能多角色有声剧场** | 10 位微软 Edge Neural 情感主播 + 跨段角色记忆与 5 类剧场声线、单书角色声线绑定、多音字发音纠偏、自然气口停顿、双段超前预合成、「播完本章」与 30 秒音量淡出、锁屏 ±15s 控制及可选自定义 AI 语音 API。 |
| **📚 本地书库与云端同步** | 纯原生本地 `.txt / .epub` 导入与独立持久化、书架分组置顶与下拉并发追更、起点+纵横实时热榜「琅琊展台」、WebDAV 一键云同步（坚果云 / Nextcloud / Alist）、全量 JSON 备份恢复与「书房印记」时长统计。 |

---

## 🛠️ 工程结构

本项目使用 **XcodeGen** 管理工程配置，并由 GitHub Actions 在 **Xcode 27.1 / iOS 27.1 Duo SDK** 环境下自动执行 iPhone Duo 与标准 iPhone 双模拟器单元测试、UI 自动化测试与双版 IPA 打包发布。

```text
LegadoReader-iOS/
├── .github/workflows/build.yml                 # GitHub Actions 双模拟器测试、双版 IPA 打包与 Release 工作流
├── project.yml                                 # XcodeGen 工程配置文件 (v5.0.1, Build 58)
├── scripts/
│   ├── update_app_sources.py                   # 全能签 / 轻松签 / AltStore 双软件源自动更新脚本
│   └── cloudflare-private-source-worker.js     # Cloudflare Worker 私有软件源与 Release 代理网关模板
├── docs/screenshots/                           # 实机运行预览截图
├── Resources/
│   ├── Info.plist                              # 应用名称「云卷」、后台音频权限、多窗口 Scene 配置
│   ├── default_sources.json                    # 40 个三段实测精选内置 Legado 书源（含 JSON API 极速源）
│   └── Assets.xcassets/                        # 宣纸朱砂印「云」AppIcon、日/夜双尺寸水墨壁纸与高清按钮材质
└── Sources/
    ├── App/                                    # 应用入口、主导航、我的 · 书房、书房印记与备份恢复
    ├── Models/                                 # 宋韵设计系统、主题排版配置、书籍/章节/书源模型
    ├── Engine/                                 # HTML & JSONPath 解析、安全沙盒、健康度调度、净化、智能听书、本地导入、WebDAV、笔记与统计
    └── Views/
        ├── Bookshelf/                          # 立体搁板书架、分组置顶、本地导入、下拉追更、动态声波听书栏
        ├── Search/                             # 探索书海、实时热榜、书源分类书城、书籍详情
        ├── Reader/                             # CoreText 分页阅读器、Duo 双页对开、仿真卷页、书签批注、书内搜索与听书工坊
        ├── Settings/                           # WebDAV 一键云同步配置面板
        └── Sources/                            # 书源管理、单源诊断编辑、书源网络导入、正文净化规则中心
```

### 本地生成工程

```bash
brew install xcodegen
xcodegen generate
open LegadoReader.xcodeproj
```

---

## ⚖️ 免责与开源声明

1. **个人自用与内容免责**：本项目为个人私有仓库，仅限个人设备 iOS / SwiftUI 技术学习与本地排版阅读自用，**不向公众提供任何小说文本、音频内容或安装包分发服务**。软件本身不存储、不托管任何第三方站点文本，请支持正版阅读。
2. **无担保声明**：本软件按「原样（AS IS）」维护，开发者不对第三方站点可用性或外部接口变更承担责任。
3. **开源协议说明**：项目根目录保留 **[GPL-3.0 许可证](LICENSE)**；如未来涉及衍生代码分发，须遵守 GPL-3.0 协议要求，严禁任何形式的商业化打包倒卖。
