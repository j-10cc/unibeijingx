# GB2312 Encoding

当前版本 **0.4.16**，Newton 包内部 build **49**，Mac 组件 build **70**，均由 [release_config.json](../tools/release_config.json) 驱动。用户操作见 [Encoding 使用手册](../../../docs/USER_GUIDE_GB2312_zh-CN.md)。

## 功能与交换边界

| 数据 | 交换格式 | 导入方式与行为 |
| --- | --- | --- |
| Notes | 严格 GB2312／EUC-CN TXT | Mac 文件交换窗口；确认后替换目标存储的 Notes |
| Names | UTF-8 VCF 3.0 | Newton Dock Import，按条目新增 |
| Dates | UTF-8 ICS VEVENT | Newton Dock Import，按条目新增 |
| 待办 | UTF-8 ICS VTODO | Newton Dock Import，按条目新增 |

Graph／EWS 只读导出到 Mac 文件，再由用户从 Newton 导入；不直接同步设备、不回传修改、不维护 SQLite 来源映射。重复 Import 会新增副本，来源 UID 不选择已有设备记录。内部原生投影是实现细节，不是另一套公开用户交换格式；VCF／ICS 不应转存成 GB2312。

可选 Newt’s Cape 支持需用户另备 NTEncoding、浏览器和 NIE 环境，适用范围见手册。

## 代码组织与主要架构

| 模块 | 职责 |
| --- | --- |
| Encoding.nprj、Main.newt | Newton 自动安装包入口、严格编码转换、版本和双向映射表 |
| Lifecycle.newt、Cape.newt | 安装／卸载回调及可选浏览器编码适配 |
| Lossless.newt、PIM.newt、Archive.newt | 内容预检、原生记录／日期工具与受支持数据图投影 |
| Bridge.newt、Replacement.newt、Transfer.newt | Dock 交换边界与 Notes TXT 替换流程 |
| NativeImport.newt、Notifications.newt | 标准 Dock Import 的应用完成、存储检查和通知适配 |
| NamesLinks.newt、DatesEditor.newt、ToDoEditor.newt、RecurringTodo.newt | 联系人引用、日期编辑及普通／重复待办的应用适配 |
| tools/build.py | 生成固定 GB2312 映射并编译 Encoding.pkg |
| [ncx/](ncx/README.md) | Mac 插件、原生后端、图形安装器及连接组件 |

编码表使用 Python 标准库严格 `gb2312`，包含 7,445 条双字节映射，ASCII 按单字节处理。构建器核对两张表的固定 SHA-256，并归一包版本／时间；这与字体包的 8,416 个显示字符不是同一范围。

## 编译

从项目根目录按[依赖说明](../../../external/README.md)准备环境。

```sh
# 全部产品、安装器及两份介质
python3 source/main/tools/build_release.py

# 只构建 Newton 编码组件
python3 source/main/Encoding/tools/build.py --output .build/current/device
```

单独编码产物是 `.build/current/device/Encoding.pkg`，完整构建中则先生成于插件的 `device/` 构建目录，随后嵌入 UniBeijingXGB2312.bundle。DMG 将同一包另存为 `GB2312 Encoding.pkg`。完整版本和介质布局见 [tools README](../tools/README.md)，Mac 分阶段编译见 [ncx README](ncx/README.md)。

## 验证与维护

合成回归位于 [source/test](../../test/README.md)，覆盖 Import 按条目新增、原生方法、Notes 范围、VCF／ICS 往返、记录日志及安装器。单条记录和依赖组有内存／大小预算；通信回复丢失时报告未知结果并停止，不自动重放。测试不连接真实设备或在线账户。

更新版本必须同步配置、Main.newt 的显示版本及 buildRevision。完整构建会检查版本与映射表，后续刷新 RELEASE.json。项目代码许可为 [Apache-2.0](../../../LICENSE)，字体、数据和引用材料见[根 README](../../../README.md#许可来源与署名)及[第三方声明](../../../THIRD_PARTY_NOTICES.md)。
