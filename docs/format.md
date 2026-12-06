# 释义表格式

UTF-8，TSV（Tab 分隔），LF 换行。

```text
词<TAB>短释义<TAB>词性
学习<TAB>study/learn<TAB>v.
```

- 第 1 列：候选上屏文本，整词精确匹配（`学习` 不会自动套到 `学习英语`）。
- 第 2 列：短释义。候选栏空间小，建议 24 个字符以内。
- 第 3 列：词性，可空。英文用 `v.` `n.` `adj.`，日文用 `動` `名` `形`。

## 文件和语言对

文件名是 `<输入语言>-<目标语言>.tsv`，语言用两三个字母的代码（`zh`、`en`、`ja`……）。方案里的 `rime_gloss/source` 决定输入语言，`rime_gloss/targets` 决定读哪些目标语言。对每个语言对，按下面的顺序查，先找到的为准：

| 文件 / 来源 | 说明 |
| --- | --- |
| `gloss/user_<对>.tsv` | 本机用户词表，配方不安装，更新不会覆盖 |
| `rime_gloss/extra_dirs` 内小词表 | 外部/云盘目录的 `user_<对>.tsv`、`<对>.tsv`（及 `gloss/` 下同名文件） |
| `gloss/<对>.tsv` | 种子词表。可以有 `#` 注释，同一词出现两次时后面的生效 |
| `gloss/dict/user_<对>.tsv` | 本机用户大词表（磁盘二分），更新不会覆盖 |
| `rime_gloss/extra_dicts/<对>` | 显式指定的额外大词表文件（磁盘二分，按列表顺序优先） |
| `rime_gloss/extra_dirs` 内大词表 | 外部/云盘目录的 `dict/user_<对>.tsv`、`dict/<对>.tsv`（及 `gloss/dict/` 下同名文件） |
| `gloss/dict/<对>.tsv` | 导入的开源大词表，见下文 |

前三种整份读进内存，适合几千条以内；后四种按磁盘二分查找，不占内存。用户数据目录和共享数据目录里都有时，用户目录的优先。任意一层中把释义写成 `-` 都会屏蔽更低层里该词的释义。

## 外部目录与多层词典

在 `<方案>.custom.yaml` 的 `patch:` 下可按需添加（列表或单个路径均可；相对路径相对 Rime 用户目录解析，支持 `~` 展开；目录或文件缺失时静默跳过）：

```yaml
patch:
  rime_gloss/extra_dirs:
    - G:/My Drive/rime-gloss
  rime_gloss/extra_dicts/zh-en:
    - G:/My Drive/rime-gloss/tech-zh-en.tsv
```

`extra_dirs` 中靠前的目录优先于靠后的目录；每个目录内同时兼容平铺结构（`user_<对>.tsv`、`<对>.tsv`、`dict/user_<对>.tsv`、`dict/<对>.tsv`）和带 `gloss/` 前缀的 Rime 目录结构。

## 大词表 gloss/dict/

为了让几十万条的词典不占内存、不拖慢部署，大词表在查词时按文件二分查找。因此必须：

- 按第 1 列的 **UTF-8 字节序** 排序（等同 `LC_ALL=C sort`），第 1 列不重复；
- 不能有注释行，不能有 BOM，只用 LF 换行；
- 每行不超过 512 字节。

仓库内词表用 `python3 tools/validate_tsv.py` 检查；外部大词表可用：

```bash
python3 tools/build_dicts.py --tsv raw.tsv --out-file sorted.tsv
python3 tools/validate_tsv.py --dict sorted.tsv
```

## 显示

- 一种目标语言：`v. study/learn`
- 「全部」：`en: v. study/learn · ja: 動 学ぶ`

单个释义约 42 字节、「全部」约 96 字节后截断，避免候选栏被撑爆。候选已有注释（比如拼音）时追加在后面，用 ` | ` 分开。英文输入方案查不到时会再试一次全小写（`Apple` → `apple`）。超过 64 字节的候选（整句）不查。
