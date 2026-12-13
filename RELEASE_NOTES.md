# 云卷 v4.5.0 · 品牌焕新「云卷」· 宋韵宣纸鎏金 2.0 视觉重构 & 全库三路审计修复

发布日期：2026-12-13

## 本版变化

1. **🏮 品牌焕新为「云卷」与「宣纸朱砂印 · 云」全新图标 (`AppIcon` & `Assets.xcassets`)**：
   - 应用正式更名为 **「云卷」**（Duo 折叠双屏版显示 **「云卷 Duo」**），寓意「云卷云舒 · 展卷听书」；保持 Bundle ID `com.qunquanrui.LegadoReader` 不变，同证书可直接覆盖升级并无损保留全部藏书、进度与书源。
   - 启用全新 **1024px 宣纸朱砂印「云」** 东方美学应用图标，并补齐 **曜石描金夜间水墨双尺寸壁纸**（外屏 2:3 + 内屏 4:3），日间暖宣纸与夜间曜石描金山水无缝呼应。
2. **🎨 宋韵宣纸鎏金 2.0 全站 UI 重构 (`AppDesignSystem` / `BookshelfView` / `SearchView` / `BookDetailView` / `ReaderView` / `SourceManagerView` / `ContentView`)**：
   - **书架立体搁板与描金角花框**：Hero「正在品读」卡加入宋韵双线描金内框与角花装饰；宫格书架每行下方增加自适应玉石/曜石立体书架搁板与柔和落影（自动适配外屏 3 列与内屏展开多列）。
   - **探索「琅琊展台」与详情晕染头图**：热榜 Top-3 升级为 NO.2 左、NO.1 居中抬升鎏金皇冠、NO.3 右青瓷的阶梯领奖台；书籍详情页新增封面色彩氛围晕染头图与古籍题记引言装饰。
   - **阅读器书卷质感与书房铭牌**：章首新增朱砂卷次微印与细铜横饰线，优化 Duo 双页中缝纸页折痕书脊；「我的 · 书房」升级为云卷实景徽标铭牌卡与软底矿物色图标徽章，并校准暗黑模式全部主按钮与角标对比度至 WCAG AA 标准。
3. **🛡️ 全项目三路专项审计与高/中危缺陷修复**：
   - **存储与解析引擎**：新增 `CachePathSafety`（SHA-256 哈希超长/含非法字符 `bookId`），根治长中文书名触发 APFS 255 字节 `ENAMETOOLONG` 静默缓存失败与路径穿越风险；修复 `BookRecommendationEngine.liveBooks` 并发数据竞争、`BoundedSourceExpression` 中文大数溢出与「第一百十章」解析、以及 `LegadoParser` `@css:` / `//meta[@property=...]` / `<js>` 内 `||` 与分页目录误裁问题。
   - **阅读器、Duo 双屏与剧场听书**：修复听书段落切换间暂停/打断导致复读旧段卡死、锁屏跨章保活被提前中止、`EdgeNeuralTTS` WebSocket 取消泄漏与时钟偏移竞争、耳机拔出未自动暂停、快速连翻页回弹、换源旧目录残留、以及底部听书条与阅读 HUD 重叠问题。
   - **UI 生命周期与发版流水线**：修复详情页目录弹窗选章跳转冲突、换源返回旧状态回写覆盖缓存、非主线程 `@Published` 发布、`BookCoverView` 封面网格溢出，并强化 CI 打包对 `CFBundleDisplayName` / `Bundle ID` / 双版本场景配置的自动化校验。

## 测试与边界

- 隔离 `CacheIdentityTests` 避免污染共享 `StorageManager.shared`，并新增超长中文书名缓存安全、路径穿越防护与中文大数解析回归单元测试。
- 强化 `SettingsSafetyUITests` 在窄外屏下的双向滚动定位，完整保留全部自动化测试标识符与书源重置/撤销保护链路。
- 在 GitHub Actions 的 iPhone Duo 与标准 iPhone 模拟器上分别运行完整单元测试与 UI 测试，并产出双版本未签名 IPA。

## 升级与下载

覆盖安装即可，保留书架、书源、阅读进度、缓存和原有偏好。

- `LegadoReader-unsigned.ipa`：标准 iPhone 版（云卷）。
- `LegadoReader-iPhoneDuo-unsigned.ipa`：iPhone Duo 折叠双屏专享版（云卷 Duo）。

两个包均未签名，按原有方式签名安装。
