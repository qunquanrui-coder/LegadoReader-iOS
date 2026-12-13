# 云卷 v4.6.2 · Nano Banana 工作室级高清原画视觉全面升级（图标、夜间玄墨鎏金壁纸与实景材质按钮）

发布日期：2026-12-13

## 本版变化

1. **🏮 全新 Nano Banana 高清手绘「宣纸朱砂印 · 云」AppIcon 与书房徽标 (`Assets.xcassets`)**：
   - 将程序合成图标全面替换为 **Nano Banana 工作室级 1024px 高清原画**：手工桑皮宣纸肌理、水墨远山祥云、鎏金包角线装立体古籍、垂落朱砂丝绸书签与温润寿山石刻「云」印，同步更新「我的 · 书房」实景徽标。
2. **🌙 夜间模式升级为 Nano Banana 独立手绘「玄墨鎏金」双尺寸高清壁纸**：
   - 独立绘制 **外屏 2:3**（`ShelfPaperBackdropCompactDark`）与 **Duo 内屏 4:3**（`ShelfPaperBackdropWideDark`）宋画黑漆描金水墨青竹远山原画，深邃哑光黑绢底保留极佳卡片对比度，不再由日间壁纸调色生成。
3. **✨ 全站按钮升级为高清实景鎏金丝绸 & 手工宣纸材质 (`AppDesignSystem`)**：
   - 新增 Nano Banana 高清无缝材质贴图 `ButtonGildedSurface`（古铜鎏金拉丝丝绸）与 `ButtonPaperSurface`（宋韵手工宣纸云锦），构建 `OrientalGildedButtonSurface`、`OrientalPaperButtonSurface` 与 `OrientalTactilePressStyle` 触感按压动效。
   - 全面升级书架「继续阅读 / 续听」、探索「搜索 / 刷新榜单 / 分类胶囊」、详情「立即阅读 / 加入书架 / 缓存」、书源中心「测试搜索并排序 / 补充内置源 / 筛选胶囊」及分类发现页核心按钮的精致高光倒角与质感表现。

## 测试与边界

- 校验 `Assets.xcassets` 全部新增与更新图片集尺寸、无 Alpha 通道规范及无 BOM `Contents.json` 完整性。
- 在 GitHub Actions 的 iPhone Duo 与标准 iPhone 模拟器上分别运行完整单元测试与 `SettingsSafetyUITests`，并产出双版本未签名 IPA。

## 升级与下载

覆盖安装即可，保留书架、书源、阅读进度、缓存和原有偏好。

- `LegadoReader-unsigned.ipa`：标准 iPhone 版（云卷）。
- `LegadoReader-iPhoneDuo-unsigned.ipa`：iPhone Duo 折叠双屏专享版（云卷 Duo）。

两个包均未签名，按原有方式签名安装。
