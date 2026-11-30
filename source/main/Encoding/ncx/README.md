# NCX 原生扩展、后端与安装器

本目录是 GB2312 Encoding 的 Mac 实现，当前显示版本 0.4.16、host build 70。用户在自己的 NCX 3.0.2（67）上生成独立副本；原版 NCX 和 Newton.framework 不随项目介质分发。用户运行不需要 Python。

## 主要代码架构

| 模块 | 职责 |
| --- | --- |
| GB2312Exchange、OnlineWindow | NCX 中的本地交换和在线导出界面 |
| DockExecutor、ExchangeWire、RPCGuard | 串口／Dock 请求边界、合帧、超时及禁止未知结果重发 |
| RecordFiles、StandardExport | 所选原生条目的标准导出，完成后才替换目标文件 |
| StandardImportFile、StandardImportRun、StandardImportDock | 有界逐条解析、准备与原生 Dock 写入、应用完成确认 |
| NativeImport、RecordCoordinator、OperationLog | 应用适配、交换协调、中断记录及回执 |
| native/ | 编译型后端：Graph／EWS 只读抓取、标准文件转换、原生投影、身份及照片处理 |
| delivery/ | 图形安装器、连接设置、原生 TCP／FIFO 串口桥和重启组件 |
| Bootstrap.m | 生成副本的原生启动适配 |

插件和安装器／启动辅助为 Intel x86_64；UBXBackend 同时包含 x86_64、arm64。Apple Silicon 运行 Intel 部分需要 Rosetta。开发侧 Python 只负责编译，不嵌入应用。

联系人、日历和待办 Import 按条目新增；来源 UID 不用于修改或删除已有设备记录。在线数据只生成 VCF／ICS，不直接写设备。目标存储按签名绑定，回复丢失时停止并报告未知结果，不自动重发。旧回执／标记仅作读取兼容，不能启动已停用的直接同步任务。

## 构建输入

按 [external README](../../../../external/README.md)准备固定 NCX 源码头文件及用户原版 `/Applications/NCX.app`。构建器检查原应用与框架的固定哈希，安装器再按完整文件／符号链接清单识别用户输入。更换任意来源版本不等于可直接使用。

## 编译方法

下列命令从项目根目录执行。完整交付使用统一入口：

```sh
python3 source/main/tools/build_release.py
```

开发时可分阶段运行：

```sh
python3 source/main/Encoding/ncx/build.py --output .build/current/plugin --app /Applications/NCX.app
python3 source/main/Encoding/ncx/build_delivery.py --output .build/current/installer --backend-bundle .build/current/plugin/UniBeijingXGB2312.bundle --app /Applications/NCX.app
```

`build.py` 构建 Newton 编码包、双架构后端及插件，输出 `.build/current/plugin/UniBeijingXGB2312.bundle`。`build_native.py` 可单独构建后端，默认输出 `.build/current/UBXBackend`。`build_delivery.py` 使用插件 payload，生成 `.build/current/installer/NCX GB2312 安装器.app` 与用于完整性检查的 SourceManifest.mm，并验证临时签名。

只构建了后端不足以制作安装器；安装器需要完整插件 payload。完整介质布局和版本检查见 [tools README](../../tools/README.md)。

## 测试与使用

回归入口和前置产物见 [test README](../../../test/README.md)。完整安装器测试使用隔离目录和原版 NCX 的只读输入，不改动用户已有副本；串口测试仅用本机环回。源码还保留 Intel Newton.framework 的可选身份编解码检查。

设置、Import 入口、未知结果处理与回执位置见[使用手册](../../../../docs/USER_GUIDE_GB2312_zh-CN.md)。项目代码采用 [Apache-2.0](../../../../LICENSE)；HTML 字符引用数据声明见 [native/HTML-REFERENCES-NOTICE.txt](native/HTML-REFERENCES-NOTICE.txt)，其他来源见[根 README](../../../../README.md#许可来源与署名)。
