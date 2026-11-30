# UniBeijingX 与 GB2312 Encoding

为 Apple MessagePad 2000／2100、Newton OS 2.1 提供简体中文显示、输入、区域支持和文件交换工具。项目保留原生应用的英文界面与操作方式，让中文资料能够在 Newton 与 Mac 之间使用。作者：j10cc。

## 当前源码版本与能力

版本以 [release_config.json](source/main/tools/release_config.json) 为准；下载页面已发布的版本以 GitHub Releases 为准。

| 组件 | 当前版本 | 主要能力 |
| --- | --- | --- |
| UniBeijingX | 1.1.0 | Full／Lite 字体及自动中文显示适配，8,416 个映射字符；Full 内置 9／10／12／14／16／18 位图字号，Lite 内置 9／12／16，二选一 |
| Pinyin IME | 随基础包发布 | 原生字母键盘配合全拼候选栏；手写覆盖 GB2312 汉字，支持双字词和单行 10 个单字候选 |
| Chinese Region | 随基础包发布 | 中文日期时间、人民币、公制、A4 和包含台湾、香港、澳门的地区／邮编辅助 |
| GB2312 Encoding | 0.4.16 | Notes 的严格 GB2312 TXT 交换；Names 的 UTF-8 VCF、Dates／待办的 UTF-8 ICS 双向交换；Graph／EWS 只读在线导出；可选 Newt’s Cape 编码支持 |

联系人、日历和待办从 Newton Dock Import 按条目新增，重复导入会新增副本，不按来源 UID 更新或删除已有记录。Notes TXT 按确认提示替换目标存储的 Notes。在线流程为“服务 → Mac 上的 VCF／ICS → Newton Import”，不回传 Newton 修改。

## 下载与使用

