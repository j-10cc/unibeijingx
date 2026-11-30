# 构建工具与发布介质规范

本目录是产品构建与发布的统一入口。所有命令从**项目根目录**执行；依赖获取见 [external README](../../../external/README.md)，回归说明见 [test README](../../test/README.md)。

## 代码组织

| 文件 | 职责 |
| --- | --- |
| release_config.json | 基础版本、四包工程／长度／SHA-256／包头时间，以及 Encoding 版本和两侧 build |
| build_release.py | 依次构建基础包、编码插件与后端、安装器、两份介质，最后记录清单 |
| build.py | 基础四包的临时目录编译、版本校验及可复现检查 |
| build_toolchain.sh、patches/ | 固定 tntk／NEWT/0 的本机构建与补丁 |
| manual_pdf.py | 将基础 Markdown 手册和截图渲染为一份 PDF |
| package_final_media.py | 精确布局校验、ZIP／DMG 组装、签名核对及本地介质记录 |
| requirements-resources.txt | 可选资源维护模块；不包含完整构建所需的 ReportLab，后者按 external README 另行准备 |

## 完整构建

```sh
python3 source/main/tools/build_release.py
python3 source/main/tools/build_release.py --checks
```

第二条在打包前增加合成回归；无需先执行第一条。完整入口会删除并重建 `.build/current/`，然后依次运行：

1. `build.py` 生成四个基础包。
2. `Encoding/ncx/build.py` 生成 Newton Encoding.pkg、插件和双架构后端。
3. `Encoding/ncx/build_delivery.py` 生成原生安装器。
4. 按 `--checks` 运行 `source/test/run.py`。
5. `package_final_media.py` 生成基础 PDF、ZIP 和 Encoding DMG。
6. 更新根目录 `RELEASE.json`，移除不属于当前配置的旧版同系列本地介质。

`--app <路径>` 指定固定 NCX 输入；完整回归及 `--sdk` 当前仍读取 `/Applications/NCX.app`，测试时须满足该路径。构建只产生本地文件，不推送源码或创建 GitHub Release。

## 分阶段命令

```sh
python3 source/main/tools/build.py
python3 source/main/tools/build.py --check
python3 source/main/tools/manual_pdf.py --output .build/current/manual/UniBeijingX-用户手册.pdf
```

基础包输出在 `.build/current/base-packages/`。`--check` 各构建两次并核对配置哈希，以及 `release/UniBeijingX-1.1.0.zip` 或同名展开目录中的已接受文件；需先准备介质。Newton 包头时间归一为配置值。字体 About、productVersion 及 Encoding 显示版本／build 也有独立一致性检查。

PDF 渲染需要 ReportLab 和可嵌入的中文 TrueType 字体，完整构建当前读取 `/Library/Fonts/Arial Unicode.ttf`；手动渲染可用 `--font <字体路径>`，`--source` 可指定 Markdown。完整打包会重新渲染 PDF，不自动采用单独渲染到其他位置的文件；详见 external README 的字体要求。

`package_final_media.py` 默认读取 `.build/current/installer/` 中的安装器；省略 `--base-inputs` 时，从现有基础 ZIP 读取四包。统一构建入口会显式传入刚构建的基础包目录。直接调用时，`--stage` 必须是尚不存在的目录；`--installer`、`--base-inputs`、`--pdf-python`、`--evidence` 可调整输入。`--encoding-only` 只重制 Encoding DMG，校验并复用现有基础 ZIP，不重新生成其 PDF 或包；正常完整构建使用统一入口。

`package_final_media.py --base-only` 单独打包基础 ZIP，复用现有 Encoding DMG。

## 最终介质布局

版本由配置决定，当前交付介质如下。

- **UniBeijingX-1.1.0.zip** 的同名目录内有 Font-Lite.pkg、Font-Full.pkg、Pinyin.pkg、ChineseRegion.pkg、LICENSE、THIRD_PARTY_NOTICES.md、ARPHICPL.TXT 和用户手册.pdf。PDF 来自 `docs/USER_GUIDE_zh-CN.md` 与 `docs/image/`。
- **GB2312-Encoding-0.4.16-Local.dmg**：顶层恰有 NCX GB2312 安装器.app、GB2312 Encoding.pkg、使用手册.md、LICENSE。手册复制自 `docs/USER_GUIDE_GB2312_zh-CN.md`；独立 Newton 包与安装器内嵌包字节一致。必要许可、完整性清单及临时签名保留于应用内部，不附 Applications 链接或过程清单。

两份介质不进入 Git，正式下载通过 [GitHub Releases](https://github.com/j-10cc/unibeijingx/releases) 提供。完整介质重新生成时，PDF、Mach-O／签名及卷元数据可能改变整体哈希；四个基础包的固定哈希与整份介质哈希是不同的校验层次。

## 清单与本地记录

`RELEASE.json` 记录维护中的 source/main、source/test、两份手册、截图、根说明和两份最终介质的 SHA-256，以及已记录的验证信息；不扫描 `docs/local/`。版本和基础包哈希以 release_config.json 为准，清单是某次源码／介质快照，不能替代实际回归。

中间对象、测试副本、安装器、PDF 和日志只放在被忽略的 `.build/`；最终介质核验后可删除。`docs/local/` 中保留的个人导出报告和本地证据不提交、不分发，也不应作为构建输入。修改源码或文档后需同步清单，重新制成的介质则必须记录其新哈希。

项目许可见 [LICENSE](../../../LICENSE)，第三方材料见[根目录许可与来源](../../../README.md#许可来源与署名)。
