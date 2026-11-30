# 源码目录与开发流程

本目录包含产品代码、固定资源和合成回归。所有命令均从**仓库根目录**执行；环境准备见 [external README](../external/README.md)。

```text
source/
  main/
    UniBeijingX/      Lite／Full 字体、显示适配、About 与最终 SFNT
    PinyinIME/        拼音、手写候选、词典及生成工具
    ChineseRegion/    中文区域、日期解析、地址数据及生成工具
    Encoding/         Newton 编码组件及 Mac 原生插件／后端／安装器
    tools/            统一构建、PDF 渲染、打包与版本配置
  test/
    fixtures/         合成 VCF、ICS、JSON 输入
    run.py            当前源码的回归入口
  prototype/
    handwriting/      识别实验、样本评估与回放工具
```

## 代码架构

Newton 侧使用 NewtonScript：字体负责显示，输入法负责向原生字段提交 Unicode，区域包负责 Locale 和地址辅助，Encoding 负责严格 GB2312 转换及文件交换所需的原生数据／应用适配。Mac 侧位于 Encoding/ncx，使用 Objective-C／Objective-C++／C++ 构建插件、编译型后端和安装器，不把开发用 Python 嵌入应用。

详细入口见 [main 总览](main/README.md)、[字体](main/UniBeijingX/README.md)、[输入法](main/PinyinIME/README.md)、[区域](main/ChineseRegion/README.md)、[Encoding](main/Encoding/README.md)和 [NCX 扩展](main/Encoding/ncx/README.md)。

## 构建顺序

1. 准备固定 tntk／NEWT/0、Newton 2.1 平台定义、NCX 头文件与原版应用，以及 PDF 生成环境。
2. 如需生成本机 tntk，执行 `sh source/main/tools/build_toolchain.sh`。
3. 执行完整构建；基础包采用已保存的 SFNT、词典和地区数据，无需重新获取原始资源。

```sh
python3 source/main/tools/build_release.py
```

此命令重建 `.build/current/`，编译全部组件，创建本体 ZIP 与 Encoding DMG，并刷新根目录 `RELEASE.json`。`--app '/其他位置/NCX.app'` 可指定构建输入，但必须匹配固定 NCX 3.0.2（67）；完整测试当前仍读取 `/Applications/NCX.app`。

## 常用检查

```sh
# 只构建字体、输入法和区域四包
python3 source/main/tools/build.py

# 各编译两次，核对配置哈希与本地基础发布包
python3 source/main/tools/build.py --check

# 完整构建，同时运行合成回归
python3 source/main/tools/build_release.py --checks
```

基础构建输出到 `.build/current/base-packages/`。`--check` 按发布配置中的版本读取基础 ZIP 或同名展开目录，当前为 `release/UniBeijingX-1.1.0.zip`。现有构建产物的独立回归见 [test README](test/README.md)。

## 产物与目录约定

- [tools README](main/tools/README.md) 规定版本来源、构建步骤及 ZIP／DMG 的精确布局。
- `release/`、`.build/`、`output/` 全部忽略；`external/` 仅 README 提交。
- `docs/` 中仅[基础手册](../docs/USER_GUIDE_zh-CN.md)、[Encoding 手册](../docs/USER_GUIDE_GB2312_zh-CN.md)和 `image/` 截图提交；本地记录放在被忽略的 `docs/local/`。
- 修改生成资源或产品版本后，应重新编译、检查并更新配置／清单。完整介质含 PDF、签名及卷元数据，重新打包后的哈希应重新记录，不能沿用旧介质校验值。

项目许可见 [LICENSE](../LICENSE)，第三方材料见[根目录来源与许可](../README.md#许可来源与署名)及[完整声明](../THIRD_PARTY_NOTICES.md)。
