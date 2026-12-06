# 安装

适用：小狼毫 Weasel、鼠须管 Squirrel、fcitx5-rime、ibus-rime。包本身不绑定小狼毫。

## 前提

需要带 librime-lua、支持 `lua_filter@*模块名` 写法的 Rime：

- 小狼毫 0.15 及以上（自带 librime-lua）。
- 鼠须管 1.0 及以上。
- fcitx5-rime / ibus-rime：装 librime 的 Lua 插件（Debian/Ubuntu `librime-plugin-lua`，Arch `librime-lua`）。

## Windows 小狼毫，从零开始

1. 从 <https://rime.im/download/> 装小狼毫，装完先「重新部署」一次，让 `%APPDATA%\Rime` 生成出来。
2. 装 [Git for Windows](https://git-scm.com/download/win)，打开 **Git Bash**，运行：

   ```bash
   git clone --depth 1 https://github.com/rime/plum.git ~/plum
   cd ~/plum
   plum_legacy=1 rime_dir="$APPDATA/Rime" bash rime-install lyfuci/rime-gloss lyfuci/rime-gloss:dict-zh-en lyfuci/rime-gloss:dict-zh-ja
   ```

   后两个参数是中文→英语大词表（约 7 MB）和中文→日语词表（约 2 MB），不要可以去掉。
   （若已使用 `/plum/ 2.0` 的 `rime` CLI 管理整套配置，也可用 `rime install :preset lyfuci/rime-gloss lyfuci/rime-gloss:dict-zh-en lyfuci/rime-gloss:dict-zh-ja --deploy --frontend weasel`。）
3. 右键托盘里的小狼毫图标 →「输入法设定」，勾选「明月拼音·释义」，确定后会自动部署。
4. 切到「明月拼音·释义」，打 `xuexi`，候选「学习」旁边应显示 `v. study/learn`。按 `F4`（或 `` Ctrl+` ``）打开方案菜单，可以在 `释义关 / 英 / 日 / 全部` 之间切换。

要接到雾凇等已有方案上，看下面的「接到你正在用的方案」。

## 东风破 plum（推荐）

本仓库同时兼容 `/plum/ 2.0`（`rime` CLI）与旧版 `/plum/ v1`（`plum_legacy=1`）：

- **增量安装到现有 Rime 用户目录（`/plum/ v1`）**：先装 git、bash（Windows 可用 Git Bash）：

  ```bash
  git clone --depth 1 https://github.com/rime/plum.git
  cd plum
  plum_legacy=1 bash rime-install lyfuci/rime-gloss
  ```

  fcitx5 若没被自动识别：

  ```bash
  plum_legacy=1 rime_dir="$HOME/.local/share/fcitx5/rime" bash rime-install lyfuci/rime-gloss
  ```

  只更新词表、不装脚本：

  ```bash
  plum_legacy=1 bash rime-install lyfuci/rime-gloss:dicts_only
  ```

  已经装了雾凇、想多一个「雾凇拼音·释义」方案：

  ```bash
  plum_legacy=1 bash rime-install lyfuci/rime-gloss:ice
  ```

  装完在前端里「重新部署」。

- **使用 `/plum/ 2.0`（`rime-cli`）**：

  ```bash
  rime install :preset lyfuci/rime-gloss lyfuci/rime-gloss:dict-zh-en --deploy --frontend auto
  # 启用「明月拼音·释义」试用方案：
  rime add rime_gloss_luna && rime build && rime deploy --frontend auto
  ```

## 大词表

默认配方只装种子词表。要「词典里有的词都显示」，再装对应语言对的词典（`rime-cli` 可直接 `rime install lyfuci/rime-gloss:dict-zh-en --deploy`）：

```bash
plum_legacy=1 bash rime-install lyfuci/rime-gloss:dict-zh-en   # 中文输入看英语
plum_legacy=1 bash rime-install lyfuci/rime-gloss:dict-zh-ja   # 中文输入看日语（推导词表）
plum_legacy=1 bash rime-install lyfuci/rime-gloss:dict-en-zh   # 英文输入看中文
plum_legacy=1 bash rime-install lyfuci/rime-gloss:dict-ja-en   # 日文输入看英语
```

想用最新上游或自己的词典来源，见 README 的「更新词典、换成自己的来源」。

## 日语输入

小狼毫不带日语方案。推荐 [rime-jaroomaji](https://github.com/lazyfoxchan/rime-jaroomaji)（罗马字输入）。装上它和日→英词典，再给它接上释义：

```bash
cd ~/plum
plum_legacy=1 rime_dir="$APPDATA/Rime" bash rime-install lazyfoxchan/rime-jaroomaji lyfuci/rime-gloss:dict-ja-en
git clone --depth 1 https://github.com/lyfuci/rime-gloss.git ~/rime-gloss
python3 ~/rime-gloss/tools/enable_schema.py --schema jaroomaji --source ja --targets en
```

把 `jaroomaji` 加进方案列表（「输入法设定」里勾选），重新部署。jaroomaji 默认是英数模式，按 `Shift` 切到「あ」再打，例如 `taberu` → 「食べる v. to eat」。片假名候选查不到时会按平假名再查一次（「ネコ」也显示 `n. cat`）。

目前只有日→英；日→中没有合适的开源词典，可以自己往 `gloss/user_ja-zh.tsv` 加词，或在 `dicts.toml` 里配置来源。只做精确匹配，「食べた」这样的活用形没有释义。

## 接到你正在用的方案

这是学习输入时最有用的接法：继续用雾凇 / 明月 / 双拼，只多一行注释。

1. 打开用户目录：
   - 小狼毫：`%APPDATA%\Rime`
   - 鼠须管：`~/Library/Rime`
   - fcitx5：`~/.local/share/fcitx5/rime`
2. 编辑 `<方案>.custom.yaml`，例如 `rime_ice.custom.yaml`。没有就新建，内容以 `patch:` 开头。
3. 在 `patch:` 下面加入 `patches/append.yaml` 里的四行，按你的方案改 `source`（候选的语言）和 `targets`（想看的语言）。
4. 重新部署。
5. 方案选单里应出现 `释义关 / 英 / 日 / 全部`。默认是第一种目标语言。

也可以在仓库里运行：

```bash
python3 tools/enable_schema.py --schema rime_ice --source zh --targets en,ja
# 英文输入方案看中文释义
python3 tools/enable_schema.py --schema melt_eng --source en --targets zh
```

Windows（PowerShell 脚本，需要手动运行；`Bypass` 只对这一次运行放开脚本限制）：

```powershell
powershell -ExecutionPolicy Bypass -File tools\enable.ps1 -Schema rime_ice -Source zh -Targets en,ja
```

脚本只在补丁文件里追加滤镜，不会改词库，也不会覆盖已有的 `rime_gloss_filter` 行。

## 零改配置试用

默认配方带 `rime_gloss_luna.schema.yaml`。部署后在方案列表加入「明月拼音·释义」即可试注释。它用的是 Rime 自带明月拼音，不是雾凇词库。

加入方案列表（`default.custom.yaml`）：

```yaml
patch:
  schema_list/@next:
    schema: rime_gloss_luna
```

或在小狼毫「输入法设定」里勾选。

## 更新

```bash
cd plum
bash rime-install lyfuci/rime-gloss
```

然后重新部署。`gloss/user_<输入语言>-<目标语言>.tsv` 和 `gloss/dict/user_<输入语言>-<目标语言>.tsv` 不在配方里，更新不会覆盖它们。

## 多机同步

- **输入法记住的新词 / 词频**：在每台机器的 `installation.yaml` 里配置唯一的 `installation_id` 和指向云盘（Google Drive / OneDrive / Syncthing）的 `sync_dir`，通过前端「用户资料同步」合并 `*.userdb.txt`（不要直接同步 `*.userdb/` 目录）。
- **自定义释义词表与私有大词典**：放在云盘目录中，在 `<方案>.custom.yaml` 里用 `rime_gloss/extra_dirs` 挂接。详见 README 的「[多机云盘同步](../README.md#多机云盘同步新词记忆--释义词库)」。
