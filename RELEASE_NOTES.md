# 云卷 v4.6.3 · 修复书籍详情页宽屏头图高度撑爆布局的问题

发布日期：2026-12-13

## 本版变化

1. **🛠️ 修复书籍详情页头图背景撑高卡片导致大面积空白的问题 (`BookDetailView`)**：
   - 将详情页封面氛围晕染 `AsyncImage` 从 `ZStack` 同级子节点移入 `Color.clear.overlay { ... }.clipped()` 背景层，确保卡片高度严格由封面与书名信息行决定，彻底根治在 iPhone Duo 宽屏展开或高分辨率封面下头图高度被撑爆、将操作按钮与目录挤出屏幕的问题。
   - 顺带全库审计了所有 `scaledToFill` / `.fill` 图片渲染点，确认其余位置均已严格约束边界。

## 测试与边界

- 在 GitHub Actions 的 iPhone Duo 与标准 iPhone 模拟器上分别运行完整单元测试与 `SettingsSafetyUITests`，并产出双版本未签名 IPA。

## 升级与下载

覆盖安装即可，保留书架、书源、阅读进度、缓存和原有偏好。

- `LegadoReader-unsigned.ipa`：标准 iPhone 版（云卷）。
- `LegadoReader-iPhoneDuo-unsigned.ipa`：iPhone Duo 折叠双屏专享版（云卷 Duo）。

两个包均未签名，按原有方式签名安装。
