# 测试与检查入口

本目录验证当前源码，fixtures 包含合成联系人、日程和待办文件；handwriting 使用本地书写样本评估正式识别器并生成 Einstein 回放包。所有命令从项目根目录执行；编译环境及固定 NCX 输入见 [external README](../../external/README.md)。

## 代码组织

| 检查 | 内容 |
| --- | --- |
| check_handwriting_assets.py | 正式包的两个 C 字库覆盖范围、分桶和排序 |
| [source/test/handwriting](handwriting/README.md) | 当前十候选识别的 Mac 基准、全库排序校验与 Einstein 回放 |
| check_native_methods.py、check_native_selection.py | Newton 原生 Import／应用方法及待办选择边界 |
| check_notes_scope.py | Notes 替换导入范围与失败边界 |
| AppendImportTests.mm | VCF／ICS 按条目新增、无 UID 更新／删除及旧回执兼容 |
| BackendTaskTests.mm | 后端执行与架构选择 |
| NativeImportTests.mm、OperationLogTests.mm | 原生 Import 控制、阶段记录和中断恢复 |
| LocalStandardTests.mm | 标准格式解析及原生字段往返 |
| ConnectionSettingsTests.mm | 原生连接配置，使用隔离 Foundation home |
| SerialBridgeTests.cpp | 本机 TCP／FIFO、重连、锁与背压，无需模拟器或设备 |
| InstallerTests.mm | 隔离目录中的安装、更新和移除，读取固定原版 NCX |
| TodoIdentityTests.mm | 可选 Intel Newton.framework 身份及 NSOF 回复编解码 |
| source/test/fixtures/ | 合成 VCF、ICS；VCF／ICS 通过 .gitattributes 保持 CRLF 原字节 |

## 推荐完整入口

```sh
python3 source/main/tools/build_release.py --checks
```

该入口先建立后端、插件与安装器产物，再运行测试。已有构建时可单独运行：

```sh
python3 source/test/run.py --installer '.build/current/installer/NCX GB2312 安装器.app'
```

默认后端为 `.build/current/plugin/UniBeijingXGB2312.bundle/Contents/Helpers/UBXBackend`。运行安装器测试时，传入 `--installer` 指定构建出的 app，并保留同目录的 SourceManifest.mm。

## 选择检查与 SDK 检查

```sh
python3 source/test/run.py --only check_native_methods.py check_notes_scope.py
python3 source/test/run.py --sdk --only TodoIdentityTests
```

`--only` 使用上表的测试名或 Python 文件名；`--backend <路径>` 可指定已构建后端。只执行 LocalStandardTests 时同样需要实际后端。`--sdk` 是额外开关，遵循 `--only` 的选择；TodoIdentityTests 的输出目录由运行器创建并传入，位于 `.build/checks/todo-identity/`。该检查需本机 `/Applications/NCX.app/Contents/Frameworks/Newton.framework`，Apple Silicon 上还需 Rosetta。

串口桥会创建本机环回监听端口，受限沙箱须允许本机套接字。安装器与 SDK 测试当前固定读取 `/Applications/NCX.app`，请使用 README 指定的 NCX 3.0.2（67）。

## 结果与编译核验

手写识别评估与回放入口见 [source/test/handwriting](handwriting/README.md)。该工具读取 Make Me a Hanzi 模板及 CASIA POT 测试档，校验当前十候选的排序，生成 `newton/Benchmark.pkg`。在隔离的 Einstein 闪存中先安装正式 Pinyin.pkg，再安装回放包，查看候选差异及一级、二级 P95。

```sh
python3 source/test/handwriting/benchmark.py \
  external/data/handwriting/graphics.txt \
  external/data/handwriting/Pot1.1Test.zip external/data/handwriting/Pot1.2Test.zip
```

手写评估输出位于 `.build/handwriting-tests/`，按需单独执行。

日志、测试程序、隔离设置及 JSON 结果放在 `.build/checks/`。不传 `--only` 时运行器会先清空该目录；要保留证据，可复制至被忽略的 `docs/local/`，核验后清理生成物。

构建产物位置和版本校验见 [source/main/tools](../main/tools/README.md)。基础四包可运行 `python3 source/main/tools/build.py --check`，各编译两次并与对应发布包核对。

项目及测试代码采用 [Apache-2.0](../../LICENSE)，外部输入和引用许可见[第三方声明](../../THIRD_PARTY_NOTICES.md)。
