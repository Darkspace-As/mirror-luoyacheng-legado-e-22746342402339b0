<div align="center">

<img src="ios/Branding/ReaderIcon.webp" width="96" alt="阅读">

# 阅读

iPhone 与 iPad 上的原生阅读器。兼容 Legado 书源。  
不内置书源，也不提供正文。

</div>

默认分支是 `legado-E-iOS`。日常开发只在这个分支上进行。

## 用来做什么

导入你有权使用的书源，搜索，打开目录，阅读，换源，加入书架。也可以不导入书源，直接读本地 TXT 和 EPUB。

阅读时从「界面」进入「字体与排版」。面板缩短后，正文留在上方。改字体、字号、行距、段距时，正在看的文章会立刻重排。

已保存的章节可以导出。在阅读菜单里选择 TXT 或 EPUB。缺的章节会跳过并计数，不会把整次导出弄失败。一章都没有时不生成文件。

| 能力 | 状态 |
| --- | --- |
| 书源导入、搜索、目录、正文、换源 | 已接入。真实书源尚未在这台环境验收 |
| 书架、发现、订阅 | 已接入 |
| 本地 TXT / EPUB | 已接入。复杂排版和超大文件仍有限制 |
| 字体、字号、行距、段距即时作用到正文 | 已接入。未在真机录屏 |
| 导出 TXT / EPUB | 已接入，缺章会跳过。未在真机保存文件 |
| 离线下载、书签、净化、朗读 | 已接入。断网和后台续传未验收 |
| 原生 Liquid Glass | iOS 26 及以上走系统能力。更旧系统使用系统材质。未在真机复验 |

没有真机截图或录屏的项目，不能当成已经验收。

## 仓库怎么放

| 路径 | 内容 |
| --- | --- |
| [ios/](ios/) | 正在使用的 iOS 应用：界面、书源、阅读、测试 |
| [app/](app/) · [modules/](modules/) | 安卓「阅读」原版，只作行为参考，不改 iOS 的界面结构 |
| [AGENTS.md](AGENTS.md) | 产品与交互的最高约束 |
| [docs/](docs/) | 设计规范、验收和路线 |
| [ios/docs/](ios/docs/) | 已确认的界面和阅读体验 |

源码目录不搬。Xcode 和 Gradle 都按这些路径构建。

## 在 Mac 上打开

需要 macOS、Xcode、XcodeGen。最低系统是 iOS 17。

```bash
git clone https://github.com/Darkspace-As/mirror-luoyacheng-legado-e-22746342402339b0.git
cd mirror-luoyacheng-legado-e-22746342402339b0/ios
brew install xcodegen
bash scripts/generate-project.sh
open Reader.xcodeproj
```

`ios/` 里执行 `swift test` 跑核心模块测试。界面是否可用，以 iPhone 或 iPad 上的实际运行为准。

请只导入和阅读你有权访问的内容。
