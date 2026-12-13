# 云卷 v4.6.1 · 修复大书源库下「书源分类」卡死与 Liquid Glass 按钮渲染

发布日期：2026-12-13

## 本版变化

1. **⚡ 根治「书源分类」在 300+ 大书源库下主线程卡死 (`SourceExploreSheet` / `SourceExploreEngine` / `LegadoJSEngine`)**：
   - 预编译 `LegadoJSEngine` 内部正则并增加无脚本/无模板快速路径，消除大批量书源校验时数万次重复 `NSRegularExpression` 编译开销。
   - `SourceExploreEngine.explorableSources` 改为首条命中即短路判定，避免遍历全部书源的数万条 `exploreUrl` 分类项。
   - `SourceExploreSheet` 全面改为后台 `Task.detached` 异步准备书源列表、横向分类与书源标签全面切换为 `LazyHStack` 懒加载，并新增书源快速筛选搜索框，394+ 书源下秒开零卡顿。
2. **🎨 优化「探索 · 书海」右上角「书源分类」导航按钮适配 (`SearchView`)**：
   - 将探索页的分类书源数量统计移至后台 `.task` 异步计算，不再阻塞视图刷新。
   - 移除导航栏按钮内冗余双层胶囊底色，避免在 iOS 27 Liquid Glass 导航栏点击高亮时出现空白遮罩。

## 测试与边界

- 在 `SourceEcosystemTests` 新增 400 书源 × 40 分类的批量扫描性能与 `limit` 回归测试。
- 在 GitHub Actions 的 iPhone Duo 与标准 iPhone 模拟器上分别运行完整单元测试与 `SettingsSafetyUITests`，并产出双版本未签名 IPA。

## 升级与下载

覆盖安装即可，保留书架、书源、阅读进度、缓存和原有偏好。

- `LegadoReader-unsigned.ipa`：标准 iPhone 版（云卷）。
- `LegadoReader-iPhoneDuo-unsigned.ipa`：iPhone Duo 折叠双屏专享版（云卷 Duo）。

两个包均未签名，按原有方式签名安装。