正式下载：[1.1 发布页](https://github.com/j-10cc/unibeijingx/releases/tag/1.1)；全部版本见 [GitHub Releases](https://github.com/j-10cc/unibeijingx/releases)，首次发布见 [v1.0.0](https://github.com/j-10cc/unibeijingx/releases/tag/v1.0.0)。下表列出 1.1 发布介质。`release/` 是被 Git 忽略的本地介质目录，不通过源码提交分发二进制。

| 本地介质 | 内容与使用手册 |
| --- | --- |
| UniBeijingX-1.1.0.zip | 四个基础 PKG、PDF 使用手册及许可；[字体、输入法与区域手册](docs/USER_GUIDE_zh-CN.md) |
| GB2312-Encoding-0.4.16-Local.dmg | 图形安装器、独立 Newton 编码包、Markdown 手册及许可；[Encoding、文件交换与在线导出手册](docs/USER_GUIDE_GB2312_zh-CN.md) |

Mac 安装器基于用户已有的 **NCX 3.0.2（67）** 生成独立副本，保留原版。Mac 运行环境为 macOS 11 或更新版本；Apple Silicon 运行 Intel NCX 和安装器需 Rosetta。用户运行不需要 Python。当前安装版使用临时签名，未取得 Apple Developer ID 签名及公证。

字库不覆盖全部 Unicode。反复热装卸的 `-10061` 权限访问异常尚未解决，已知触发场景和规避方法见基础手册；文件导入的目标存储、重复新增及结果未知处理见 Encoding 手册。

## 目录与开发导航

| 目录／文件 | 说明 |
| --- | --- |
| [source](source/README.md) | 源码组织与完整开发流程 |
| [source/main](source/main/README.md) | 四个产品组件及协作架构 |
| [UniBeijingX](source/main/UniBeijingX/README.md) | 字体注册、显示适配与 About |
| [PinyinIME](source/main/PinyinIME/README.md) | 拼音组合、词典与候选栏 |
| [ChineseRegion](source/main/ChineseRegion/README.md) | Locale、日期解析与地址辅助 |
| [Encoding](source/main/Encoding/README.md) | Newton 编码与文件交换组件 |
| [Encoding/ncx](source/main/Encoding/ncx/README.md) | Mac 原生插件、后端及安装器 |
| [构建与打包工具](source/main/tools/README.md) | 统一入口、版本校验、介质布局及清单 |
| [source/test](source/test/README.md) | 合成输入回归与测试夹具 |
| [source/prototype/handwriting](source/prototype/handwriting/README.md) | 手写原型、对照实验与回放工具 |
| [external](external/README.md) | 依赖组织、固定来源、获取及配置方法 |
| docs | 两份使用手册与 `image/` 截图进入 Git；`local/` 的个人导出和验证记录忽略 |
| release | 当前交付的基础 ZIP 与 Encoding DMG，全部忽略 |
| RELEASE.json | 维护中的源码及最终介质 SHA-256，与已记录的验证信息 |

`master` 是正式主线；5.3 界面汉化保留于独立 `feature/dev5.3` 分支，不属于这两份发布介质。外部依赖实体、构建缓存、个人导出和测试状态不进入提交；`external` 仅提交 README。

## 构建与检查

先按 [external README](external/README.md) 准备编译器、固定 NCX 输入和开发侧 PDF 依赖，再从**项目根目录**执行：

```sh
python3 source/main/tools/build_release.py
```

完整入口构建基础包、Newton 编码包、Mac 后端、插件和安装器，生成两份介质及 `RELEASE.json`。它会重建 `.build/current/` 并替换同名本地介质。需要同时执行合成回归时：

```sh
python3 source/main/tools/build_release.py --checks
```

回归不连接真实 Newton 或在线账户；串口桥测试需要本机环回端口。只构建基础四包可用 `python3 source/main/tools/build.py`。`build.py --check` 会各构建两次并核对配置哈希及本地基础 ZIP，需先取得对应介质或完成完整构建。

## 许可、来源与署名

Copyright 2026 j10cc · [j10cc.site](https://www.j10cc.site)。项目代码采用 [Apache License 2.0](LICENSE)；第三方材料及派生字体保留各自许可。

| 材料 | 来源与版权 | 用途及许可 |
| --- | --- | --- |
| Noto Sans CJK SC Regular 2.004 | [Noto CJK](https://github.com/notofonts/noto-cjk)，© 2014–2021 Adobe | 裁剪并转换为 Newton 多字号位图；SIL Open Font License 1.1 |
| Noto Sans Regular 2.015 | [The Noto Project Authors](https://github.com/notofonts/latin-greek-cyrillic)，Copyright 2022；本机源文件来自 LibreOffice 随附资源 | 补充拉丁字母及符号；SIL OFL 1.1 |
| jieba 0.42.1 | [jieba](https://github.com/fxsjy/jieba)，Copyright 2013 Sun Junyi | 词频与常用词；MIT |
| pypinyin 0.55.0 | [pypinyin](https://github.com/mozillazg/python-pinyin)，Copyright 2016 mozillazg、闲耘 | 拼音及候选映射；MIT |
| Make Me a Hanzi 笔画中线 | [Make Me a Hanzi](https://github.com/skishore/makemeahanzi/blob/master/COPYING)，© 1999 Arphic Technology Co., Ltd. | 手写模板的 C 方向特征；Arphic Public License |
| 地名、邮编与地址资料 | 中国邮政、中华邮政、香港及澳门相关公开资料，逐来源见第三方声明 | 地址填写辅助；仅作事实数据来源署名，不将其声明为 Apache／MIT 授权数据 |
| HTML 命名字符引用数据 | CPython `html.entities`，见[随源许可声明](source/main/Encoding/ncx/native/HTML-REFERENCES-NOTICE.txt) | 原生 HTML 字符引用解码；保留原有许可与版权 |

派生字体名称为 UniBeijingX，保留上游版权。楷体“中”图标由宿主 STKaiti 字形生成，只保存生成位图，不分发 STKaiti 字体文件。地区数据包含大陆邮政网点快照、台湾三位地区前缀及港澳地名；港澳不虚构邮编，网点／地区资料不等同于逐门牌投递范围。

完整来源、获取日期、版权及字体／词库许可正文见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。构建工具保留其上游许可；NCX、Newton.framework、Newton ROM 和可选浏览器软件由使用者另行取得，不包含在本项目用户介质中。
