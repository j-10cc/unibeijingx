# 产品源码与组件架构

当前组合为 UniBeijingX 1.1.0 与 GB2312 Encoding 0.4.16。单一版本来源是 [tools/release_config.json](tools/release_config.json)，完整构建入口为 `python3 source/main/tools/build_release.py`。

## 代码组织

| 目录 | 主要入口 | 产物及职责 |
| --- | --- | --- |
| [source/main/UniBeijingX](UniBeijingX/README.md) | 两版 Font.nprj、source/main/UniBeijingX/shared/ | Font-Lite.pkg／Font-Full.pkg；字库注册、中文内容显示适配、About |
| [source/main/PinyinIME](PinyinIME/README.md) | Pinyin.nprj、Main.newt | Pinyin.pkg；原生键盘、拼音候选栏及双框手写输入 |
| [source/main/ChineseRegion](ChineseRegion/README.md) | Region.nprj、Region.newt | ChineseRegion.pkg；Locale、日期解析和地区／邮编辅助 |
| [source/main/Encoding](Encoding/README.md) | Encoding.nprj、Main.newt、source/main/Encoding/ncx/ | Newton 编码包及 Mac 文件交换、在线导出和安装器 |
| [source/main/tools](tools/README.md) | build_release.py | 统一编译、PDF 渲染、介质打包与清单 |

## 主要架构

字体、输入法和区域包可独立选择，Newton 内部文本使用 Unicode；GB2312 编码组件负责文件交换时的字符转换。Notes 通过 GB2312 TXT 交换；Names、Dates 和待办通过 UTF-8 VCF／ICS 保留受支持的标准及原生字段。

Mac 插件在 NCX 中提供界面与 Dock 操作，编译型后端处理本地文件和 Graph／EWS 只读导出，安装器从用户原版 NCX 生成独立副本。联系人、日历和待办的 Import 按条目新增；来源 UID 不用于更新或删除设备已有记录。

## 编译

从项目根目录执行；先按[外部依赖说明](../../external/README.md)准备环境：

```sh
python3 source/main/tools/build.py
python3 source/main/tools/build_release.py
```

第一条只构建四个基础包，第二条构建全部组件与两份用户介质。临时产物在 `.build/current/`，最终 ZIP／DMG 在 `release/`；校验和与源码快照记录于根目录 `RELEASE.json`。

合成回归位于 [source/test](../test/README.md)。项目及第三方许可见 [LICENSE](../../LICENSE) 和 [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)。
