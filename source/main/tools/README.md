# 构建工具与版本校验

本目录提供产品编译和回归入口。所有命令从**项目根目录**执行；依赖获取见 [external README](../../../external/README.md)，回归说明见 [source/test](../../test/README.md)。

## 代码组织

| 文件／目录 | 职责 |
| --- | --- |
| source/main/tools/release_config.json | 基础版本、四包工程／长度／SHA-256／包头时间，以及 Encoding 版本和两侧 build |
| source/main/tools/build_release.py | 依次编译基础包、编码插件与后端、安装器，并按需执行回归 |
| source/main/tools/build.py | 基础四包的隔离编译、版本校验及可复现检查 |
| source/main/tools/build_toolchain.sh、source/main/tools/patches/ | 固定 tntk／NEWT/0 的本机构建与补丁 |
| source/main/tools/requirements-resources.txt | 词库及图标维护所需的 Python 模块 |

## 完整构建

```sh
python3 source/main/tools/build_release.py
python3 source/main/tools/build_release.py --checks
```

第二条在编译后运行合成回归；可直接执行。完整入口删除并重建 `.build/current/`，依次执行：

1. `source/main/tools/build.py` 生成四个基础包。
2. `source/main/Encoding/ncx/build.py` 生成 Newton Encoding.pkg、插件和双架构后端。
3. `source/main/Encoding/ncx/build_delivery.py` 生成原生安装器。
4. 传入 `--checks` 时运行 `source/test/run.py`，包含安装器和本机串口桥测试。

`--app <路径>` 指定固定 NCX 输入；安装器回归及 SDK 检查当前读取 `/Applications/NCX.app`，测试时需准备该路径。

## 构建产物

| 路径 | 内容 |
| --- | --- |
| .build/current/base-packages/ | Font-Lite.pkg、Font-Full.pkg、Pinyin.pkg、ChineseRegion.pkg |
| .build/current/plugin/device/Encoding.pkg | Newton 编码包 |
| .build/current/plugin/UniBeijingXGB2312.bundle | NCX 插件，内含同一编码包和 UBXBackend |
| .build/current/installer/NCX GB2312 安装器.app | Mac 图形安装器，内含插件和连接辅助组件 |
| .build/current/installer/SourceManifest.mm | 安装器编译及回归使用的 NCX 输入清单 |
| .build/checks/ | 回归程序、隔离测试数据、日志及结果 |

## 分阶段编译与检查

```sh
python3 source/main/tools/build.py
python3 source/main/tools/build.py --check
python3 source/test/run.py --sdk --only TodoIdentityTests
```

`build.py` 默认输出至 `.build/current/base-packages/`，可用 `--output <目录>` 调整。`--check` 各编译两次，核对配置哈希及本地对应发布包；当前读取 `release/UniBeijingX-1.1.0.zip` 或其同名展开目录。请先从 [GitHub Releases](https://github.com/j-10cc/unibeijingx/releases/tag/v1.1.0) 下载基础 ZIP 并放到该位置。

Newton 包头时间按配置归一。字体 About、productVersion 以及 Encoding 显示版本／build 也有独立一致性检查。修改资源或版本后，重新编译并核对相应配置。

图标和词库维护所需模块见 [external README](../../../external/README.md)。项目许可见 [LICENSE](../../../LICENSE)，第三方材料见[根目录许可与来源](../../../README.md#许可来源与署名)。
