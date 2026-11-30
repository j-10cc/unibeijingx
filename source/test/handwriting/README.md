# 手写识别评估与回放

本目录核对正式 Pinyin.pkg 的一级优先、按需补选和十候选排序。Mac 参考程序评估书写样本，同时生成调用正式 Newton 识别器的 Einstein 回放包。

## 代码组织

| 路径 | 用途 |
| --- | --- |
| source/test/handwriting/benchmark.py | 读取 CASIA POT 测试档，固定种子按书写者抽样，统计命中率并生成回放包 |
| source/test/handwriting/matcher.cpp | 当前排序的 C++ 参考实现；用独立全库搜索核对十候选的字符及顺序 |
| source/test/handwriting/Replay.newt | 在已安装的正式 Pinyin.pkg 中回放轨迹，核对前五及完整十候选，并显示两级字符的 P95 |
| [source/main/PinyinIME/tools](../../main/PinyinIME/tools/) | 共用特征提取与正式字库生成；评估工具直接复用 handwriting_data.py |

## 输入与依赖

- Python 3、Xcode Command Line Tools 的 clang++，以及 [external](../../../external/README.md) 中配置的 tntk 和 Newton 2.1 平台定义。
- [Make Me a Hanzi](https://github.com/skishore/makemeahanzi) 的 `graphics.txt`，保存为 `external/data/handwriting/graphics.txt`。定版 SHA-256：`a28c478b5178e98f67f510b2d52fde08a69dc664654ef43498253b9b764d46ee`。模板与派生特征采用 [Arphic Public License](https://github.com/skishore/makemeahanzi/blob/master/COPYING)。
- 从 [CASIA 下载页](https://nlpr.ia.ac.cn/databases/handwriting/Download.html) 按其[使用条件](https://nlpr.ia.ac.cn/databases/handwriting/Application_form.html)取得 `Pot1.1Test.zip`、`Pot1.2Test.zip`，放在 `external/data/handwriting/`。评估直接读取 ZIP 内的 POT 文件。

## 编译与运行

从项目根目录执行：

```sh
python3 source/main/PinyinIME/tools/build_handwriting_dict.py \
  external/data/handwriting/graphics.txt --check
python3 source/test/handwriting/benchmark.py \
  external/data/handwriting/graphics.txt \
  external/data/handwriting/Pot1.1Test.zip external/data/handwriting/Pot1.2Test.zip
```

脚本先核对模板生成的两份 C 字库与正式资源一致，再编译 C++ 参考程序、执行评估并编译 Newton 回放包。默认每位书写者最多抽取 320 条 GB2312 轨迹，随机种子为 419；`--per-writer` 可调整抽样数，`--output` 可指定输出目录。评估保留原笔顺与抬笔事件，将坐标缩放到正式手写框范围。

默认输出到 `.build/handwriting-tests/`：

- `results.json`：输入哈希、样本数、按一级／二级划分的首选／前五／前十命中数、Mac 排序耗时及候选顺序摘要。
- `queries.bin`、`C*.bin`、`matcher`：本次评估的特征、字库与参考程序。
- `newton/Queries.bin`、`newton/Benchmark.pkg`：每位书写者抽取一条原始轨迹的回放输入与已编译测试包。

每条样本都核对十候选与独立全库搜索一致，并核对前五顺序保持一致。主机耗时仅统计排序；Newton 回放耗时包含特征提取和识别，排除采笔、停笔等待及绘制。

## Einstein 回放

先在隔离测试闪存中安装正式字体包和 Pinyin.pkg，再安装生成的 `newton/Benchmark.pkg`。回放调用当前已安装包的识别器，交替运行前五候选与十候选路径，显示完成数量、候选顺序差异和两级字符的 P95。`Rank mismatches` 两项均应为 0。

基础资源覆盖检查可独立运行 `python3 source/test/check_handwriting_assets.py`。完整测试入口见 [source/test](../README.md)，产品架构与编译见 [source/main/PinyinIME](../../main/PinyinIME/README.md)。
