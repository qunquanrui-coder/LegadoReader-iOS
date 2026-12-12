# 风读 v4.3.1 · iPhone Duo 内外屏对开双页精准适配修复

发布日期：2026-12-02

## 本版变化

1. **📖 修复外屏小屏幕偶发双页预览与内屏竖立误触发双页 (`ReaderLayoutPolicy.presentation`)**：
   - 收紧双页书本对开（`.spread`）几何判定：必须同时满足 **横展书本比例（`width > height * 1.05`）**、**阅读区宽度 `>= max(660, 双栏最小字宽 + 书脊)`** 与 **阅读区高度 `>= 450pt`**。
   - **内屏竖立时自动单页**：当展开内屏旋转为竖立握持（宽小于或接近高）时不再触发左右对开双页，仅在内屏横展（左右书本对开姿态）时启用双页阅读。
   - **外屏彻底杜绝双页**：外屏无论竖握或侧躺倾斜触发横屏旋转（高度不足），均严格保持单页排版，不再误入双页预览。
2. **⚡ 修复合盖切回外屏或切章时的视口异步竞态 (`ReaderView`)**：
   - 新增容器级实时视口追踪 `latestViewportSize`（即使处于章节加载态也持续同步当前真实屏幕尺寸），消除切章完成瞬间仍沿用旧内屏尺寸排版的残影。
   - 进出双页对开模式（`.spread` <-> 单页）改为同帧同步切换并自动收起双屏侧栏目录，彻底消除合盖回外屏时异步重排被取消导致卡在双页模式的偶发问题。

## 测试与边界

- 新增 `testOuterCoverScreenPortraitAndTiltedLandscapeNeverTriggerSpread` 与 `testInnerScreenUprightPortraitStaysSinglePageUntilRotatedToBookLandscape` 回归单测。
- 在 GitHub Actions 的 iPhone Duo 与普通 iPhone 模拟器上分别运行完整单元测试与 UI 自动化测试套件，并构建校验两个未签名 IPA。

## 升级与下载

覆盖安装即可，保留书架、书源、阅读进度、缓存和原有偏好。

- `LegadoReader-unsigned.ipa`：标准 iPhone 版。
- `LegadoReader-iPhoneDuo-unsigned.ipa`：Duo 版。

两个包均未签名，按原有方式签名安装。
