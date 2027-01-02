<p align="center">
  <img src="assets/AppIcon.png" width="112" alt="点读包转换应用图标">
</p>

# 点读包转换

把已有的点读包转成另一支笔能读取的格式，也可以把多本书合成一个宝宝巴士 G3 点读包。支持 macOS 和 Windows，识别、转换和音频校验都在本机完成。

[下载正式版](#下载与安装) · [第一次转换](#第一次转换) · [支持的格式](#支持的格式) · [命令行与构建](docs/cli.md) · [反馈问题](https://github.com/Thregren/reading-pen-converter/issues)

## 下载与安装

| 你的电脑 | 下载最新版 | 解压后打开 |
| --- | --- | --- |
| macOS 14 或更高版本，Apple 芯片或 Intel | [macOS 通用版](https://github.com/Thregren/reading-pen-converter/releases/latest/download/ReadingPenConverter-macOS-universal.zip) | `点读包转换.app` |
| Windows，Intel 或 AMD 64 位 | [Windows x64](https://github.com/Thregren/reading-pen-converter/releases/latest/download/ReadingPenConverter-windows-x64.zip) | `ReadingPenConverter.exe` |
| Windows，ARM64 处理器 | [Windows ARM64](https://github.com/Thregren/reading-pen-converter/releases/latest/download/ReadingPenConverter-windows-arm64.zip) | `ReadingPenConverter.exe` |

Windows 请完整解压，保留程序旁的运行库和 `Resources` 文件夹。macOS 版采用本地临时签名，尚未经过 Apple 公证。可用 [SHA-256 校验值](https://github.com/Thregren/reading-pen-converter/releases/latest/download/SHA256SUMS.txt) 核对下载文件。

**[v0.11.1](https://github.com/Thregren/reading-pen-converter/releases/tag/v0.11.1)** 可定位毛毛虫 BNL 播放表中的空媒体引用，并汇总同目录多个冲突包的独有点位。详见[空槽处理](docs/formats.md#毛毛虫-bnl-播放表引用空媒体槽)和[码段冲突排查](docs/formats.md#毛毛虫-bnl-注册范围重叠)。

## 第一次转换

以毛毛虫绘本转宝宝巴士 G3 为例，先拿一本书试读。

1. **添加原书。** 解压后，把 `.bnl` 文件拖进窗口。核对识别出的品牌、格式和点位数。拖入文件夹时，可以先从列表移除不想转换的书。
2. **选择目标笔。** 选「宝宝巴士 G3（BNF v11）」。普通点读先保留默认设置，书号留空，无需另找模板。
3. **生成新包。** 选择电脑上的空目录，点击「开始转换」。成功后会看到 `.bnf` 文件、同名的 `.conversion.json` 报告和本批次的日志。
4. **复制到笔里。** 先备份笔内文件。只复制 `.bnf` 到原有可用点读包所在位置，保留文件名末尾的 `_114_书号.bnf`。试一下选书，再点读开头、中间和末尾几页。

> 回读通过表示程序能读回生成的文件。不同品牌可能把同一个纸面位置读成不同的码，选书、播放和联网行为仍需真笔验证。遇到码值差异，请看[实测码表与跨品牌转换](docs/formats.md#跨品牌转换)。

## 支持的格式

版本号指点读包的文件布局。同一扩展名可能对应多种布局，请先核对识别结果和目标笔型号。

| 品牌与格式 | 方向 | 支持的内容 | 写出要求 |
| --- | --- | --- | --- |
| 毛毛虫 BNL | 导入、写出 | v103 模式 2 的正文、音频和播放列表 | 已核验的 The Journey 原始模板头，正式版内置 |
| 宝宝巴士 G3（BNF v11） | 导入、写出 | 普通点读、低于 100000 的正文码及稀疏码段 | 内置 G3 头部，无需外部模板。书号可留空 |
| 学而思 / 摩比 XES | **仅导入** | 兼容 BNF v11 的 .xes 文件，普通音频和播放列表 | — |
| 通用 BNF v11 | 导入、写出 | 顺序、轮换及已识别的随机播放 | 单组模板，正式版内置。正文码至少为 100000 |
| BNF v10 | 导入、写出 | 低位码布局的普通音频点 | 原生 v10 模板，正文码 1–99997，顺序播放 |
| 小猴皮皮 / 小鸡球球 BNL / BXL | 导入、写出 | Ver03 普通音频、空码和错序目录，保留原生数据 | 原包可切换 BNL / BXL。重建正文需 Ver03 模板，每码一段 MP3 |
| 小蝌蚪 A8S NOB | 导入、写出 | V3 普通点读、封面、轮换、部分旧版短索引包 | 开书码。保留毛毛虫互动时另选「保留游戏与听写」 |
| 小蝌蚪 T6 NOD | 导入、写出 | V1 普通内容，每码最多四段主音轨 | 同机型 NOD 模板和可用书号 |
| 开放 NOD | 导入、写出 | 实验性 V1 开书模式，每码一段音频 | 已知封面码和本地书号 |
| 宝宝巴士 GMV | 导入、写出 | 01.00.00 模式 0 和 1 的普通音频点 | 同机型 GMV 模板和可用书号。读取时也可指定源模板 |
| 小达人 DAB v2 / v3 | 导入、写出 | 正文、封面、v3 双音轨轮换 | 已知封面码，正文码 1–56000，v2 单轨，v3 双槽 |
| 小达人 DAR / DAS | 导入、写出 | 已安装的 DAB v2/v3 或 UNB v2 布局 | 目标笔的同格式安装包作模板，正文码位须匹配 |
| 小达人普通 UNB v2 | 导入、写出 | 正文、单音轨或双音轨轮换 | 原厂普通 v2 模板，可重建稀疏码表 |
| 小叶子 CIT | **仅导入** | 已验证双槽布局的普通音频点 | — |
| 通用中间包 `.penpkg` | 导入、写出 | 点读码、音频、顺序、封面、书号和部分原生数据 | 无需模板，可直接保存并重复导出 |

青葫芦导入和宝宝巴士 G4 写出仍待验证。更多细节见[模板、实测码表和机型排查](docs/formats.md#跨品牌转换)。

## 宝宝巴士 G3 的三个常用设置

打开「转换选项」即可调整。G3 使用 `.bnf`，选择「宝宝巴士 GMV」会要求另一种模板。

| 想做什么 | 怎么设置 | 需要注意 |
| --- | --- | --- |
| 逐本转换或合订 | 「合订书名」留空会逐本输出。添加至少两本书并填入书名即可合订。 | 同码点的音频顺序和播放方式须一致。合订包和原分册请分开安装。 |
| 节省空间 | 「音频质量」默认保持原音质。可选 96、64 或 48 kbps，人声可先试 64 kbps。 | 有损压缩请保留原包。程序跳过低码率音频，压缩后未变小也会保留原音频。 |
| 修改书号 | 导入本工具生成的 G3 包，填写未占用的书号，保持原音质，其他选项留空，另存到空目录。 | 仅改文件名不会改变内部书号。自动分配从 742–900 中避开同目录已识别的占用值，还需核对笔内书号。 |

G3 合订时，程序在最大的点读码空隙处分段，正文最多分两段。100 万行的限制按两段实际占用的目录行数计算，段内空位也占一行。文件头仍登记从最小到最大点读码的整个范围。即使两本书的音频点位不同，注册范围也可能重叠，请核对笔内已有的点读包。

G3 压缩、CIT 中的 PCM WAV 转码以及 Mac 上的 PIYO 混合声道转换需要带 `libmp3lame` 的 FFmpeg。macOS 可用 `brew install ffmpeg` 安装，Windows 请把 `ffmpeg.exe` 所在目录加入 `PATH` 后重启应用。程序不会自动下载编码器。

## 常见问题

**为什么提示「允许降级」？**

目标笔可能无法保留源书的轮换、游戏、封面或其他行为。先看提示，确认接受后再勾选。转换后查看报告中的 `changes` 和 `sourceLimitations`。

**为什么有些书放进了「单独安装」？**

程序发现注册码段冲突，或无法排除与现有包的冲突。请保留两份文件，检查报告中的 `notes`。码段重叠时，新包仍可能有独有录音。[如何核对重码和空位](docs/formats.md#毛毛虫-bnl-注册范围重叠)

**回读通过，笔却找不到书、删包或串读怎么办？**

先单独安装一本，核对文件名、书号、封面码和纸面实测码。[按机型排查](docs/formats.md#回读通过后笔上仍删包或无法选书) 后仍有问题，请[提交 Issue](https://github.com/Thregren/reading-pen-converter/issues/new)，附机型、固件、源格式、目标格式和报错。分享日志前请隐去本地路径、设备编号和个人信息。

## 更多用法

- [格式对照、实机记录与模板要求](docs/formats.md)
- [批量脚本、从 MP3 制书和源码构建](docs/cli.md)
- [版本记录与历史下载](https://github.com/Thregren/reading-pen-converter/releases)

## 致谢

特别感谢 [@Sorata](https://github.com/Sorata) 为点读包转换贡献了以下功能和改进。

- 支持导入小叶子 CIT（[#1](https://github.com/Thregren/reading-pen-converter/pull/1)）和学而思、摩比 XES（[#11](https://github.com/Thregren/reading-pen-converter/pull/11)）。
- 为宝宝巴士 G3 完善书号分配与改号（[#6](https://github.com/Thregren/reading-pen-converter/pull/6)），支持多本合订与音频去重（[#7](https://github.com/Thregren/reading-pen-converter/pull/7)），并增加可选的 MP3 压缩（[#12](https://github.com/Thregren/reading-pen-converter/pull/12)）。
- 标明小猴皮皮与小鸡球球共用的 PIYO 格式，改进 macOS 和 Windows 的转换提示（[#10](https://github.com/Thregren/reading-pen-converter/pull/10)）。

## 参考项目

感谢公开点读包格式研究的作者。相关项目包括 [PIYO-PEN-General](https://github.com/Shermanxwz/PIYO-PEN-General)、[babybus-g4-pen-reverse](https://github.com/604640310fsx-pixel/babybus-g4-pen-reverse)、[xkd-nod-tools](https://github.com/mawag/xkd-nod-tools)、[reading-pen-maker](https://github.com/jadechoulu/reading-pen-maker)、[talking-pen-toolkit](https://github.com/kings0527/talking-pen-toolkit) 和 [xiaodaren-mac](https://github.com/54philos/xiaodaren-mac)。MP3 校验使用 [minimp3](Sources/CMP3Decoder/UPSTREAM.md)。
