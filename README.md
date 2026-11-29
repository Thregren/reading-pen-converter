# 点读包转换

在 macOS 和 Windows 上离线互转 **🐛 BNL** 和 **小时候的🐸 BNF** 点读包。macOS 版还可以把支持的 BNL 游戏包转换成 **A8S NOB**，保留原书的游戏入口和答题点读码。

| 用途 | macOS | Windows |
| --- | --- | --- |
| BNF v11 ↔ BNL 模式 2 音频转换 | 支持文件夹批量转换 | 支持文件夹批量转换 |
| BNL 游戏包 → A8S NOB | 内置制包，支持部分题库 | — |

## macOS 快速开始

需要 **macOS 14 或更新版本**。App 是通用二进制，适用于 Apple 芯片（arm64）和 64 位 Intel（x86_64）Mac。从 [GitHub Releases](https://github.com/Thregren/reading-pen-converter/releases/latest) 下载 `ReadingPenConverter-macOS-universal.zip`，解压后打开「点读包转换」。当前构建使用本地临时签名，尚未经过 Apple 公证。

- **拖入文件夹**。App 自动扫描并转换其中的点读包，每个结果保存到原文件旁。
- **拖入单个或多个点读包**。也可以点击“选择点读包”，然后选一个输出位置。

App 自动识别格式和转换方向，使用内置模板转换音频包。识别到支持的游戏包时会生成 A8S 游戏包。转换结果旁会生成一份 `.conversion.json` 报告。

## Windows 快速开始

选择 x64（Intel、AMD）或 ARM64 便携版 ZIP，完整解压后双击 `ReadingPenConverter.exe`。从文件资源管理器拖入整个文件夹即可原地转换。拖入单个或多个 `.bnf`、`.bnl` 文件时，可以选择输出位置。ZIP 内含运行库和目标模板。 [下载 Windows 版](https://github.com/Thregren/reading-pen-converter/releases/latest)

转换在本机完成，原始文件保持原样。App 会检查输出目录里同格式包的注册范围，发现冲突时会提示。笔内已有包、其他目录和设备缓存需要另行核对。

## 批量转换

**拖入整个文件夹**即可转换其中的 BNF 和 BNL，包括子文件夹。转换立即开始，结果和报告直接存到各源文件旁。损坏、格式不支持或遇到点读码冲突的点读包会被跳过，其余文件继续转换。完成后可以查看每个跳过原因。重复拖入时，App 会用转换报告核对已有结果，避免把输出包再转一次。

只选择或拖入多个点读包时，可以统一选择输出文件夹。音频版遇到同名文件时会自动编号。A8S 游戏包使用开书码作为文件名。

BNL 转 BNF 时，如果遇到截断的 MP3，App 会在同一本书的完整录音中查找相同的字节，并按 MP3 帧边界恢复片段。转换报告会记录修复的录音、来源和受影响的点读码。找不到可靠匹配时，App 会提示媒体编号和引用它的点读码。

## 转换会保留什么？

App 从源包读取数值点读码、播放列表和 MP3 音频，按原数值点读码重建目标格式的索引和音频，然后回读新包核对对应关系。

- **保留**有效音频点的原数值点读码及对应音频。当前使用固定的目标模板，输出新包会继承模板的部分身份字段。
- **简化**已识别的系统控制和部分非音频事件。BNF 转 BNL 时，轮换或随机播放会变成固定列表。转换报告会记录相关变化，遇到超出支持范围的命令，转换会报错。
- **按原码写出**。同一纸面位置必须在目标笔上产生可命中新包的编号，才能播出对应音频。在目标笔上使用原书前，请先试点实际纸面。

| 样本 | 方向 | 文件级验证 |
| --- | --- | --- |
| 《GoGo 默认卡－儿歌》 | BNF → BNL | 原有的 1 个有效音频码保持一致 |
| 《Who Did That》 | BNL → BNF | 原有的 99 个有效音频码逐个一致 |

## A8S 游戏包（macOS）

从 v0.5.0 起，macOS App 内置 Swift NOB 写入器，安装 App 后即可转换游戏包，无需另外安装 Wine、Python 或官方 DLL。

1. 把游戏 BNL 拖入 App 并选择输出位置，或直接拖入含游戏包的文件夹。每本书会生成一个数字命名的 `.nob` 和一份报告。
2. 按平时导入 NOB 的方式装到 A8S，保留数字文件名。在原书上选书后试点原游戏按钮。两本书共用游戏入口码时，先逐本装笔核对。

目前覆盖 v103 规则下的 GX B 模式 2、类型 30 题库。App 从源包读取题库和点位来识别入口，支持自动出题和点图选题。报告会列出开书码、保留的入口和转换限制。默认模式的音频随包转换，通用答错提示沿用首题录音。原语言切换和部分游戏参数仍有差异。

在官方播放器中验证了 DQY、地图和 Peekaboo 样本的游戏入口、判对错和续题，覆盖 Peekaboo 的 105 个点图选题点。中国地图保留了全部 32 题和 3,957 个有音频的普通点位。只出现在题库里的答题码在游戏中按原码判定，游戏外保持静音。实体笔的开书、原纸面读码和多本同装行为仍需验证。

```sh
./dist/penconvert inspect "书名.bnl"
./dist/penconvert convert-bnl-to-a8s "书名.bnl" "已存在的输出文件夹"
```

`inspect` 的 `gameEntries` 字段列出题数、入口和识别依据。Windows 和 macOS 的音频版转换报告也可包含 `sourceGameEntries`，音频版用于普通点读。

## 从源码构建

macOS 构建需要 Swift 6 工具链、用于打包的 Python 3，以及经过验证的 BNF v11 单组和 BNL 模式 2 音频模板。源码仓库不含模板原文件，可用下列环境变量指定本地路径。BNL 编解码组件已内置兼容表，构建音频转换功能无需原始固件。

```sh
PENCONVERT_TEMPLATE_BNF="/path/to/target.bnf" \
PENCONVERT_TEMPLATE_BNL="/path/to/target.bnl" ./scripts/build.sh
swift test
```

构建脚本会为两种架构编译并合并 App 和命令行工具。构建后，可从 `dist/` 打开 App 或运行命令行工具。直接运行 `./dist/penconvert` 可查看命令列表，其中包括包检查、目录转换、音频提取和 BNL 重封包。

```sh
./dist/penconvert convert-folder "./dist/点读包转换.app/Contents/Resources" "/path/to/books"
```

在 Windows 上构建时，使用与目标架构一致的 Swift 工具链、Visual Studio C++ 工具和 .NET 10 SDK。打包脚本默认输出到 `dist/windows/`。

```powershell
./scripts/build-windows.ps1 -TemplateBnf 'C:\templates\target.bnf' -TemplateBnl 'C:\templates\target.bnl'
```

| 路径 | 用途 |
| --- | --- |
| [Sources/PenMac](Sources/PenMac) | SwiftUI 界面、Finder 拖放与保存流程 |
| [Windows](Windows) | Windows Forms 界面、文件资源管理器拖放与保存流程 |
| [Sources/PenCore](Sources/PenCore) | 格式解析、转换、回读校验和码段冲突检查 |
| [Sources/PenCLI](Sources/PenCLI) | 命令行入口 |
| [scripts/a8s](scripts/a8s) | 官方制包库对照工具 |
| [Tests/PenCoreTests](Tests/PenCoreTests) | 解析、写出和冲突检查测试 |
