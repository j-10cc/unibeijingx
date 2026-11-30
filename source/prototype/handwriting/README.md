# Newton 中文手写输入原型

这里保留不同识别配置的预览构建、样本评估及回放工具。正式版的双框手写、双字词和十候选实现位于 [PinyinIME](../../main/PinyinIME/README.md)。

使用独立的 Einstein 测试闪存和 Font-Lite 或 Font-Full。预览包与 Pinyin.pkg 使用相同的包标识，请在测试闪存中安装。

## 生成与评估

正式 1.1.0 使用 C 字库、提速容错一笔和一级优先按需补选。正式识别器位于 `source/main/PinyinIME/HandwritingMatcher.newt`，本目录的实验复用该识别器。

从 Make Me a Hanzi 获取 `graphics.txt`。模板数据和派生特征遵循 Arphic Public License。[数据来源和许可](https://github.com/skishore/makemeahanzi/blob/master/COPYING)

```sh
python3 source/prototype/handwriting/build.py /path/to/graphics.txt
```

需要现有 tntk 工具链和 jieba 词频文件。输出目录为 `.build/handwriting-preview/`，包含预览包和 JSON 验证结果。默认使用 C 编码，传入 `--scheme B` 可构建每笔 1 字节的版本。预览默认打包 400 字，报告同时统计全量 GB2312 的覆盖和体积。A、B、C 的合成评估使用同一批加扰后的模板轨迹，以复现初步对比。独立书写者的数据用于后续验证实际命中率。

笔画数据按笔画数分桶。二进制头包含格式标记、编码和最大笔画数。随后是以大端 32 位整数存储的一组桶偏移及结束偏移。桶内以 Unicode 码位升序存储，每条记录由大端 16 位码位和定长笔画特征组成。方向按屏幕坐标从右向下顺时针编码，每 45 度一档。

## 首轮验证

在 Einstein 的 Newton OS 2.1 测试闪存中检查了两框自动出候选、跨框撤销、清空和回到拼音。手写的「一二」按选字顺序插入 Notes 正文光标位置，单框输入分别写入 Names 姓名栏和 Dates 会议标题栏。基础四包通过当前发布校验。

当前模板源覆盖 6,763 个 GB2312 汉字。B 编码全量资源为 85,488 字节，C 编码为 123,101 字节，含二进制头和桶偏移。模拟器验证使用 400 字的 C 编码预览。合成评估结果只用于对比编码，实写命中率和真机性能需要独立验证。

## 真实手写对照

使用 CASIA-OLHWDB 1.1、1.2 的测试档，分别包含 60 位书写者。基准固定随机种子，每位抽取 320 条 GB2312 轨迹。两版使用相同的点坐标、笔顺、笔画数分桶与 6,763 字候选库。真实轨迹仅用于本地测试。[测试档下载](https://nlpr.ia.ac.cn/databases/handwriting/Download.html) · [CASIA 使用条件](https://nlpr.ia.ac.cn/databases/handwriting/Application_form.html)

```sh
python3 source/prototype/handwriting/benchmark.py /path/to/graphics.txt \
  /path/to/Pot1.1Test.zip /path/to/Pot1.2Test.zip
```

输出在 `.build/handwriting-benchmark/`。`results.json` 记录样本、排序准确率、笔画数差值和 Mac 上的纯排序耗时。`newton/Benchmark.pkg` 用于独立的 Einstein 测试闪存，交替运行 B、C，每人取一条轨迹，每版重复三次。包内比较每题的前五名及顺序与 Mac 计算结果是否一致，计时包含 NewtonScript 的特征提取和排序，排除采笔、停笔等待和界面显示。

本次抽样含 38,400 条轨迹，覆盖 6,612 个字。Einstein 上的 120 个样本在两种编码下均与 Mac 的候选排序一致。

| 编码 | 首选命中率 | 前五命中率 | 笔画数一致时的前五命中率 | Einstein P50 / P95 | 全量字库 |
| --- | ---: | ---: | ---: | ---: | ---: |
| B | 3.76% | 5.52% | 68.57% | 100 / 350 ms | 83.5 KiB |
| C | 4.66% | 6.38% | 79.31% | 133 / 472 ms | 120.2 KiB |

全量开发字库采用 C。C 在两级 GB2312 样本中都提高了前五命中率，整库仍在 160 KiB 的初始预算内。正式版需另行验证识别和延迟。本次只有 3,089 条轨迹与模板的笔画数相同。仅把分桶范围扩大到相差一笔时，正确字能进入搜索的比例上限为 20.27%。

## 字形补选实验

新预览继续使用 C 字库。在每条落笔轨迹上描出 8×8 墨迹轮廓，按邻近字形找候选，距离评分容许一格偏移，并对手写轨迹多出来的墨迹使用较轻的惩罚。字形检索跨越所有笔画数。候选栏先保留 C 的前三名，再补去重后的字形候选。

仅用模板源可构建全量预览。复测真实样本时，在上一节的基准命令加 `--connected`。两条命令把预览写入 `.build/handwriting-connected/preview/`，基准另输出识别统计和 Einstein 计时包。字形索引由现有笔画模板生成。

```sh
python3 source/prototype/handwriting/build.py /path/to/graphics.txt --full-connected
```

同一批 38,400 条轨迹中，前五命中从 2,450 条增至 2,939 条，即 6.38% 升到 7.65%。新版找回 643 条笔画数不一致的轨迹；逐题对照共有 659 条改善、170 条退步。首选命中仍为 1,790 条。全量 C 字库为 123,101 字节，字形索引为 73,414 字节，合计约 191.9 KiB。

Einstein 在上一轮相同的 120 条原始轨迹上完成同轮对照，两个版本的前五排序均与 Mac 一致。原版 C 的 P50 / P95 为 222 / 1,883 ms，加入字形候选后为 444 / 2,183 ms，分别多 222 / 300 ms。计时排除停笔等待，测试实例曾自动休眠，唤醒后完成余下样本。真机延迟仍待测。

## 拆连笔与容错一笔实验

拆连笔版根据轨迹急转点试切，去掉疑似短回锋，并尝试合并端点相接且方向接近的碎笔。容错一笔版在 C 的相邻两个笔画数桶中查找候选，按原笔顺对齐，允许轨迹或模板跳过一笔，并计入固定惩罚。合用版按重分段后的笔画数查同笔画数桶和相邻桶。实验版优先保留原 C 前三名，再补去重后的候选。四组共用同一份全量 C 字库，共 6,763 字、123,101 字节。

```sh
python3 source/prototype/handwriting/build.py /path/to/graphics.txt --repair-preview edit
python3 source/prototype/handwriting/benchmark.py /path/to/graphics.txt \
  /path/to/Pot1.1Test.zip /path/to/Pot1.2Test.zip --repair
```

在 `--repair-preview` 中可选 `split`、`edit` 或 `both`。构建写入 `.build/handwriting-repair/preview/`。基准将完整统计写入 `.build/handwriting-repair/results.json`，并生成 `newton/Benchmark.pkg`。默认预览仍走 C 的原始识别流程，字形补选和本轮算法分别通过显式选项构建测试包。

复用上一轮的 38,400 条轨迹。仅拆连笔、仅容错一笔、两者合用分别命中 2,695、4,320、3,548 条。原 C 命中 2,450 条。容错一笔多找回 2,049 条，同时丢掉原本命中的 179 条，净增 1,870 条。首选均命中 1,790 条。试切目前在大多数轨迹上触发，合用版的前五命中率低于直接对原轨迹容错。

| 方案 | 前五命中率 | 较 C 变化 | Einstein P50 / P95 |
| --- | ---: | ---: | ---: |
| C | 6.38% | — | 133 / 467 ms |
| 拆连笔 | 7.02% | +0.64 个百分点 | 250 / 567 ms |
| 容错一笔 | 11.25% | +4.87 个百分点 | 300 / 1,017 ms |
| 拆连笔 + 容错一笔 | 9.24% | +2.86 个百分点 | 600 / 983 ms |

Einstein 同轮回放上一轮的 120 条原始轨迹，每位书写者一条，每组计时一次，四组轮换执行顺序。候选前五名及顺序均与 Mac 的结果一致。计时包含运行时分段、特征提取和排序，排除采笔、停笔等待和候选显示。真机延迟待测。

## 容错一笔提速

测试版一次提取笔画特征，原笔画数和相邻笔画数的排序共用方向、长度和位置代价表。原笔画数只保留前五供选取和回填，相邻两桶只保留候选栏剩余名额所需的结果。累计代价已经无法进入候选时提前停止该模板的计算。评分、同分排序和补选顺序沿用原容错版。代价表只在本次识别中使用，全量 C 字库仍为 123,101 字节。

```sh
python3 source/prototype/handwriting/build.py /path/to/graphics.txt --repair-preview edit-fast
python3 source/prototype/handwriting/benchmark.py /path/to/graphics.txt \
  /path/to/Pot1.1Test.zip /path/to/Pot1.2Test.zip --fast-edit
```

测试包、评估 JSON 和 Newton 回放包均写入 `.build/handwriting-speed/`。默认预览继续走原版 C。原容错版仍可通过 `--repair-preview edit` 构建。

在相同的 38,400 条轨迹上，Mac 参考实现的 38,400 组前五候选及顺序全部一致。两版都命中 4,320 条，前五命中率为 11.25%。Einstein 同轮回放此前的 120 条原始轨迹，三组轮换执行顺序，每组计时一次。三组的前五候选及顺序均与 Mac 一致。

| 方案 | 前五命中率 | Einstein P50 | Einstein P95 |
| --- | ---: | ---: | ---: |
| 原版 C | 6.38% | 117 ms | 433 ms |
| 原容错一笔 | 11.25% | 283 ms | 967 ms |
| 优化后容错一笔 | 11.25% | 83 ms | 283 ms |

优化后 P95 缩短 684 ms，约 71%。Einstein 耗时包含特征提取、代价表构建和排序，排除采笔、停笔等待和候选显示。Mac 的纯排序耗时数据用于参考实现的对照，真机耗时待测。

## 一级 GB2312 候选包

一级候选包使用提速版容错一笔，收录 GB2312 一级区的全部 3,755 字。字库为 63,559 字节，收录字的 C 特征与全库逐字一致。界面沿用原预览，默认构建仍使用原版 C。早期 400 字包收录的「涓」「锛」属二级，一级候选包按一级区范围收录。

```sh
python3 source/prototype/handwriting/build.py /path/to/graphics.txt --level1-preview
python3 source/prototype/handwriting/benchmark.py /path/to/graphics.txt \
  /path/to/Pot1.1Test.zip /path/to/Pot1.2Test.zip --level1
```

候选包、评估 JSON 和 Newton 回放包均写入 `.build/handwriting-level1/`。比较时固定提速版算法，只切换 C 字库。复用同一批 38,400 条轨迹，其中 19,291 条为一级字。Einstein 沿用同一批 120 条轨迹，两组前五候选及顺序均与 Mac 一致。

| 字库 | 一级样本前五 | 整批样本前五 | Einstein P50 / P95 |
| --- | ---: | ---: | ---: |
| 全量 6,763 字 | 8.80%（1,697 / 19,291） | 11.25% | 100 / 300 ms |
| 一级 3,755 字 | 9.58%（1,848 / 19,291） | 4.81% | 67 / 183 ms |

一级样本净增 151 条前五命中。整批命中率计入全部二级字轨迹，因此一级字库在整批上的命中率较低。Einstein 的计时包含特征提取、代价表构建和排序，排除采笔、停笔等待和候选显示。本轮未进行真机验证。

## 全量 GB2312 一级优先候选包

提速版先用原来的一级字库排序，二级字填补空位。一级有五个候选时保留前四，只有零代价匹配或代价明显更低的二级候选可以进入第五位。零代价的一、二级候选同分时保留一级。一级和二级共用一次特征提取和代价表，二级扫描用第五位的代价上限提前结束。两个 C 字库合计 123,213 字节，覆盖一级 3,755 字、二级 3,008 字，特征与全量共排版一致。额外 112 字节来自分开的字库头和桶偏移。

```sh
python3 source/prototype/handwriting/build.py /path/to/graphics.txt --tiered-preview
python3 source/prototype/handwriting/benchmark.py /path/to/graphics.txt \
  /path/to/Pot1.1Test.zip /path/to/Pot1.2Test.zip --tiered
```

候选包、评估 JSON 和 Newton 回放包写入 `.build/handwriting-tiered/`。界面和默认 C 保持原样。复用同一批 38,400 条真实轨迹，一级 19,291 条、二级 19,109 条。Einstein 使用之前同样的 120 条原始轨迹，其中一级和二级各 60 条。两级 P95 均排除采笔、停笔等待和候选显示。

| 方案 | 一级前五命中率 | 二级前五命中率 | 一级 P95 | 二级 P95 |
| --- | ---: | ---: | ---: | ---: |
| 仅一级 | 9.58% | 0.00% | 167 ms | 183 ms |
| 全量共排 | 8.80% | 13.73% | 267 ms | 300 ms |
| 一级优先、二级补选 | 9.43% | 5.23% | 233 ms | 283 ms |

与仅一级版相比，一级优先版少命中 28 条一级轨迹，二级命中 1,000 条。Einstein 中三组的前五候选及顺序均与 Mac 一致。另用字库模板自身的轨迹做覆盖检查，6,763 个字都能进入一级优先版的候选栏。

## 一级匹配偏弱时增加一个二级补选

测试版沿用一级优先。一级最好的平均匹配代价达到 2.75，且第二名与它相差不超过 0.5 时，可以比原规则增加一个二级候选。原规则会补一位时，第二个二级字还要比原第四位的平均代价低逾 0.5。原规则没有补位时，最多补到第五位，要求二级字比原第五位的平均代价低逾 0.5。新补选的平均代价上限仍为 3。一次二级扫描同时维护前两名。阈值在现有样本上比较选定。

```sh
python3 source/prototype/handwriting/build.py /path/to/graphics.txt --adaptive-preview
python3 source/prototype/handwriting/benchmark.py /path/to/graphics.txt \
  /path/to/Pot1.1Test.zip /path/to/Pot1.2Test.zip --adaptive
```

输出位于 `.build/handwriting-adaptive/`，原单补选包仍由 `--tiered-preview` 构建。界面、默认 C 和两份字库保持原样。一级、二级命中率分别使用同一批 19,291 和 19,109 条真实轨迹。Einstein 同轮回放原来的 120 条轨迹，每级 60 条，三组前五候选及顺序均与 Mac 一致。

| 方案 | 一级前五命中率 | 二级前五命中率 | 一级 P95 | 二级 P95 |
| --- | ---: | ---: | ---: | ---: |
| 仅一级 | 9.58% | 0.00% | 150 ms | 183 ms |
| 原单补选 | 9.43% | 5.23% | 233 ms | 267 ms |
| 按需多补一位 | 9.38% | 6.63% | 233 ms | 250 ms |

相对原单补选，一级少命中 11 条，二级多命中 266 条。二级新增命中中，239 条来自原先无二级候选时补一位，27 条来自已有一个二级候选时补上第二位。两级 P95 均包含识别过程，排除采笔、停笔等待和候选显示。

## 正式手写面板的独立测试包

```sh
python3 source/prototype/handwriting/build_phrase_preview.py
```

输出为 `.build/handwriting-phrase/Pinyin-Handwriting-Phrases-Preview.pkg`。这个命令直接编译正式版的 C 字库、词表和面板。两框同时有笔迹时，每框先查最多 10 个笔迹匹配，再用 2,782 个双字词组成的词表筛选配对。点词组可一次提交两字，提交后留在手写面板。

词组候选右侧的独立「逐字」按钮会切回先左后右的选字流程。单框输入、找不到词组或进入逐字选择时，候选栏使用整行，最多显示 10 个单字。排版按拼音栏的做法根据文字宽度收紧字距或字号。

## 十个单字候选

前五位沿用正式版的一级优先和按需补选。后五位按笔迹代价从全量 GB2312 补齐，并跳过已显示的字。前五和后五复用同一份笔画代价表与分桶扫描结果。

```sh
python3 source/prototype/handwriting/benchmark.py /path/to/graphics.txt \
  /path/to/Pot1.1Test.zip /path/to/Pot1.2Test.zip --ten
```

评估输出在 `.build/handwriting-ten/`。复用 38,400 条真实轨迹，一级 19,291 条，二级 19,109 条。Mac 实现逐题与独立全库排序对照，前五顺序没有变化。Einstein 回放包调用已安装测试包的原版识别器和新十候选版，同轮交替计时，每级回放原来的 60 条轨迹。P95 包含特征提取和匹配，排除采笔、停笔等待和绘制。

| 样本 | 原前五命中 | 新前十命中 | Einstein P95 原版 → 新版 |
| --- | ---: | ---: | ---: |
| 一级字 | 9.38%（1,809 条） | 10.40%（2,006 条） | 233 → 267 ms |
| 二级字 | 6.63%（1,266 条） | 15.02%（2,870 条） | 250 → 283 ms |

两版在 Einstein 的 120 个回放样本上均与 Mac 的候选顺序一致。手写面板实测在同一行显示 10 个真实识别候选，点选第 10 项可提交并继续书写。
