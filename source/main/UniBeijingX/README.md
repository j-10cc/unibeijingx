# UniBeijingX 字体与显示支持

本组件随 UniBeijingX 1.1.0 发布，生成互斥的 Font-Lite.pkg 和 Font-Full.pkg。两版均有 8,416 个映射字符；Lite 内置 9／12／16 位图字号，Full 内置 9／10／12／14／16／18。

## 代码组织与主要架构

| 路径 | 职责 |
| --- | --- |
| source/main/UniBeijingX/font-lite/、source/main/UniBeijingX/font-full/ | 各自的 Font.nprj、Font.newt、About.newt、Icon.newt 和最终 UniBeijingX.sfnt |
| Font.newt | 安装／卸载、字体注册、回退判定、安装失败时的状态清理；位图数据留在包内 |
| shared/ContentDisplay.newt | 中文与混合文字的绘制／字体适配，覆盖受支持的列表、菜单、日期、摘要和文件夹路径 |
| shared/ContentFont.newt | 显示适配生命周期、视图观察、延迟刷新、变更记录及卸载恢复 |
| shared/AboutView.newt | About 表单、产品版本和字体署名 |
| source/main/UniBeijingX/icons/ | 已保存的 PNG 图标源 |
| tools/font_format.py | SFNT 表、Unicode cmap 和位图记录解析 |
| tools/repair_12pt.py | 从原始轮廓重建 Lite 和 Full 共用的 12 点位图 |
| tools/build_package_icons.py | 从已保存的 PNG 生成图标代码 |

自动安装部件注册 `beijing` 并启用内容适配，表单部件提供 About。适配代码保留英文原生度量和操作回调，通过变更记录与令牌管理状态归属，卸载时恢复自己管理的状态。

## 编译与核对

从项目根目录准备好[工具链](../../../external/README.md)后执行：

```sh
python3 source/main/tools/build.py
python3 source/main/tools/build.py --check
```

统一脚本编译全部四个基础包，把 `shared/*.newt` 复制到各字体临时工程后调用 tntk。字体输出为 `.build/current/base-packages/Font-Lite.pkg`、`Font-Full.pkg`。`--check` 各编译两次，核对配置哈希及 `release/UniBeijingX-1.1.0.zip` 中的包，需先准备对应介质。

完整发布使用 `python3 source/main/tools/build_release.py`，详见[source/main/tools](../tools/README.md)。

## 资源维护

正常编译使用已保存的最终 SFNT 和图标，不重新栅格化。字库覆盖 8,416 个映射字符，包括 GB2312、补充地区用字、部分拉丁字母及符号。Full／Lite 字符范围相同。

维护 12 点位图时，用 Pillow 和 fontTools 运行 `repair_12pt.py <Lite SFNT> <Full SFNT> --output <目录>`。脚本使用 `external/fonts/` 内的 Noto 原字体，按黑白像素网格重建旧阈值转换产生的位图，并校验字宽、字符映射及其他字号。检查输出后，将两个 SFNT 同步放回各自的字体工程。修复预览包可用 `build.py --output <目录>` 编译，`--check` 仍用于对照冻结的发布介质。

图标维护需要 Pillow，版本及获取方法见 external README；图标生成器写回图标源，生成后重新编译并检查显示效果。反复热装卸的 `-10061` 已知问题及用户操作见[使用手册](../../../docs/USER_GUIDE.md)。

派生字库继续采用 SIL OFL 1.1，项目代码采用 Apache-2.0。字体来源与完整声明见[根 README](../../../README.md#许可来源与署名)及[第三方声明](../../../THIRD_PARTY_NOTICES.md)。
