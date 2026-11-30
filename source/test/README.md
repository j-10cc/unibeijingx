# 合成回归与检查入口

本目录验证当前源码，fixtures 仅包含合成联系人、日程、待办和在线输入，不连接真实 Newton 或在线账户。所有命令从项目根目录执行；编译环境及固定 NCX 输入见 [external README](../../external/README.md)。

## 代码组织

| 检查 | 内容 |
| --- | --- |
| check_handwriting_assets.py | 正式包的两个 C 字库覆盖范围、分桶和排序 |
| build_handwriting_replay.py、HandwritingReplay.newt | 在 Einstein 复跑已安装的正式 Pinyin.pkg |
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
| fixtures/ | 合成 VCF、ICS、JSON；VCF／ICS 通过 .gitattributes 保持 CRLF 原字节 |

## 推荐完整入口

```sh
python3 source/main/tools/build_release.py --checks
```

该入口先建立后端、插件与安装器产物，再运行测试。已有构建时可单独运行：

```sh
python3 source/test/run.py --installer '.build/current/installer/NCX GB2312 安装器.app'
```

默认后端为 `.build/current/plugin/UniBeijingXGB2312.bundle/Contents/Helpers/UBXBackend`。若不传 `--installer`，默认回归不会执行安装器测试；安装器测试还需要其旁边的 SourceManifest.mm，因此不能仅把下载的 app 路径直接当作完整开发产物。

## 选择检查与 SDK 检查

```sh
python3 source/test/run.py --only check_native_methods.py check_notes_scope.py
python3 source/test/run.py --sdk --only TodoIdentityTests
```

`--only` 使用上表的测试名或 Python 文件名；`--backend <路径>` 可指定已构建后端。只执行 LocalStandardTests 时同样需要实际后端。`--sdk` 是额外开关，需本机 `/Applications/NCX.app/Contents/Frameworks/Newton.framework`，Apple Silicon 上还需 Rosetta。

串口桥会创建本机环回监听端口，受限沙箱须允许本机套接字；不应因此改用真实设备或占用用户的桥。安装器与 SDK 测试当前固定读取 `/Applications/NCX.app`，请使用 README 指定的 NCX 3.0.2（67）。

## 结果与发布核验

手写识别的 Einstein 回放使用 `source/prototype/handwriting/benchmark.py --adaptive` 生成的轨迹。先在隔离闪存中安装正式 Pinyin.pkg，再编译并安装测试回放包。回放调用已安装包的识别器，显示前五候选顺序差异和一级、二级 P95。

```sh
python3 source/test/build_handwriting_replay.py \
  .build/handwriting-adaptive/newton/Queries.bin .build/handwriting-release/replay
```

日志、测试程序、隔离设置及 JSON 结果放在 `.build/checks/`。不传 `--only` 时运行器会先清空该目录；要保留证据，可复制至被忽略的 `docs/local/`，核验后清理生成物。

发布还应按 [tools README](../main/tools/README.md) 核对两份介质的版本、布局、内嵌包一致性和签名，并更新 RELEASE.json。合成回归结果不等同于真机、真实服务或所有任意输入的验证。

项目及测试代码采用 [Apache-2.0](../../LICENSE)，外部输入和引用许可见[第三方声明](../../THIRD_PARTY_NOTICES.md)。
