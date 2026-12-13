# 云卷 v4.6.0 · 原生 JSONPath 引擎、40 实测精选书源、活跃仓库订阅 & 全局净化与分类发现

发布日期：2026-12-13

## 本版变化

1. **⚡ 原生 JSONPath 解析引擎（`LegadoJSONPath`）**：
   - 新增零外部依赖、有界递归的原生 `JSONPath` 求值器，完整支持 `$.data.list[*]`、`@json:`、`$..key`、`{{$.field}}` 模板拼装、数组切片、正则替换与尾随安全表达式。
   - 贯通 **搜书 → 书籍详情 (`ruleBookInfo.init` / `tocUrl`) → 目录 (`ruleToc` / `nextTocUrl`) → 正文 (`ruleContent` / `nextContentUrl`)** 全链路，彻底解锁社区高速 JSON API 书源，并修复纯文本 CDN 章节 `@js:result` 被包裹 HTML 的问题。
2. **📚 内置书源清死去重 + 三段实网验活扩容至 40 源（`default_sources.json`）**：
   - 实网探活清理原有 8 个失效/拦截源与重复站点，保留 16 个高活老源，并从 GitHub 2026 活跃验活库（`tickmao/Novel`）经过 **搜书 → 完整目录 → 真实正文** 三段实测精选补入 24 个新源（含 **2 个毫秒级 JSON API 极速源**与 **29 个支持分类发现的站点**）。
   - 延续非破坏性内置书源升级机制，自动保留用户自定义书源与启停状态。
3. **🌐 2026 活跃开源书源仓库一键导入 & 健康度智能调度（`ImportSourceSheet` / `SourceHealthTracker`）**：
   - 升级导入中心内置分层精选直链：`tickmao 每日严格验活源 (~397 源)`、`XIU2 精品主力源 (aoaostar 国内镜像)`、`YCK 墨辰小说源 (~267 源)`、`Yiove 星辰小说源 (~714 源)` 与备用全量合集。
   - 新增 **「自动跳过引擎暂不支持的规则」** 开关（默认开启），防止不兼容重脚本源污染书源列表。
   - 新增 `SourceHealthTracker` 轻量级响应耗时与成败统计，搜书与换源自动优先调度高速 JSON API 与健康快源，连续失败源自动降权至队列末尾。
4. **✨ 全局正文净化规则 & 书源「分类发现」书城（`PurifyRuleEngine` / `SourceExploreEngine`）**：
   - 新增 **正文净化规则中心**（支持开关/自定义/一键导入「乌云净化」Legado JSON 规则），内置 6 条高精度防盗/水印/零宽字符规则，并配备防 ReDoS 校验与单条规则防误删熔断保护。
   - 激活书源自带的 `exploreUrl`（兼容 `标题::链接` 与 JSON 数组两种 Legado 格式），在「探索 · 书海」新增 **「书源分类」** 书城面板，按书源直逛玄幻、都市、言情、完本与排行榜。

## 测试与边界

- 新增 `SourceEcosystemTests`，完整覆盖 JSONPath 搜索/目录/多页正文全链路、纯文本 `@js:result`、导入智能过滤、健康度优先调度、正文净化防误伤熔断与 `exploreUrl` 双格式解析回归测试。
- 在 GitHub Actions 的 iPhone Duo 与标准 iPhone 模拟器上分别运行完整单元测试与 `SettingsSafetyUITests`，并产出双版本未签名 IPA。

## 升级与下载

覆盖安装即可，保留书架、书源、阅读进度、缓存和原有偏好。

- `LegadoReader-unsigned.ipa`：标准 iPhone 版（云卷）。
- `LegadoReader-iPhoneDuo-unsigned.ipa`：iPhone Duo 折叠双屏专享版（云卷 Duo）。

两个包均未签名，按原有方式签名安装。
