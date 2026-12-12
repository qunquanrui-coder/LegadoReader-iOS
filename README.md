# 风读 (LegadoReader-iOS) 📚

![Platform](https://img.shields.io/badge/Platform-iOS%2016.0%2B-indigo)
![Swift](https://img.shields.io/badge/Swift-5.9-orange)
![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20CoreText-purple)
![Edition](https://img.shields.io/badge/Edition-iPhone%20%26%20iPhone%20Duo-blue)
![Release](https://img.shields.io/badge/Release-v4.3.1-brightgreen)
![License](https://img.shields.io/badge/License-GPL--3.0-teal)

**风读 (LegadoReader-iOS)** 是一款使用纯原生 **Swift + SwiftUI** 打造的 iOS 小说阅读器，支持部分 **开源阅读（Legado 3.0）** 书源规则（支持 HTML/CSS 与受限白名单表达式求值；JSONPath、JavaScript 搜索列表、混合 CSS/JS 搜索列表及完整 Android Java 桥接暂不支持），同时提供 **标准 iPhone 通用版** 与 **iPhone Duo 折叠双屏专享版** 两个独立安装包。

内置书源可在书源中心离线补充规则。升级只追加首次出现的内置地址，保留已有规则、启用状态和此前删掉的旧源。书源可用性会随网络和时间变化。[新书源验收方法](Tests/README.md#live-validation-for-new-bundled-book-sources)

网文测试分支新增独步小说、言情小说阁、夜天连和万相书城，均通过风读原生搜索、目录和正文抽查。规则从 [shidahuilang/shuyuan-bak 的规则快照](https://github.com/shidahuilang/shuyuan-bak/blob/3ccc651a249ba453eff238762d16f78d09dcea10/good.json) 筛选，附 [GPL-3.0 许可](Resources/CuratedWebNovelSources-LICENSE.txt)。

得奇小说网 `.org` 地址从 [yuyuan-cc/shuyuan 的规则快照](https://github.com/yuyuan-cc/shuyuan/blob/42a188f41ae55d79dc1a2ee3a160f2410633282e/all.json) 找到。风读按公开网页编写了适配规则，抽查《噩梦使徒》时读取了两页目录和第 1283 章的六页正文。

## v4.3.1 自用典藏完备版（Duo 内外屏双页精准判定修复、下拉追更、一键续听与实时热榜）

- **📱 Duo 内外屏双页精准判定修复 (`ReaderLayoutPolicy` & `ReaderView`)**：双页书本对开严格限定在**内屏横展（宽大于高且宽高充足）**姿态；修复外屏小屏幕（含侧拿倾斜横屏与合盖切章瞬间）偶发双页预览及内屏竖立时误触发双页的问题。
- **🔔 书架下拉追更与朱砂「更新」印章 (`checkBookshelfUpdates`)**：下拉书架或点击右上角「追更」即可并发检测全部连载藏书的最新章节，有新章节自动点亮朱砂红「更新」角标，点开阅读即消隐。
- **🎧 书架一键「续听」与 10 主播多角色剧场听书**：顶部「正在品读」卡片新增独立「续听」按钮，长按任意藏书可「立即听书」，支持「旁白 + 男女对话」自动分角与动态情绪调音。
- **🔥 起点 + 纵横在线实时新书热榜 (`BookRecommendationEngine`)**：自动拉取实时月票榜、热销榜与潜力新书榜（附真实高清封面与热度值），支持一键刷新与前三名皇冠高光展台。
- **🕯️ 东方宣纸金墨视觉与沉浸阅读细节**：自适应宣纸/玄墨底色、线装描金藏书签书封、阅读防息屏常亮开关、全屏底栏实时时间与电量微指示、章首古典题记分隔线及 25 个内置书源非破坏自动升级。

---

## 📦 最新版本下载 (`v4.3.1` 自用典藏完备版)

前往 [GitHub Releases v4.3.1](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/tag/v4.3.1) 下载：

| 安装包 | 适用场景 |
| :--- | :--- |
| [LegadoReader-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v4.3.1/LegadoReader-unsigned.ipa) | 标准 iPhone 版 |
| [LegadoReader-iPhoneDuo-unsigned.ipa](https://github.com/qunquanrui-coder/LegadoReader-iOS/releases/download/v4.3.1/LegadoReader-iPhoneDuo-unsigned.ipa) | Duo 版：内屏横展时双页对开阅读，外屏及内屏竖立自动回到单页 |


---

## ✨ 核心功能全景

### 1. 📖 沉浸式排版与 TextKit 分页
- **6 款东方美学背景主题**：`羊皮卷`、`宣纸白`、`竹林绿`、`樱花粉`、`暮光灰`、`曜石黑`。
- **3 种字体排版与自由字号行距**：支持 `书宋衬线`、`系统黑体`、`温润圆体`，字号（`14pt ~ 30pt`）与行距（`4pt ~ 20pt`）实时无级调节。
- **3 种翻页模式**：
  - `上下滚动`：丝滑长卷阅读，段落级可视锚点实时追踪。
  - `左右翻页`：基于安全阅读区域与共享 TextKit 字体测量，超长段落按完整字符跨页。
  - `Duo 双页书本`：左右双页对开（左页 $2k+1$ + 中轴书脊 + 右页 $2k+2$），翻一次翻两页。
- **智能段落重排与文本净化**：
  - 自动识别 HTML `<br>`、`</p>`、`&nbsp;`、双全角空格 `\u{3000}\u{3000}`，并对无换行粘连长章节按句末标点与对话引号智能分段，每段自动首行缩进两字符。
  - 支持 **原文 / 繁转简 / 简转繁** 实时转换，支持自定义去广告净化词条。

### 2. 📱 Duo 窗口适配
- 按当前窗口可用宽高选择单页或双页，支持外屏、内屏和系统多任务窗口。
- 尺寸改变时恢复同一章节的阅读段落；双页内用段落和字符偏移定位页面。
- 目录侧栏可收起；书脊装饰可选。界面前景遵循系统安全区域，背景可延伸到边缘。
- 使用 iOS 27.1 SDK 构建，并检查 IPA 中实际记录的 SDK；不以版本名称代替 SDK 验证。

### 3. 🎧 真人情感神经网络语音听书 & 锁屏后台无损续航
- **10 位微软 Edge Neural 高表现力主播 + 多角色剧场分角**：
  - 支持 `云希`、`云夏`、`晓晓`、`晓伊`、`云健`、`云扬`、`晓北`、`晓妮`、`晓臻`、`云哲` 共 10 位特色音色；支持 **「旁白 + 男女对话」多角色剧场模式** 与 **小说语境智能情绪调音**。
  - 内置 `Sec-MS-GEC v2` (`CS64-SHA256`) 动态安全令牌生成与服务端 `Date` 时钟偏移自动校准，搭配 **百度在线神经网络语音** 与 **iOS 本地高音质 Siri 语音** 三级自动容灾降级。
- **双段超前预合成队列**：朗读当前段落时，后台自动并发预合成后续 **2 个段落** 的 MP3 音频流，段落切换零等待。
- **锁屏后台连续朗读 + 灵动岛/锁屏控制中心 + 书架底部迷你播放条**：
  - 声明系统级 `UIBackgroundModes: [audio, fetch, processing]` 权限，配合内存级静音 PCM 循环保活引擎与 `UIBackgroundTask` 双重守护，手机息屏锁屏后可通宵连续朗读并自动跨章节续播。
  - 接入 `MPNowPlayingInfoCenter` 与 `MPRemoteCommandCenter`，锁屏界面与灵动岛实时显示书名、章节与段落进度，支持锁屏或 AirPods 耳机直接控制暂停/继续/上一段/下一段。
  - 听书时退回书架，语音引擎自动接管跨章续读，并在书架底部浮现 **「迷你听书播放条」**。
- **听书与阅读状态强一致**：切书、切章、目录跳章前会先停止旧播放，再在新正文上重新开始；段落回调带「当前书 + 当前章」校验，避免把 A 书的朗读进度写进 B 书，也避免切章后音频与页面错位。

### 4. 📍 精确到「第几章·第几段」的续读记忆与智能目录
- **章节 + 段落双层持久化定位**：基于 `LazyVStack` 实时追踪屏幕顶部可见段落序号，退出小说或重启 App 后再次打开，自动跳回上次退出的 **精确章节与精确段落**（带顶部定位提示胶囊）。
- **书架「最近阅读」实时动态置顶**：点开任意小说或翻页阅读时，自动将其置顶并实时刷新书架顶部的「最近阅读」大卡片。
- **目录弹窗秒跳当前章节**：在阅读器内点击「目录」，弹窗打开瞬间自动滚动并居中高亮当前正在阅读的章节，提供 **「当前」一键定位**、**「正序/倒序」一键切换**、章节关键词检索及 **`已缓存`** 绿标提示。

### 5. 🔍 多源并发搜书、相关度智能排序与无感换源对齐
- **6 路并发检索 + 6 级相关度评分排序**：结果按 `书名完全一致 (1000分)` -> `作者完全一致 (850分)` -> `书名前缀匹配 (700分)` -> `书名包含关键词 (500分)` -> `作者包含关键词` 实时重排，最符合搜索要求的小说永远排在第一位。
- **首字实时联想 + 热门分类榜单**：输入首字即刻触发全网书名/作者自动补全建议，探索页内置热搜风云榜、玄幻仙侠、都市言情、科幻悬疑、历史武侠五大榜单。
- **换源自动清旧缓存 + 按章节标题智能对齐**：切换书源时自动清理旧站点缓存，并通过章节标题归一化匹配算法在新目录中自动对齐到同名章节，解决不同网站因「请假条/感言」导致目录序号偏移串章的问题。

### 6. 💾 四档高速并发缓存、JS 书源引擎与全量数据备份恢复
- **四档 6 路并发离线缓存**：阅读器顶部与书籍详情页支持 **「缓存后 30 章」**、**「缓存后 100 章」**、**「缓存后续全部章节」** 与 **「全本完整缓存」**，缓存存储在 `Library/Application Support/NovelCache_v4_complete` 并自动标记 `isExcludedFromBackup = true`，不占 iCloud 空间。
- **分页目录完整抓取**：兼容 Legado `ruleToc.nextTocUrl`（选择器 / `@js:` / `text.下一页` 等）及 `rel=next` / 分页容器「下一页」启发式，跨页按规范化 URL 去重、防 URL 环、限制最大页数并统一重建章节序号；只有跟完全部可发现的下一页才标记为完整目录，否则保存可用部分并提示「目录可能不完整」。
- **目录持久化 + 断网打开**：章节目录（标题 / 正文 URL / 完整性标记）与正文缓存一并保存，断网重开已缓存书籍无需再联网拉目录；目录记录绑定 `bookId + 书源 URL + 书籍 URL`，换源或换书自动失效，旧站点的章节不会串进来。
- **目录刷新保护**：后台刷新若未完整抓取，保留原完整目录，绝不用残缺结果覆盖（避免 1000 章被 100 章替换、进度被回退）；详情页换源会取消旧请求并按书源身份丢弃过期结果，旧书源目录不会污染新书源缓存。
- **备份恢复不回退进度**：书架、位置表与章节标题采用统一的「较新者胜」恢复规则（时间优先，同时间比章节号），旧备份不会把已读到的新章节覆盖回旧位置。
- **内置受限表达式引擎 (`LegadoJSEngine` / `BoundedSourceExpression`)**：在公开 iOS SDK 下安全解析含 `@js:`、` <js>...</js> ` 及 `{{...}}` 的书源字段与 URL 表达式（支持 `java.encodeURI`、`java.base64Encode/Decode`、`java.md5Encode`、按请求隔离的 `java.put/get` 等桥接函数，带步数与时间预算保护）。
- **全量数据备份与恢复（防丢失）**：在「我的 -> 数据备份与恢复」中支持 **导出完整备份 `.json` 文件**、**复制备份到剪贴板**、**从剪贴板恢复**、**从文件导入恢复**，一次性备份全部书架藏书、章节+段落阅读进度、书源与阅读设置。

---

## 🛠️ 项目结构

```text
LegadoReader-iOS/
├── .github/workflows/build.yml          # GitHub Actions 云端自动构建双版本 IPA 工作流
├── project.yml                          # XcodeGen 工程配置文件 (v4.3.1, Build 49)
├── Resources/
│   ├── Info.plist                       # 后台音频权限、多窗口 Scene Manifest、动态版本号配置
│   ├── default_sources.json             # 随应用提供的 Legado 书源规则
│   └── Assets.xcassets/                 # 东方水墨书卷 AppIcon 与应用静态资源
└── Sources/
    ├── App/
    │   ├── LegadoReaderApp.swift        # App 入口
    │   └── ContentView.swift            # 主 Tab 导航、阅读偏好设置、全量数据备份与恢复、缓存管理
    ├── Models/
    │   ├── Book.swift                   # 书籍与章节+段落阅读进度模型
    │   ├── Chapter.swift                # 章节目录模型
    │   ├── BookSource.swift             # Legado 3.0 书源规则模型与容错解码器
    │   └── ReaderTheme.swift            # 主题色板、翻页模式 (含 Duo 双页)、简繁转换、3D 书封组件
    ├── Engine/
    │   ├── LegadoParser.swift           # CSS/XPath/Regex 规则解析器、正文智能分段与去广告引擎
    │   ├── LegadoJSEngine.swift         # 基于 JavaScriptCore 的 @js: / <js> 书源脚本执行引擎
    │   ├── ChapterTextFormatter.swift   # 公共正文分段器与换源章节标题智能匹配算法
    │   ├── TocCache.swift               # 章节目录持久化（断网打开、完整性标记、换源自动失效）
    │   ├── NetworkManager.swift         # UTF-8/GB18030 自动解码网络层与搜索模板渲染
    │   ├── EdgeNeuralTTS.swift          # 微软 Edge 神经网络语音 WebSocket 引擎 (Sec-MS-GEC v2) + 百度兜底
    │   ├── SpeechSynthesizerManager.swift # 语音听书控制器、静音流锁屏保活、灵动岛/锁屏控制、后台脱离续读
    │   └── StorageManager.swift         # 书架最近阅读追踪、段落坐标映射、离线缓存/目录、备份恢复合并规则
    └── Views/
        ├── Bookshelf/
        │   └── BookshelfView.swift      # 书架主页、最近阅读动态卡片、内外屏自适应网格、底部迷你听书吧
        ├── Search/
        │   ├── SearchView.swift         # 多源并发搜索、6 级相关性排序、首字实时联想、热门分类榜单
        │   └── BookDetailView.swift     # 书籍详情、一键全本离线缓存、目录预览与换源
        ├── Reader/
        │   ├── ReaderView.swift         # 核心阅读器 (上下滚动 / CoreText 测量左右翻页 / Duo 双页对开 & 左屏目录)
        │   ├── ChapterListView.swift    # 目录弹窗 (打开秒跳当前章节、正序/倒序切换、缓存状态标记)
        │   ├── ReaderSettingsSheet.swift # 字体/行距/主题/简繁/净化/Duo 双页开关面板
        │   └── ChangeSourceSheet.swift  # 多书源并发比对与一键换源面板
        └── Sources/
            └── SourceManagerView.swift  # 书源管理、一键网络导入 (XIU2 / 3000+ 书源) 与剪贴板导入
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
     - **iPhone Duo 专享版源**：`https://raw.githubusercontent.com/qunquanrui-coder/LegadoReader-iOS/main/apps-duo.json`
     - **标准 iPhone 版源**：`https://raw.githubusercontent.com/qunquanrui-coder/LegadoReader-iOS/main/apps.json`

---

## ⚖️ 免责与开源声明

1. **工具性质与内容免责**：本项目仅为纯本地网页解析与排版阅读工具（类似专用浏览器），软件本身**不存储、不托管、不制作任何小说文本或音频内容**。检索与阅读所得内容均实时来自用户启用或导入的第三方公开站点，相关内容版权及法律责任归原网站及原作者所有，与本项目及开发者无关；请支持正版阅读，下载体验后请于 24 小时内删除。
2. **无担保声明**：本软件按「原样（AS IS）」免费开源提供，仅供个人 iOS / SwiftUI 技术学习与交流使用，开发者不对软件的适用性、稳定性或因使用本软件产生的任何直接或间接损失承担责任。
3. **开源协议与防倒卖声明**：本项目基于 **[GPL-3.0 许可证](LICENSE)** 开源发布。严禁任何个人或组织将本项目闭源套壳、植入付费墙/广告倒卖或违规打包上架商业应用商店；任何基于本项目的修改与二次分发必须严格遵守 `GPL-3.0` 协议，完整保留原作者版权声明并开源全部衍生代码。
