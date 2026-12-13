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
  <a href="https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/tag/v4.6.3">
    <img src="https://img.shields.io/badge/Release-v4.6.3-16A34A?style=flat-square" alt="Release v4.6.3" />
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-GPL--3.0-0D9488?style=flat-square" alt="License" />
  </a>
</p>

<p align="center">
  <a href="#-实机运行预览">实机预览</a> ·
  <a href="#-最新版本-v463">最新版本</a> ·
  <a href="#-下载与安装">下载安装</a> ·
  <a href="#-核心特性全景">核心特性</a> ·
  <a href="#-工程结构">工程结构</a> ·
  <a href="#-免责与开源声明">免责声明</a>
</p>

---

**云卷（LegadoReader-iOS）** 是一款面向 iPhone 与折叠双屏 **iPhone Duo** 深度打磨的开源原生阅读器。软件以「宋韵宣纸鎏金」为核心视觉语言，原生兼容主流 **开源阅读（Legado 3.0）** 书源规范——支持 HTML/CSS 选择器、原生 **JSONPath（`$.` / `@json:`）** 高速接口源、`exploreUrl` 分类发现、全局正文净化规则与安全沙盒表达式求值（不含无沙盒任意 JS 列表、后台隐式 WebView 与 Android Java 桥接），同时提供 **标准 iPhone 通用版（云卷）** 与 **iPhone Duo 折叠双屏专享版（云卷 Duo）** 双版本安装包。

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

## 🆕 最新版本 (`v4.6.3`)

- **🏮 宋韵视觉与高清材质体系**：启用全新 1024px「宣纸朱砂印 · 云」应用图标与书房徽标，配备日间「青竹远山宣纸」与夜间「玄墨鎏金」双尺寸手绘水墨壁纸（外屏 2:3 + 内屏 4:3），全站主次按钮升级为古铜鎏金丝绸与手工宣纸云锦质感（含镜面倒角高光、描金细框与触感弹性按压）。
- **⚡ 原生 JSONPath 解析引擎与 40 实测精选内置源**：原生支持 `$.data.list[*]`、`@json:`、`$..key`、`{{$.field}}` 模板拼装与多页目录/正文，解锁社区毫秒级 JSON API 书源；内置 40 个经「搜书 → 目录 → 正文」三段实网验活的精选源，支持非破坏性平滑升级。
- **🌐 活跃开源仓库一键订阅、健康度调度与分类发现**：书源导入中心内置多个持续维护的开源书源仓库直链与 **「自动跳过不兼容规则」** 开关；搜书与换源自动按历史延迟与成功率优先调度高速活源；内置 **全局正文净化中心**（支持一键导入「乌云净化」JSON 及防误删熔断）与大书源库秒开的 **书源分类发现书城**。
- **🛠️ 详情页宽屏布局修复**：修复 iPhone Duo 内屏横展下书籍详情页模糊封面背景撑高卡片的问题，首屏完整紧凑呈现封面信息、操作按钮、简介与目录。

