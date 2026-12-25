<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" height="96" alt="云卷 App Icon" />
</p>

<h1 align="center">云卷 · LegadoReader-iOS</h1>

<p align="center">
  原生 SwiftUI + CoreText 打造的 iOS / iPhone Duo 自适应阅读器
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-iOS%2016.0%2B-4F46E5?style=flat-square" alt="Platform" />
  <img src="https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square" alt="Swift" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-Non--Commercial-0D9488?style=flat-square" alt="License" />
  </a>
</p>

---

## 简介

**云卷（LegadoReader-iOS）** 是一款基于 Swift 5.9、SwiftUI 与 CoreText 开发的个人阅读客户端，单一通用包自动适配普通 iPhone 单页与 iPhone Duo 折叠双页对开排版。支持本地 `.txt` / `.epub` 导入阅读、自定义书源规则解析、正文净化、语音听书与 WebDAV 同步。

## 构建工程

项目使用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 管理 Xcode 工程：

```bash
brew install xcodegen
xcodegen generate
open LegadoReader.xcodeproj
```

## 许可与免责

- 本项目仅提供客户端解析与本地阅读能力，不存储、不提供任何图书或音频内容。
- 本项目代码及构建产物仅限**个人学习与非商业使用**，禁止任何形式的商业用途、收费分发、倒卖安装包或套壳上架应用商店，详见 [LICENSE](LICENSE)。软件按「原样（AS IS）」提供，不附带任何明示或暗示担保。
- 内置圆体字形采用 [Resource Han Rounded CN](https://github.com/CyanoHao/Resource-Han-Rounded)（SIL OFL 1.1）；第三方依赖遵循其各自原有许可协议。
