## 云卷 v6.1.1 · 双向同步 LWW 墓碑闭环与全链路红队收官

本次 `v6.1.1`（Build 67）针对 `v6.1.0` 发版前红队深度复审及多轮交叉验证发现的全部高/中/低危边界问题完成彻底收口，确保单设备与多设备 WebDAV 同步、安全边界、有界 JS 解析与阅读页悬浮菜单交互全面稳定。

## 本版变化
- **WebDAV 双向同步 LWW 墓碑与全路径一致性（高危闭环）**：
  - 将 `SyncTombstoneStore` 升级为 **LWW-Element-Set**（`deletedAt` + `revivedAt` + 书本级联笔记删除标记 `cascadeBookmarks`/`cascadeHighlights`），彻底解决单设备与多设备下「删除 → 重新导入书源 / 重加订阅 / 恢复内置净化规则 / 补充内置源 / 撤销整理与重置 / 手动恢复本地备份 → 智能双向同步」被云端旧墓碑静默误删的问题。
  - 修复双设备「一删一读」冲突时存活书籍的级联书签/划线保留逻辑，同时确保用户早前单独删除的笔记不会误复活；修复书源完整重置后旧自定义源复活、跨设备删源清理订阅归属及订阅静默刷新不复活已删源。
  - 损坏写锁保护进一步加固：远端空备份无法解锁时原子早退不污染 `UserDefaults`、不误删本地笔记、不推进 `lastSyncedAt`；`smartSync` 仅在合并与上传均完成后才更新同步时间；同步写入改用并发安全 `merge` 避免覆盖并发墓碑；`remoteFileName` 过滤路径穿越字符。
- **网络凭证与订阅安全加固（高危闭环）**：
  - HTTP 30x 重定向严格按 RFC 6454 同源规则（`scheme + host + port`）剥离 `Authorization` 头，避免 WebDAV Basic Auth 泄露至同主域其他子域或端口；`isSameCookieDomain` 禁止 `www.`/`m.` 剥离退化至 `github.io`、`com.cn`、`co.uk`、`blogspot.com`、`r2.dev` 等多标签公共/托管后缀。
  - 扩展敏感鉴权头识别（覆盖 `X-Access-Token`、`Session`、`ApiKey`、`Proxy-Authorization` 等）；旧订阅迁移认领改用全字段严格规则比对（含 `bookSourceType`、`replaceRegex`、`nextTocUrl` 等）并增加跨订阅互斥及 `await` 后实时状态重查防 TOCTOU。
- **本地书迁移、TTS 归属、有界 JS 引擎与阅读页悬浮菜单完善**：
  - 恢复旧版无 `local|` 前缀备份后当次立即完成本地书书签/批注键迁移，无需重启；修复同名同作者本地书与在线书共存时的 TTS 归属判定与 `lastReadBookId` 回退匹配；净化规则删光后恢复备份不再误复活默认规则，无 ID 规则改用 SHA256 确定性稳定 ID。
  - 修复有界 JS 引擎 4 处边界：无分号换行后行首正则字面量识别、嵌套反引号模板与内联 `{{...}}` URL 模板状态栈解析（带标签循环防死循环）、转义花括号正则 `/\{.*?\}/` 放行、以及 `regexReplace` 改用 `NSMutableString` 避免 `\r\n` 拆分误报预算超限。
  - 完善阅读页自绘「更多」弹层细节：点击顶栏书签或底栏任意操作自动收起弹层、旋转/折叠切换自动收起、外层显式限高防矮屏/横屏展开子菜单压住底栏、增大 Duo 外屏与顶栏安全间距。
- **回归测试补齐**：新增 [Tests/V611RedTeamRegressionTests.swift](Tests/V611RedTeamRegressionTests.swift) 覆盖全部 LWW 墓碑、双端删读冲突、损坏空同步守卫、严格同源重定向、订阅互斥与有界 JS 边界用例。
