# 云卷 (LegadoReader-iOS) 📚

![Platform](https://img.shields.io/badge/Platform-iOS%2016.0%2B-indigo)
![Swift](https://img.shields.io/badge/Swift-5.9-orange)
![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20CoreText-purple)
![Edition](https://img.shields.io/badge/Edition-iPhone%20%26%20iPhone%20Duo-blue)
![Release](https://img.shields.io/badge/Release-v4.6.0-brightgreen)
![License](https://img.shields.io/badge/License-GPL--3.0-teal)

**云卷 (LegadoReader-iOS)**（原名风读）是一款使用纯原生 **Swift + SwiftUI** 打造的宋韵宣纸鎏金美学 iOS 小说阅读器，兼容主流 **开源阅读（Legado 3.0）** 书源规则（原生支持 HTML/CSS 选择器、原生 **JSONPath** `$.` / `@json:` API 规则、`exploreUrl` 分类发现、全局正文净化规则与受限白名单表达式求值；任意无沙盒 JS 列表、后台隐式 WebView 与完整 Android Java 桥接暂不支持），同时提供 **标准 iPhone 通用版（云卷）** 与 **iPhone Duo 折叠双屏专享版（云卷 Duo）** 两个独立安装包。

内置书源可在书源中心离线补充规则。升级只追加首次出现的内置地址，保留已有规则、启用状态和此前删掉的旧源。书源可用性会随网络和时间变化。[新书源验收方法](Tests/README.md#live-validation-for-new-bundled-book-sources)

## v4.6.0 书源生态全面进化版（原生 JSONPath 引擎、40 实测精选源、活跃仓库订阅与正文净化/分类发现）

- **⚡ 原生 JSONPath API 解析引擎 (`LegadoJSONPath`)**：完整支持 `$.data.list[*]`、`@json:`、`$..key`、`{{$.field}}` 模板拼装与分页，贯通搜索、详情、目录与正文全链路，彻底解锁社区高速 JSON 接口书源（响应快、无网页广告乱码）。
- **📚 内置书源清死换血扩容至 40 源**：实网清理原有失效/重复站点，从 GitHub 2026 活跃验活库经过 **搜书 → 目录 → 正文** 三段实测补入新源，内置 **2 个毫秒级 JSON API 极速源**与 **29 个带分类发现的站点**，支持非破坏性平滑升级。
- **🌐 2026 活跃 GitHub 仓库一键订阅 & 健康度智能调度**：导入中心升级内置 `tickmao 每日严格验活源`、`XIU2 精品主力源 (aoaostar 镜像)`、`YCK 墨辰`、`Yiove 星辰` 等精选直链与 **「自动跳过不支持规则」** 开关；新增 `SourceHealthTracker` 响应耗时与成败统计，搜书/换源自动优先调度高速健康源。
- **✨ 全局正文净化规则 & 书源分类发现频道**：新增可开关/自定义/一键导入「乌云净化」JSON 的**全局正文净化中心**（带防 ReDoS 与防误删熔断）；激活书源自带 `exploreUrl`，在「探索 · 书海」可直接按书源浏览玄幻、都市、言情、完本与排行榜。

---

## 📦 最新版本下载 (`v4.6.0` 书源生态全面进化版)

前往 [GitHub Releases v4.6.0](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/tag/v4.6.0) 下载：

| 安装包 | 适用场景 |
| :--- | :--- |
| [LegadoReader-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v4.6.0/LegadoReader-unsigned.ipa) | 标准 iPhone 版（云卷） |
| [LegadoReader-iPhoneDuo-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v4.6.0/LegadoReader-iPhoneDuo-unsigned.ipa) | Duo 版（云卷 Duo）：内屏横展时双页对开阅读，外屏及内屏竖立自动回到单页 |

---

## ✨ 核心功能全景

### 1. 📖 沉浸式排版、正文净化与 TextKit 分页
- **6 款东方美学背景主题**：`羊皮卷`、`宣纸白`、`竹林绿`、`樱花粉`、`暮光灰`、`曜石黑`，配合宋韵宣纸鎏金 2.0 全站视觉与日/夜双尺寸水墨壁纸。
- **3 种字体排版与自由字号行距**：支持 `书宋衬线`、`系统黑体`、`温润圆体`，字号（`14pt ~ 30pt`）与行距（`4pt ~ 20pt`）实时无级调节，支持窄窗口 / 宽窗口独立记忆。
- **3 种翻页模式**：`上下滚动`、`左右翻页`、`Duo 双页书本`（内屏横展自动左右双页对开，左页 $2k+1$ + 纸页折痕书脊 + 右页 $2k+2$）。
- **智能段落重排与全局正文净化**：支持 **原文 / 繁转简 / 简转繁** 实时转换、可导入 Legado 正文净化规则（防广告/水印/零宽字符 + 防误删熔断）、阅读防息屏常亮与底部时间/电量微栏。

### 2. 📱 iPhone Duo 双屏与外屏适配
- 严格区分外屏竖屏（含非对称右侧安全区满宽避让）、内屏竖立与内屏横展双页对开，尺寸改变时同帧恢复精确阅读段落与字符偏移。
- 目录侧栏可收起，界面前景严格遵循安全区域，水墨宣纸/曜石背景全幅延展。
- 使用 Xcode 27.1 / iOS 27.1 SDK 构建并在 CI 中自动校验双包 `Info.plist` 元数据与 SDK 版本。

### 3. 🎧 真人情感神经网络语音听书 & 锁屏后台续航
- **10 位微软 Edge Neural 高表现力主播 + 多角色剧场分角**：支持「旁白 + 男女对话」自动分角与动态情绪调音，内置 `Sec-MS-GEC v2` 动态令牌与时钟校准，搭配百度在线与本地高音质 Siri 语音三级兜底。
- **双段超前预合成 + 锁屏连续跨章**：支持锁屏/灵动岛媒体控制、拔耳机自动暂停、书架一键「续听」与底部迷你听书胶囊栏。

### 4. 📍 精确续读、下拉追更、书源生态与全量备份
- **书架下拉追更 + 朱砂「更新」印章**：并发检测连载藏书新章节，点开阅读自动消隐。
- **起点 + 纵横实时新书热榜 + 书源分类发现 + 健康度并发搜书**：首字联想、琅琊展台前三甲、`exploreUrl` 分类书城、按健康度/延迟优先调度书源、换源自动按章节名对齐。
- **四档并发离线缓存 + 完整分页目录 + 全量 JSON 备份恢复**：断网秒开已缓存书籍与目录，导出/导入完整书架、进度、书源与设置。

---

## 🛠️ 项目结构

```text
LegadoReader-iOS/
├── .github/workflows/build.yml          # GitHub Actions 云端自动构建与双模拟器测试/发布工作流
├── project.yml                          # XcodeGen 工程配置文件 (v4.6.0, Build 52)
├── scripts/update_app_sources.py        # 全能签 / 轻松签 / AltStore 双软件源自动更新脚本
├── Resources/
│   ├── Info.plist                       # 应用名称「云卷」、后台音频权限、多窗口 Scene 配置
│   ├── default_sources.json             # 40 个三段实测精选内置 Legado 书源规则（含 JSON API 极速源）
│   └── Assets.xcassets/                 # 宣纸朱砂印「云」AppIcon、日/夜双尺寸水墨宣纸壁纸与书房徽标
└── Sources/
    ├── App/
    │   ├── LegadoReaderApp.swift        # App 入口
    │   └── ContentView.swift            # 主 Tab 导航、我的 · 书房、书源引擎与全量备份恢复
    ├── Models/
    │   ├── AppDesignSystem.swift        # 宋韵宣纸鎏金 2.0 色板、描金角花框、书架立体搁板与水墨背景
    │   ├── Book.swift / Chapter.swift / BookSource.swift
    │   └── ReaderTheme.swift            # 六色纸张主题、翻页模式、3D 书封组件
    ├── Engine/                          # HTML/JSONPath 解析、表达式沙盒、健康度调度、正文净化、分类发现、听书与安全缓存
    └── Views/
        ├── Bookshelf/BookshelfView.swift
        ├── Search/SearchView.swift & SourceExploreSheet.swift & BookDetailView.swift
        ├── Reader/ReaderView.swift & ReaderSettingsSheet.swift & ChapterListView.swift & ChangeSourceSheet.swift
        └── Sources/SourceManagerView.swift & ImportSourceSheet.swift & PurifyRulesSheet.swift
```

---

## 📲 安装到 iPhone / iPhone Duo 指南

由于未签名 `.ipa` 安装包需签名后装入 iOS 设备，推荐以下任一方式：

1. **TrollStore（巨魔商店，永久免签）**：
   - 将下载的 `LegadoReader-unsigned.ipa`（或 `LegadoReader-iPhoneDuo-unsigned.ipa`）发送至手机，使用 TrollStore 打开即可一键永久安装。
2. **Sideloadly / AltStore / 爱思助手（无需越狱，支持所有 iOS 版本）**：
   - 在电脑端打开 [Sideloadly](https://sideloadly.io/)，连接手机，拖入 `.ipa` 文件并输入 Apple ID 即可自动签名安装。
3. **全能签 / 轻松签 (ESign) / AltStore 软件源自动检测更新（推荐，免 Wi-Fi 传包、覆盖升级保留数据）**：
   - 在签名工具的「软件源」中添加下方对应版本的 JSON 订阅地址（发版后由 GitHub Actions 自动同步最新版本与日志）；保持默认 Bundle ID (`com.qunquanrui.LegadoReader`) 与同一证书签名即可**直接覆盖安装，无需删除旧版**：
     - **iPhone Duo 专享版源（云卷 Duo）**：`https://raw.githubusercontent.com/qunquanrui-coder/LegadoReader-iOS/main/apps-duo.json`
     - **标准 iPhone 版源（云卷）**：`https://raw.githubusercontent.com/qunquanrui-coder/LegadoReader-iOS/main/apps.json`

---

## ⚖️ 免责与开源声明

1. **工具性质与内容免责**：本项目仅为纯本地网页解析与排版阅读工具（类似专用浏览器），软件本身**不存储、不托管、不制作任何小说文本或音频内容**。检索与阅读所得内容均实时来自用户启用或导入的第三方公开站点，相关内容版权及法律责任归原网站及原作者所有，与本项目及开发者无关；请支持正版阅读，下载体验后请于 24 小时内删除。
2. **无担保声明**：本软件按「原样（AS IS）」免费开源提供，仅供个人 iOS / SwiftUI 技术学习与交流使用，开发者不对软件的适用性、稳定性或因使用本软件产生的任何直接或间接损失承担责任。
3. **开源协议与防倒卖声明**：本项目基于 **[GPL-3.0 许可证](LICENSE)** 开源发布。严禁任何个人或组织将本项目闭源套壳、植入付费墙/广告倒卖或违规打包上架商业应用商店；任何基于本项目的修改与二次分发必须严格遵守 `GPL-3.0` 协议，完整保留原作者版权声明并开源全部衍生代码。