> 内置书源可在书源中心离线补充规则；应用升级仅追加首次出现的内置地址，完整保留用户的自定义书源、启停开关与藏书进度。[查看新书源验收说明](Tests/README.md#live-validation-for-new-bundled-book-sources)

---

## 📦 下载与安装

### 直接下载安装包 (`v4.6.3`)

前往 [GitHub Releases v4.6.3](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/tag/v4.6.3) 获取未签名 `.ipa`：

| 安装包 | 适用设备与特性 |
| :--- | :--- |
| [LegadoReader-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v4.6.3/LegadoReader-unsigned.ipa) | **标准 iPhone 版（云卷）**：适配全部 iPhone 机型，单页沉浸阅读 |
| [LegadoReader-iPhoneDuo-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v4.6.3/LegadoReader-iPhoneDuo-unsigned.ipa) | **iPhone Duo 专享版（云卷 Duo）**：内屏横展自动双页对开，外屏及内屏竖立自动切回单页 |

### 安装与自动更新方式

由于未签名 `.ipa` 需签名后安装，推荐以下任一方案（保持默认 Bundle ID `com.qunquanrui.LegadoReader` 与同一证书签名即可**直接覆盖升级，无损保留书架、进度、书源与离线缓存**）：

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
| **🎨 宋韵宣纸鎏金美学** | 日间「青竹远山宣纸」与夜间「玄墨鎏金」双尺寸手绘水墨底图、描金角花双框、玉石/曜石立体书架搁板、古铜鎏金丝绸与宣纸云锦按钮体系，全站对比度遵循 WCAG AA 标准。 |
| **📖 沉浸排版与精准分页** | 内置 `羊皮卷`、`宣纸白`、`竹林绿`、`樱花粉`、`暮光灰`、`曜石黑` 6 套纸张主题与 3 种字体；支持 `上下滚动`、`左右翻页`、`Duo 双页对开` 三种模式；共享 CoreText/TextKit 测量引擎，支持繁简实时转换、防息屏常亮与底部时间/电量微栏。 |
| **📱 iPhone Duo 深度适配** | 严格区分外屏竖屏（含非对称右侧安全区满宽避让）、内屏竖立与内屏横展双页对开（左页 $2k+1$ + 纸页折痕书脊 + 右页 $2k+2$）；折展切屏时同帧恢复精确段落与字符偏移。 |
| **🔎 开放书源生态与净化** | 原生支持 HTML/CSS 与 **JSONPath（`$.` / `@json:`）** 高速接口源、自动跳过不兼容规则、搜索延迟与健康度智能优先调度、`exploreUrl` 书源分类书城，以及支持导入 Legado JSON 的全局正文净化引擎（防广告/水印/零宽字符 + 防误删熔断）。 |
| **🎧 多角色剧场神经网络听书** | 内置 10 位微软 Edge Neural 情感主播，支持「旁白 + 男女对话」自动分角与动态情绪调音，双段超前预合成、锁屏/灵动岛媒体控制、拔耳机自动暂停、书架一键「续听」与三级离线语音兜底。 |
| **📍 追更、缓存与全量备份** | 书架下拉并发追更与朱砂「更新」印章、起点+纵横实时热榜与「琅琊展台」前三甲、四档并发离线缓存与完整分页目录持久化、全量 JSON 一键备份与恢复。 |

---

## 🛠️ 工程结构

本项目使用 **XcodeGen** 管理工程配置，并由 GitHub Actions 在 **Xcode 27.1 / iOS 27.1 Duo SDK** 环境下自动执行 iPhone Duo 与标准 iPhone 双模拟器单元测试、UI 自动化测试与双版 IPA 打包发布。

```text
LegadoReader-iOS/
├── .github/workflows/build.yml          # GitHub Actions 双模拟器测试、双版 IPA 打包与 Release 工作流
├── project.yml                          # XcodeGen 工程配置文件 (v4.6.3, Build 55)
├── scripts/update_app_sources.py        # 全能签 / 轻松签 / AltStore 双软件源自动更新脚本
├── docs/screenshots/                    # 实机运行预览截图
├── Resources/
│   ├── Info.plist                       # 应用名称「云卷」、后台音频权限、多窗口 Scene 配置
│   ├── default_sources.json             # 40 个三段实测精选内置 Legado 书源（含 JSON API 极速源）
│   └── Assets.xcassets/                 # 宣纸朱砂印「云」AppIcon、日/夜双尺寸水墨壁纸与高清按钮材质
└── Sources/
    ├── App/                             # 应用入口、主导航、我的 · 书房与全量备份恢复
    ├── Models/                          # 宋韵设计系统、主题排版配置、书籍/章节/书源模型
    ├── Engine/                          # HTML & JSONPath 解析、安全表达式沙盒、健康度调度、正文净化、分类发现、听书与缓存
    └── Views/
        ├── Bookshelf/                   # 立体搁板书架、下拉追更、迷你听书胶囊
        ├── Search/                      # 探索书海、实时热榜、书源分类书城、书籍详情
        ├── Reader/                      # CoreText 分页阅读器、Duo 双页对开、换源与排版设置
        └── Sources/                     # 书源管理、活跃仓库一键导入、正文净化规则中心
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
