# Chinese Region

本组件生成 ChineseRegion.pkg，提供中文区域、日期解析和邮政地址辅助。安装注册 `zhCN:Beijing`，由用户在 Prefs → Locale → Country 选择中国后启用。

## 代码组织与主要架构

| 文件／目录 | 职责 |
| --- | --- |
| Region.nprj | 自动安装包工程，列出模块及 34 个地区数据模块 |
| Region.newt | 安装／卸载、Locale 注册与切换、Country 选择及设置恢复 |
| DateParser.newt | 当前区域有效时的中文／ISO 日期解析及有效性检查 |
| NamesLocalization.newt | Names 地址和日期字段适配 |
| RegionsLocalization.newt | 地址查询、选择器、区域默认值及打印格式注册 |
| ChinaProvince0.newt 至 ChinaProvince30.newt | 大陆省市区县索引 |
| ChinaProvince31.newt 至 ChinaProvince33.newt | 台湾、香港、澳门补充索引 |
| ChinaData.newt、ChinaCodes.bin | 数据根与保留前导零的六位邮编压缩数据 |
| LocalizationUI.sfnt、Icon.newt | 区域字体及图标资源 |
| source/main/ChineseRegion/geodata/supplemental.json、source/main/ChineseRegion/tools/ | 补充数据的来源记录与生成器 |

区域包记录所管理的默认值与对象变更，切换或卸载时按归属恢复。英文界面标签保持原样，月份、星期、日期时间与地名使用中文区域数据。地址选择器在启用中国区域且地址 Country 为 China／中国时工作；系统时区仍通过 Newton 原生城市设置。

## 编译

从项目根目录准备好[工具链](../../../external/README.md)后执行：

```sh
python3 source/main/tools/build.py
python3 source/main/tools/build.py --check
```

统一脚本编译全部四个基础包，区域产物为 `.build/current/base-packages/ChineseRegion.pkg`。普通编译直接读取保存的数据和字体，不需要访问邮政网站。`--check` 需有本地基础 ZIP 或同名展开目录，校验配置哈希及两次独立重建。完整发布使用 `python3 source/main/tools/build_release.py`。

## 地区数据维护

大陆生成器读取 `external/data/china-post/chinapost-sites-2026-10-15.json.gz` 的 54,622 条原始网点，生成索引与邮编数据，并调用补充生成器：

```sh
python3 source/main/ChineseRegion/tools/build_china_atlas.py
python3 source/main/ChineseRegion/tools/build_supplemental_atlas.py
```

第二条可单独重建补充模块，不改写大陆 31 张表或 ChinaCodes.bin。台湾为 22 县市、368 行政地区及 290／817／819 三个特殊邮政地区，共 371 条三位地区前缀记录。香港 18 区、澳门 7 堂区及路氹填海区提供地名辅助，邮编字段留空；港澳中层分组只用于地理导航，英文空邮编项会清空邮编。切换父级会清空从属 City／Zip Code。

来源 URL、获取日期及摘要在 supplemental.json；当前保存字库已包含补充地名所需字形。更新源数据或生成资源后，重新编译、核验并更新发布配置中的包校验值。

用户操作见[使用手册](../../../docs/USER_GUIDE.md)。项目代码采用 Apache-2.0，字体保留 OFL 1.1，事实数据保留各来源权利；完整署名和许可见[根 README](../../../README.md#许可来源与署名)与[第三方声明](../../../THIRD_PARTY_NOTICES.md)。
