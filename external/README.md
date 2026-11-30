# 外部依赖、获取方法与目录组织

本目录仅本 README 进入 Git，其余文件全部忽略。依赖的版本、用途和上游许可见下文。

所有命令从**项目根目录**执行。常规编译使用 source/main 中已保存的 SFNT、词典和地区资源；维护原始资源与构建最终用户介质需要不同依赖。

## 目录组织

```text
external/
  toolchain/
    tntk/、newt0/          固定编译器源码
    platform/Newton 2.1    平台定义
    bin/tntk              本机编译器
    newt64/、pkgdump/      可选模拟器或包分析依赖
  ncx/
    newton-connection-a3e5c7d6bb66afd0617d9f8bf87bff5d6dddd69e/
  python/
    venv/                 可选开发环境，供 PDF 渲染使用
    downloads/            Python 资源维护模块下载包
    site-packages/        本地资源维护模块
  fonts/                  Noto 原始字体、许可
  dictionaries/           词库材料及原始许可
  data/china-post/        大陆原始快照与补充来源资料
  data/handwriting/       手写模板和可选的本地评估样本
  emulator/               可选模拟器、ROM、干净闪存
  reference/              可选第三方浏览器与历史参考介质
```

## 1. 宿主工具

- **macOS 11 或更新版本**；当前构建脚本使用 macOS SDK、Cocoa／Security 等框架、codesign 和 hdiutil。
- **Apple Command Line Tools**：提供 Git、Clang、Make、patch 和 xcrun；可用 `xcode-select --install` 安装。
- **CMake 3.31 或更新版本**：[官方下载](https://cmake.org/download/)，用于固定 tntk 源码构建。
- **Python 3.9 或更新版本**：基础包、编码表、构建编排和回归使用标准库；PDF 另需 ReportLab。Python 可从 [python.org](https://www.python.org/downloads/macos/) 获取。
- **Rosetta（Apple Silicon）**：运行 Intel NCX／安装器和 Intel SDK 检查时需要，按 macOS 的 Rosetta 安装提示准备。

## 2. 必需的 NewtonScript 工具链

| 依赖 | 上游与固定提交 | 本地路径 |
| --- | --- | --- |
| tntk | [ekoeppen/tntk](https://github.com/ekoeppen/tntk)，f9f3f5dd2444997f1febd5648f60ec71a3a08afd；MIT | toolchain/tntk/ |
| NEWT/0 | [ekoeppen/NEWT0](https://github.com/ekoeppen/NEWT0)，025bc268742c493fb1ce2dcea10ebeb4846652cf；见上游 COPYING | toolchain/newt0/ |
| Newton 2.1 平台定义 | 固定 tntk 的 examples/native/Newton 2.1 | toolchain/platform/Newton 2.1 |

首次克隆项目后，在尚未建立这些依赖目录的情况下执行：

```sh
mkdir -p external/toolchain
git clone https://github.com/ekoeppen/tntk.git external/toolchain/tntk
git -C external/toolchain/tntk checkout f9f3f5dd2444997f1febd5648f60ec71a3a08afd
git clone https://github.com/ekoeppen/NEWT0.git external/toolchain/newt0
git -C external/toolchain/newt0 checkout 025bc268742c493fb1ce2dcea10ebeb4846652cf
sh source/main/tools/build_toolchain.sh
```

脚本在 `.build/toolchain/` 创建副本，使用 `source/main/tools/patches/` 的 auto 包与 UTF-8 修复；已含同一 NEWT/0 修复时跳过重复应用。产物为 external/toolchain/bin/tntk 和平台文件。上游源码保留原样，项目补丁位于上述 patches 目录。

## 3. 完整 Mac 构建必需的 NCX 输入

固定头文件来源：[newtonresearch/newton-connection](https://github.com/newtonresearch/newton-connection)，提交 `a3e5c7d6bb66afd0617d9f8bf87bff5d6dddd69e`。

```sh
mkdir -p external/ncx
git clone https://github.com/newtonresearch/newton-connection.git external/ncx/newton-connection-a3e5c7d6bb66afd0617d9f8bf87bff5d6dddd69e
git -C external/ncx/newton-connection-a3e5c7d6bb66afd0617d9f8bf87bff5d6dddd69e checkout a3e5c7d6bb66afd0617d9f8bf87bff5d6dddd69e
```

另从 [Newton Research 的 NCX 页面](https://newtonresearch.org/connection/) 获取**原版 NCX 3.0.2（67）**，作为编译和安装器的输入。默认路径是 `/Applications/NCX.app`，产品构建可用 `--app` 指向其他位置；当前完整安装器和 SDK 测试仍使用默认路径。

构建器核对以下固定输入，且安装器会保存原版完整文件／符号链接清单：

| 文件（相对 NCX.app） | SHA-256 |
| --- | --- |
| Contents/MacOS/NCX | fe1d32490e02d7ef2332b07cbdc118d6012dc270c3aac9f9d2ca4a2c09db8f78 |
| Contents/Frameworks/Newton.framework/Newton | 41cdf2fb60317b507c1613720fc1fe7ac2003f8cfcfa3da4f31dc6541c2d543c |

本项目以原版 NCX 和固定头文件为输入，构建插件及安装器。

## 4. 完整介质构建所需 PDF 环境

ReportLab 仅用于开发侧将统一使用手册和截图生成 PDF，可在被忽略的 external/python/venv 中安装：

```sh
python3 -m venv external/python/venv
external/python/venv/bin/python -m pip install reportlab
external/python/venv/bin/python source/main/tools/build_release.py
```

PDF 渲染使用上述环境安装的 ReportLab；`source/main/tools/requirements-resources.txt` 用于安装词库、图标等资源维护模块。更换 PDF 环境后核对生成结果并更新介质哈希。

PDF 还需要可嵌入的中文 TrueType 字体，完整入口当前读取 `/Library/Fonts/Arial Unicode.ttf`。构建前准备好该字体，并遵循其嵌入许可。`manual_pdf.py --font <路径>` 支持手动选择其他字体；完整打包会重新渲染 PDF，换字体时同步调整默认输入。

## 5. 可选：维护词库、图标和地区数据

资源维护模块固定在 [requirements-resources.txt](../source/main/tools/requirements-resources.txt)：fonttools 4.60.2、Pillow 13.0.0、pypinyin 0.55.0、jieba 0.42.1。使用 Python 3.14 环境时可下载并本地安装：

```sh
python3.14 -m pip download --dest external/python/downloads -r source/main/tools/requirements-resources.txt
python3.14 -m pip install --no-index --find-links external/python/downloads --target external/python/site-packages -r source/main/tools/requirements-resources.txt
```

生成脚本的 PYTHONPATH 和操作步骤分别见[source/main/PinyinIME](../source/main/PinyinIME/README.md)、[source/main/UniBeijingX](../source/main/UniBeijingX/README.md)、[source/main/ChineseRegion](../source/main/ChineseRegion/README.md)。这类生成会修改固定资源，普通编译无需运行。

- **Noto Sans CJK SC Regular 2.004**：从 [Sans2.004 发行](https://github.com/notofonts/noto-cjk/releases/tag/Sans2.004) 获取原始字体及 OFL，保存于 fonts/，供字库资源维护使用。
- **Noto Sans Regular 2.015**：来源和版权见[第三方声明](../THIRD_PARTY_NOTICES.md)及 [Noto 工程](https://github.com/notofonts/latin-greek-cyrillic)；本版原文件来自 LibreOffice 随附资源。常规构建采用已保存 SFNT。
- **大陆邮政原始快照**：保存为 `data/china-post/chinapost-sites-2026-10-15.json.gz`，来自[中国邮政网点查询](https://iframe.chinapost.com.cn/jsp/type/institutionalsite/SiteSearchJTApi.jsp?community=ChinaPostJT)。重建地区数据时使用上述日期的原始快照。
- **补充地区数据**：维护于已提交的 `source/main/ChineseRegion/geodata/supplemental.json`，含逐来源 URL、日期及摘要，不要求构建时联网。
- **手写数据**：`data/handwriting/` 可保存 Make Me a Hanzi 的 `graphics.txt`，以及 CASIA-OLHWDB 的 `Pot1.1Test.zip` 和 `Pot1.2Test.zip`。获取、许可及复测命令见[source/test/handwriting](../source/test/handwriting/README.md)。这些原始材料供本地资源维护和评估使用。

字体继续采用 OFL，词库保留 MIT；HTML 数据的独立声明和其他资料许可入口集中在[根 README](../README.md#许可来源与署名)。

## 6. 可选参考与本地记录

[Einstein](https://github.com/pguyot/Einstein) 源码／运行介质、ROM 和干净闪存可放在 emulator/；[Newt’s Cape／UNNA 相关资料](https://www.unna.org/)可按需保留在 reference/。这些材料用于模拟器验证和浏览器适配参考。

合成检查代码在 source/test，生成物在 `.build/`，最终 ZIP／DMG 在 `release/`，目录约定见[source](../source/README.md)。`docs/local/` 用于保留本地账户配置、个人导出和验证记录。
