<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="112" height="112" alt="云卷 App Icon" />
</p>

<h1 align="center">云卷 · LegadoReader-iOS</h1>

<p align="center">
  <strong>云卷云舒 · 展卷听书</strong><br />
  纯原生 <b>Swift + SwiftUI + CoreText</b> 打造的宋韵宣纸鎏金美学 iOS & iPhone Duo 小说阅读器
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-iOS%2016.0%2B-4F46E5?style=flat-square" alt="Platform" />
  <img src="https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square" alt="Swift" />
  <img src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20CoreText-7C3AED?style=flat-square" alt="UI" />
  <img src="https://img.shields.io/badge/Edition-iPhone%20%26%20iPhone%20Duo-0284C7?style=flat-square" alt="Edition" />
  <a href="https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/tag/v5.0.0">
    <img src="https://img.shields.io/badge/Release-v5.0.0-16A34A?style=flat-square" alt="Release v5.0.0" />
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-GPL--3.0-0D9488?style=flat-square" alt="License" />
  </a>
</p>

<p align="center">
  <a href="#-实机运行预览">实机预览</a> ·
  <a href="#-最新版本-v500-终章典藏版">最新版本</a> ·
  <a href="#-下载与安装">下载安装</a> ·
  <a href="#-核心特性全景">核心特性</a> ·
  <a href="#-工程结构">工程结构</a> ·
  <a href="#-免责与开源声明">免责声明</a>
</p>

---

**云卷（LegadoReader-iOS）** 是一款面向 iPhone 与折叠双屏 **iPhone Duo** 深度打磨的开源原生阅读器。软件以「宋韵宣纸鎏金」为核心视觉语言，原生兼容主流 **开源阅读（Legado 3.0）** 书源规范——支持 HTML/CSS 选择器、原生 **JSONPath（`$.` / `@json:`）** 高速接口源、`exploreUrl` 分类发现、全局正文净化规则与安全沙盒表达式求值（不含无沙盒任意 JS 列表、后台隐式 WebView 与 Android Java 桥接），并整合了本地 `.txt / .epub` 离线书库、WebDAV 跨设备云同步与多角色智能剧场听书，提供 **标准 iPhone 通用版（云卷）** 与 **iPhone Duo 折叠双屏专享版（云卷 Duo）** 双版本安装包。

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

## 🆕 最新版本 (`v5.0.0` 终章典藏版)

- **🎭 智能有声剧场工坊**：支持跨段落角色记忆与 5 类剧场声线（旁白 / 青年男声 / 少女女声 / 沉稳前辈 / 冷峻反派）、无归属连续对话自动交替切声、单书角色声线手动绑定、章首报幕与内心独白 `<break>` 自然停顿、内置网文多音字发音词典与分割线跳过、「播完本章」与 30 秒平滑渐弱淡出定时、锁屏 ±15 秒快进退，以及可选自定义 OpenAI 兼容 / Legado `HttpTTS` 接口（Keychain 加密存储，异常自动降级内置免费语音）。
- **📚 本地 `.txt / .epub` 导入与 WebDAV 云同步**：纯原生支持 UTF-8 / UTF-16 / GB18030 自动识别与中文正则分章、流式 DEFLATE EPUB 解析（独立持久化，清缓存不丢失）；内置坚果云 / Nextcloud / Alist / 群晖 NAS 标准 WebDAV 一键上传与无损智能合并。
- **🖋️ 深度阅读交互与排版进阶**：新增书签、鎏金/朱砂/青瓷三色段落高亮与批注、iOS 原生离线系统词典查词、书内全文关键词检索、多档节奏「自动阅读」解放双手；支持导入本地 `.ttf / .otf` 自定义字体，提供「平滑翻页 / 仿真卷页 / 无动画」三种翻页动效。
- **🏮 宋韵视觉重绘与书房体验收官**：采用高清胡桃木实木立体书架隔板、四孔线装古籍绢布封面与竖排宣纸题签、曜石金丝通栏多柱金色音浪听书浮岛、融合分组与宫格/列表切换顶栏；支持一键切换「宋韵宣纸浅色 / 曜石金竹深色」外观；分页与 Duo 双页原生渲染三色高亮，长按任意段落弹出 `[ 批注 | 书签 | 词典 | 听书 ]` 悬浮条，页眉常驻一键书签；书签批注完整纳入 JSON 与 WebDAV 云同步。

