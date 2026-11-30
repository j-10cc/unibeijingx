# Pinyin IME

本组件生成 Pinyin.pkg，随基础组合发布，为 Newton 原生文本字段提供全拼输入和手写补充入口。Newton 内部提交 Unicode，GB2312 文件转换由独立 Encoding 组件负责。

## 代码组织与主要架构

- `Pinyin.nprj` 加载主面板、拼音词库、图标、手写识别器和手写面板。
- `Main.newt`：安装／卸载、候选栏单窗口、拼音缓冲、候选翻页、数字／空格选词、输入目标绑定与提交，并包含 Notes 中文 Find 的补充路径。
- `Dictionary.newt`：编译时嵌入的拼音到汉字／词语映射。
- `dictionary-manifest.json`：生成来源与规模；当前覆盖 6,763 个 GB2312 汉字、3,006 个词语，含 3,256 个拼音键。
- `Icon.newt`：Extras 图标；`tools/build_pinyin_dict.py`：离线词典生成器。
- `Handwriting.newt` 提供两个手写框、自动候选和原生字段提交。`HandwritingMatcher.newt` 使用提速版容错一笔，优先一级字，并在一级匹配偏弱时按需多补一个二级候选。
- `tools/handwriting_data.py`：正式 C 字库的 GB2312 字符枚举、模板读取、笔画特征提取及 HWR1 打包；`tools/build_handwriting_dict.py` 调用它生成或核验字库。
- `Handwriting.bin` 与 `Secondary.bin` 分别保存一级 3,755 字和二级 3,008 字的 C 特征，共 123,213 字节。
- `SingleCandidates.newt` 保留前五候选的顺序，复用本次识别的笔画代价，按分数补齐最多十个单字。
- `PhraseMatcher.newt` 从 `Phrases.bin` 查双字词。`PhrasePad.newt` 在同一候选行显示单字或词组，并提供「逐字」按钮。

候选栏保存组合状态，通过 ABC 调出原生键盘并绑定输入目标，选词后写入原生字段。关闭可重新打开；卸载时移除候选栏及自己登记的回调。字体用于显示提交内容，输入法与区域包可分别安装。

点候选栏的「手写」进入补充输入。单字候选一行最多 10 项。两个框都有字且命中词表时，可直接选择双字词，也可点「逐字」依次选字。提交后清空两框继续写。点手写面板的「拼音」返回拼音栏。字库和词表随源码保存，常规构建无需下载模板数据。

## 编译

从项目根目录准备好[工具链](../../../external/README.md)后执行：

```sh
python3 source/main/tools/build.py
python3 source/main/tools/build.py --check
```

脚本编译全部四个基础包，输入法输出为 `.build/current/base-packages/Pinyin.pkg`。常规编译采用已保存词典，不需要 jieba／pypinyin。`--check` 需要本地基础 ZIP 或同名展开目录，并各编译两次核对当前配置。全部组件与安装器的编译使用 `python3 source/main/tools/build_release.py`。

## 词典维护

按[依赖说明](../../../external/README.md)准备 `source/main/tools/requirements-resources.txt` 所列模块后执行：

```sh
PYTHONPATH="$PWD/external/python/site-packages" python3.14 source/main/PinyinIME/tools/build_pinyin_dict.py
```

生成器读取 jieba 词频和 pypinyin 读音，写回 Dictionary.newt 与清单；字符以 GB2312 汉字为基础，词语按频率和内置常用词选择。生成后重新编译、核验并更新发布配置。

更新 Dictionary.newt 后，运行 `python3 source/main/PinyinIME/tools/build_phrase_dict.py` 同步手写词表。加 `--check` 可核对当前文件。词表包含 2,782 个 GB2312 双字词，占 11,128 字节。

手写字库来自 Make Me a Hanzi 的 `graphics.txt`。定版源文件 SHA-256 为 `a28c478b5178e98f67f510b2d52fde08a69dc664654ef43498253b9b764d46ee`。[上游数据与许可](https://github.com/skishore/makemeahanzi/blob/master/COPYING)

```sh
python3 source/main/PinyinIME/tools/build_handwriting_dict.py /path/to/graphics.txt --check
```

省略 `--check` 会写回两份手写特征文件。派生特征按随包附带的 Arphic Public License 分发。[原样授权书](licenses/ARPHICPL.TXT)

识别排序评估与 Einstein 回放见 [source/test/handwriting](../../test/handwriting/README.md)。

用法与极快切换字段后的首键问题见[使用手册](../../../docs/USER_GUIDE.md)。项目代码采用 Apache-2.0，词库材料保留 MIT；版权和来源见[根 README](../../../README.md#许可来源与署名)及[第三方声明](../../../THIRD_PARTY_NOTICES.md)。
