## 云卷 v6.1.0 · 安全审计收口、JS 规则兼容扩展与架构模块化

本次 `v6.1.0`（Build 66）彻底修复 `v6.0.1` 代码审计发现的全部高危与中低危边界问题，同时同步补齐有界 JS 规则兼容能力、`ReaderView` 模块化拆分与双机型核心 UI 回归测试。

## 本版变化
- **安全与同步审计项彻底修复**：
  - **旧订阅所有权隔离与精细化保护（H-1 / M-5）**：引入订阅 `ownershipVersion` 机制，旧版订阅首次刷新按空名单安全重建（仅新增或无覆盖认领规则完全一致的源，并在刷新前自动保存可撤销快照）；普通 `User-Agent`/`Referer` 书源可正常跟随订阅更新，仅含 `Cookie`/`Authorization`/`Token` 的鉴权书源严格保护并在结果文案展示保护跳过数。
  - **WebDAV 双向同步删除墓碑与损坏写锁拦截（H-2 / M-1 / L-1）**：新增 `SyncTombstoneStore` 持久化并随备份同步书籍、书源、订阅、净化规则、书签与批注的删除记录（含防孤儿笔记机制），智能双向同步不再复活已删除内容；本地损坏写锁期间禁止上传覆盖云端备份；WebDAV 独立长超时会话 + 20 MB 上传校验，并兼容坚果云未建目录返回 `409` 的首次自动同步。
  - **严格 Cookie 主机绑定与多跳重定向保护（M-3）**：移除手写公共后缀猜测，仅允许书源主机及合法子域（屏蔽 `github.io`/`workers.dev`/`vercel.app` 等跨租户共享）且禁止 HTTPS → HTTP 降级发送 Cookie；多跳 30x 重定向全程对照原始书源域名剥离 `Cookie`/`Authorization`。
  - **本地书进度与书签完全隔离（M-4）**：本地导入书籍采用独立 `local|` 命名空间，与同名网络书的阅读进度、章节标题、书签与批注彻底隔离，启动时幂等迁移旧本地记录。
  - **净化规则精准防误杀与零宽字符快速通道（M-2 / L-2）**：收紧静态 ReDoS 检测，放行 `(?:\s*\n)+`、`(?:<[^>]*>)+` 等常见合法规则而继续拦截 `(a+)+$`、`((a+))+$`；启动时不再静默删除用户正则规则，仅在运行时跳过并在列表标注“因性能风险停用”；零宽防盗字符采用无上限 `UnicodeScalar` 快速通道且不误触正文熔断。
  - **细节完善（L-3 ~ L-7）**：本地 TXT 支持 Big5 繁体自动识别解码；新增「在线搜索联想」隐私开关；阅读页自绘更多弹层补充无障碍逃逸动作；`project.yml` 精确锁定 `SwiftSoup 2.9.6`；`.gitignore` 忽略导出的 `custom_sources*.json`。
- **有界 JS 白名单兼容能力大扩展**：
  - 在严格保留无循环、无 `eval`/任意函数及 AST/求值深度与时间预算上限的前提下，新增多行换行自动分号（ASI）、`if / else if / else` 分支块、模板字符串 `` `${...}` ``、对象字面量 `{...}`、复合赋值（`+=`/`-=`/`*=`）、可选链 `?.` 与空值合并 `??`、`Date.now()`、`Object.keys/values/entries`、`encodeURIComponent`/`atob`/`btoa`、正则 `s` 标记与 `.test()`、原生数组 `slice`/`reverse`/`includes`/`concat`/`flat`、以及 `java.hexEncodeToString`/`hexDecodeToString`/`sha256`/`timeFormat`/`log` 等高频安全能力。
- **核心架构模块化与双机型 UI 回归**：
  - 将 3355 行的 `ReaderView.swift` 按职责拆分为 `ReaderView.swift`、`ReaderView+ReadingCanvas.swift`、`ReaderView+TTS.swift`、`ReaderView+HUD.swift` 与 `ReaderView+Lifecycle.swift` 5 个清晰模块。
  - 新增 `Tests/V610AuditAndCompatibilityTests.swift`（覆盖全部审计项、EPUB 80 MB 预算与扩展 JS 语法）及 `UITests/CoreFlowUITests.swift`（覆盖四主标签导航、离线阅读器 HUD、右上角自绘更多弹层不折叠与目录切章），并在 CI 中对 iPhone Duo 与普通 iPhone 双模拟器同步执行单元与 UI 回归测试。
