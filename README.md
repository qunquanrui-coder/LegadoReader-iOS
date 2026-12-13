# 云卷 (LegadoReader-iOS) 📚

![Platform](https://img.shields.io/badge/Platform-iOS%2016.0%2B-indigo)
![Swift](https://img.shields.io/badge/Swift-5.9-orange)
![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20CoreText-purple)
![Edition](https://img.shields.io/badge/Edition-iPhone%20%26%20iPhone%20Duo-blue)
![Release](https://img.shields.io/badge/Release-v4.5.0-brightgreen)
![License](https://img.shields.io/badge/License-GPL--3.0-teal)

**云卷 (LegadoReader-iOS)**（原名风读）是一款使用纯原生 **Swift + SwiftUI** 打造的宋韵宣纸鎏金美学 iOS 小说阅读器，支持部分 **开源阅读（Legado 3.0）** 书源规则（支持 HTML/CSS 与受限白名单表达式求值；JSONPath、JavaScript 搜索列表、混合 CSS/JS 搜索列表及完整 Android Java 桥接暂不支持），同时提供 **标准 iPhone 通用版（云卷）** 与 **iPhone Duo 折叠双屏专享版（云卷 Duo）** 两个独立安装包。

内置书源可在书源中心离线补充规则。升级只追加首次出现的内置地址，保留已有规则、启用状态和此前删掉的旧源。书源可用性会随网络和时间变化。[新书源验收方法](Tests/README.md#live-validation-for-new-bundled-book-sources)

网文测试分支新增独步小说、言情小说阁、夜天连和万相书城，均通过原生搜索、目录和正文抽查。规则从 [shidahuilang/shuyuan-bak 的规则快照](https://github.com/shidahuilang/shuyuan-bak/blob/3ccc651a249ba453eff238762d16f78d09dcea10/good.json) 筛选，附 [GPL-3.0 许可](Resources/CuratedWebNovelSources-LICENSE.txt)。

得奇小说网 `.org` 地址从 [yuyuan-cc/shuyuan 的规则快照](https://github.com/yuyuan-cc/shuyuan/blob/42a188f41ae55d79dc1a2ee3a160f2410633282e/all.json) 找到，抽查《噩梦使徒》时读取了两页目录和第 1283 章的六页正文。

## v4.5.0 宋韵宣纸鎏金 2.0 典藏版（品牌焕新「云卷」、全站美学重构与三路全库审计修复）

- **🏮 品牌焕新「云卷」与「宣纸朱砂印 · 云」全新图标**：应用正式更名为 **云卷**（Duo 版 **云卷 Duo**），启用定制 1024px 宣纸朱砂印图标并补齐 **曜石描金夜间水墨双尺寸壁纸**（外屏 2:3 + 内屏 4:3），Bundle ID 保持 `com.qunquanrui.LegadoReader` 不变支持直接覆盖升级。
- **🎨 宋韵宣纸鎏金 2.0 全站 UI 重构**：书架新增**立体玉石/曜石搁板**与 Hero「正在品读」**双线描金角花框**；探索热榜升级为**「琅琊展台」NO.1 居中抬升阶梯领奖台**；书籍详情页新增**封面氛围晕染头图**与题记引言饰线；阅读器章首加入朱砂卷次微印、优化 Duo 中缝书脊折痕并统一暗黑模式 AA 对比度。
- **🛡️ 核心引擎与缓存全库审计加固**：新增 `CachePathSafety` 解决长中文书名超 255 字节静默缓存失败与路径穿越风险；修复热榜字典数据竞争、`@css:`/`//meta[@property=...]`/`<js>` 规则解析、中文大数溢出及跨页目录误裁问题。
- **🎧 剧场听书、Duo 双屏与交互稳定性升级**：修复听书段落切换间暂停卡死、锁屏跨章保活中止、`EdgeNeuralTTS` 取消泄漏、拔耳机未暂停、连翻回弹、详情页目录选章跳转冲突及底部听书条与 HUD 重叠问题。

---

## 📦 最新版本下载 (`v4.5.0` 宋韵宣纸鎏金 2.0 典藏版)

前往 [GitHub Releases v4.5.0](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/tag/v4.5.0) 下载：

| 安装包 | 适用场景 |
| :--- | :--- |
| [LegadoReader-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v4.5.0/LegadoReader-unsigned.ipa) | 标准 iPhone 版（云卷） |
| [LegadoReader-iPhoneDuo-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v4.5.0/LegadoReader-iPhoneDuo-unsigned.ipa) | Duo 版（云卷 Duo）：内屏横展时双页对开阅读，外屏及内屏竖立自动回到单页 |

---

## ✨ 核心功能全景

### 1. 📖 沉浸式排版与 TextKit 分页
- **6 款东方美学背景主题**：`羊皮卷`、`宣纸白`、`竹林绿`、`樱花粉`、`暮光灰`、`曜石黑`。
- **3 种字体排版与自由字号行距**：支持 `书宋衬线`、`系统黑体`、`温润圆体`，字号（`14pt ~ 30pt`）与行距（`4pt ~ 20pt`）实时无级调节，支持窄窗口 / 宽窗口独立记忆。
- **3 种翻页模式**：
  - `上下滚动`：丝滑长卷阅读，段落级可视锚点实时追踪。
  - `左右翻页`：基于安全阅读区域与共享 TextKit 字体测量，超长段落按完整字符跨页。
  - `Duo 双页书本`：内屏横展自动左右双页对开（左页 $2k+1$ + 可选纸页折痕书脊 + 右页 $2k+2$），翻一次翻两页。
- **智能段落重排与文本净化**：支持 **原文 / 繁转简 / 简转繁** 实时转换、自定义去广告净化词条、阅读防息屏常亮与全屏底栏时间/电量微指示。

### 2. 📱 iPhone Duo 双屏与外屏适配
- 严格区分外屏竖屏（含非对称右侧安全区满宽避让）、内屏竖立与内屏横展双页对开，尺寸改变时同帧恢复精确阅读段落与字符偏移。
- 目录侧栏可收起，界面前景严格遵循安全区域，水墨宣纸/曜石背景全幅延展。
- 使用 Xcode 27.1 / iOS 27.1 SDK 构建并在 CI 中自动校验双包 `Info.plist` 元数据与 SDK 版本。

### 3. 🎧 真人情感神经网络语音听书 & 锁屏后台续航
- **10 位微软 Edge Neural 高表现力主播 + 多角色剧场分角**：支持「旁白 + 男女对话」自动分角与动态情绪调音，内置 `Sec-MS-GEC v2` 动态令牌与时钟校准，搭配百度在线与本地高音质 Siri 语音三级兜底。
- **双段超前预合成 + 锁屏连续跨章**：支持锁屏/灵动岛媒体控制、拔耳机自动暂停、书架一键「续听」与底部迷你听书胶囊栏。

### 4. 📍 精确续读、下拉追更、实时热榜与全量备份
- **书架下拉追更 + 朱砂「更新」印章**：并发检测连载藏书新章节，点开阅读自动消隐。
- **起点 + 纵横实时新书热榜 + 6 级相关度并发搜书**：首字联想、琅琊展台前三甲、换源自动按章节名对齐。
- **四档并发离线缓存 + 完整分页目录 + 全量 JSON 备份恢复**：断网秒开已缓存书籍与目录，导出/导入完整书架、进度、书源与设置。

---

## 🛠️ 项目结构

```text
LegadoReader-iOS/
├── .github/workflows/build.yml          # GitHub Actions 云端自动构建与双模拟器测试/发布工作流
├── project.yml                          # XcodeGen 工程配置文件 (v4.5.0, Build 51)
├── scripts/update_app_sources.py        # 全能签 / 轻松签 / AltStore 双软件源自动更新脚本
├── Resources/
│   ├── Info.plist                       # 应用名称「云卷」、后台音频权限、多窗口 Scene 配置
│   ├── default_sources.json             # 25 个精选内置 Legado 书源规则
│   └── Assets.xcassets/                 # 宣纸朱砂印「云」AppIcon、日/夜双尺寸水墨宣纸壁纸与书房徽标
└── Sources/
    ├── App/
    │   ├── LegadoReaderApp.swift        # App 入口
    │   └── ContentView.swift            # 主 Tab 导航、我的 · 书房、书源引擎与全量备份恢复
    ├── Models/
    │   ├── AppDesignSystem.swift        # 宋韵宣纸鎏金 2.0 色板、描金角花框、书架立体搁板与水墨背景
    │   ├── Book.swift / Chapter.swift / BookSource.swift
    │   └── ReaderTheme.swift            # 六色纸张主题、翻页模式、3D 书封组件
    ├── Engine/                          # 解析器、受限表达式引擎、并发搜书、分页、听书、安全缓存与存储
    └── Views/
        ├── Bookshelf/BookshelfView.swift
        ├── Search/SearchView.swift & BookDetailView.swift
        ├── Reader/ReaderView.swift & ReaderSettingsSheet.swift & ChapterListView.swift & ChangeSourceSheet.swift
        └── Sources/SourceManagerView.swift & ImportSourceSheet.swift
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