> 内置 40 个三段实测精选书源可在书源中心离线补充；应用升级仅追加首次出现的内置地址，完整保留用户的自定义书源、启停开关与藏书进度。[查看新书源验收说明](Tests/README.md#live-validation-for-new-bundled-book-sources)

---

## 📦 下载与安装

### 直接下载安装包 (`v5.0.0`)

前往 [GitHub Releases v5.0.0](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/tag/v5.0.0) 获取未签名 `.ipa`：

| 安装包 | 适用设备与特性 |
| :--- | :--- |
| [LegadoReader-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v5.0.0/LegadoReader-unsigned.ipa) | **标准 iPhone 版（云卷）**：适配全部 iPhone 机型，单页沉浸阅读 |
| [LegadoReader-iPhoneDuo-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v5.0.0/LegadoReader-iPhoneDuo-unsigned.ipa) | **iPhone Duo 专享版（云卷 Duo）**：内屏横展自动双页对开，外屏及内屏竖立自动切回单页 |

### 安装与自动更新方式

由于未签名 `.ipa` 需签名后安装，推荐以下任一方案（保持默认 Bundle ID `com.qunquanrui.LegadoReader` 与同一证书签名即可**直接覆盖升级，无损保留书架、进度、书源、本地藏书与离线缓存**）：

1. **全能签 / 轻松签 (ESign) / AltStore 软件源订阅（推荐，自动检测新版）**：
   - 在签名工具的「软件源」中添加下方对应版本的 JSON 地址（每次发版由 GitHub Actions 自动同步）：
     - **iPhone Duo 专享版源（云卷 Duo）**：`https://raw.githubusercontent.com/qunquanrui-coder/LegadoReader-iOS/main/apps-duo.json`
     - **标准 iPhone 版源（云卷）**：`https://raw.githubusercontent.com/qunquanrui-coder/LegadoReader-iOS/main/apps.json`
2. **TrollStore（巨魔商店，永久免签）**：下载 `.ipa` 发送至设备，使用 TrollStore 打开即可一键永久安装。
3. **Sideloadly / 爱思助手（免越狱，全 iOS 通用）**：电脑端打开 [Sideloadly](https://sideloadly.io/) 连接设备，拖入 `.ipa` 并使用 Apple ID 签名安装。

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
├── .github/workflows/build.yml          # GitHub Actions 双模拟器测试、双版 IPA 打包与 Release 工作流
├── project.yml                          # XcodeGen 工程配置文件 (v5.0.0, Build 57)
├── scripts/update_app_sources.py        # 全能签 / 轻松签 / AltStore 双软件源自动更新脚本
├── docs/screenshots/                    # 实机运行预览截图
├── Resources/
│   ├── Info.plist                       # 应用名称「云卷」、后台音频权限、多窗口 Scene 配置
│   ├── default_sources.json             # 40 个三段实测精选内置 Legado 书源（含 JSON API 极速源）
│   └── Assets.xcassets/                 # 宣纸朱砂印「云」AppIcon、日/夜双尺寸水墨壁纸与高清按钮材质
└── Sources/
    ├── App/                             # 应用入口、主导航、我的 · 书房、书房印记与备份恢复
    ├── Models/                          # 宋韵设计系统、主题排版配置、书籍/章节/书源模型
    ├── Engine/                          # HTML & JSONPath 解析、安全沙盒、健康度调度、净化、智能听书、本地导入、WebDAV、笔记与统计
    └── Views/
        ├── Bookshelf/                   # 立体搁板书架、分组置顶、本地导入、下拉追更、动态声波听书栏
        ├── Search/                      # 探索书海、实时热榜、书源分类书城、书籍详情
        ├── Reader/                      # CoreText 分页阅读器、Duo 双页对开、仿真卷页、书签批注、书内搜索与听书工坊
        ├── Settings/                    # WebDAV 一键云同步配置面板
        └── Sources/                     # 书源管理、单源诊断编辑、活跃仓库一键导入、正文净化规则中心
```

### 本地生成工程

```bash
brew install xcodegen
xcodegen generate
open LegadoReader.xcodeproj
```

---

## ⚖️ 免责与开源声明

1. **工具性质与内容免责**：本项目仅为纯本地网页解析与排版阅读工具（类似专用浏览器），软件本身**不存储、不托管、不制作任何小说文本或音频内容**。检索与阅读所得内容均实时来自用户启用或导入的第三方公开站点，相关内容版权及法律责任归原网站及原作者所有，与本项目及开发者无关；请支持正版阅读，下载体验后请于 24 小时内删除。
2. **无担保声明**：本软件按「原样（AS IS）」免费开源提供，仅供个人 iOS / SwiftUI 技术学习与交流使用，开发者不对软件的适用性、稳定性或因使用本软件产生的任何直接或间接损失承担责任。
3. **开源协议与防倒卖声明**：本项目基于 **[GPL-3.0 许可证](LICENSE)** 开源发布。严禁任何个人或组织将本项目闭源套壳、植入付费墙/广告倒卖或违规打包上架商业应用商店；任何基于本项目的修改与二次分发必须严格遵守 `GPL-3.0` 协议，完整保留原作者版权声明并开源全部衍生代码。
