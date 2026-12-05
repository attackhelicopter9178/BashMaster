# BashMaster 自动补全插件设计

- 日期：2026-12-05
- 状态：已批准并实现（2026-12-05）
- 关联基座设计：`docs/superpowers/specs/2026-12-04-bashmaster-design.md`

## 1. 目标与动机

新增第三个内置插件 `autocomplete`：按用户在命令行已输入的内容，在历史命令中找以它为前缀的最近一条，把剩余部分**追加**到行尾。关键点是"只向后补全"——不动已输入的前缀，只补后缀。

用户明确要求：处理各种可能的 bug（边界、特殊字符、光标位置、非交互、历史为空等）。

## 2. 目标 / 非目标 / 反目标

**目标**
- 交互式 Bash 中，光标在行尾时按右箭头，把当前行补成最近的一条前缀匹配历史命令。
- 只追加后缀；光标不在行尾时右箭头保持原行为（右移一格）。
- 前缀匹配作用于**整行内容**，区分大小写，跳过完全相同的条目。
- 在 Bash 3.2 等不支持的环境下安全降级：不绑定、不报错、不影响其他功能。

**非目标**
- 默认不做实时"灰字建议"（fish 风格）；Bash 没有原生的行内建议钩子。2026-12-05 按用户明确要求增加**可选实验性 ghost 模式**（`bashmaster autocomplete ghost on`）：绑定可打印键，每个按键后起一个短命后台子 shell（含 `sleep`）在 readline 重绘后绘制灰色后缀；默认关闭，可能有闪烁/残影，详见主设计 §10。
- 不替换或干扰原有的 TAB 补全。
- 不做多候选循环切换（v1 取最近一条）。
- 不修改、不执行历史命令内容，只把它作为文本显示。

**反目标（做了就算失败）**
- 改动已输入的前缀。
- 用 `eval` 或命令替换处理历史文本。
- 在非交互式 shell 里绑定按键或产生输出。
- 破坏 TAB 补全或右箭头的普通移动。
- 在有 `set -u` / `set -e` 的用户 shell 里报错退出。

## 3. 约束

- 默认补全路径纯 Bash、无运行时外部依赖；按用户要求实现的 ghost 模式会起短命后台子 shell 并调用外部 `sleep`，默认关闭。
- 本插件要求 **Bash 4.0+**（`bind -x` 与 `READLINE_LINE`/`READLINE_POINT` 从 4.0 才有）。基座其余代码仍保持 3.2 兼容；插件在 `BASH_VERSINFO < 4` 时自动禁用。
- 只在交互式 shell（`[[ $- == *i* ]]`）且启用时绑定按键。
- 历史来源用 `( unset HISTTIMEFORMAT; history 1000 )`，取其内存历史（含当前会话）。每条以行首编号（`%5d` 后跟两个空格）界定，扫描上限 1000 条以控制启动按键时的开销。
- 不写任何新文件；不联网；默认路径无后台进程（ghost 模式按用户要求使用短命后台子 shell）。

## 4. 方案选择

实现机制、Bash 版本要求、触发键、默认启用均由用户确认；候选不循环为实现者建议。

| 决策 | 选择 | 状态 |
|---|---|---|
| 实现机制 | **`bind -x` + `READLINE_LINE`** | 用户已确认 |
| Bash 版本 | **要求 4.0+，3.2 自动禁用** | 用户已确认 |
| 触发键 | **行尾右箭头**（`\e[C` 及终端应用模式 `\eOC`） | 用户已确认 |
| 默认启用 | 是（新安装默认 `banner quickcmd autocomplete`） | 用户已确认 |
| 候选选择 | 最近一条（不循环） | 已确认 |

## 5. 架构

插件文件：`plugins/autocomplete.sh`（文件名即插件名，匹配 `^[a-z][a-z0-9_]*$`）。

```
BM_PLUGIN_NAME="autocomplete"
BM_PLUGIN_VERSION="1.0.0"

_bm_autocomplete_supported [major]   # 0 = 支持（默认用 BASH_VERSINFO[0]）
_bm_autocomplete_pick <buffer>       # stdin 读候选（每行一条，含行号前缀），输出最近匹配
_bm_autocomplete_candidates          # 输出 history 历史候选（剥行号前缀）
_bm_autocomplete_accept              # bind -x 入口：改 READLINE_LINE/POINT
bm_autocomplete_init                 # 可选：无配置键时为空
bm_autocomplete_startup              # 交互式：支持则绑定右箭头
bm_autocomplete_cli <sub>            # status / test <prefix> / on / off / ghost on|off|status
```

### 5.1 绑定

- `bind -x '"\e[C": _bm_autocomplete_accept'`（emacs 主模式）。
- 应用光标模式：`bind -x '"\eOC": _bm_autocomplete_accept'`。
- vi 插入模式：`bind -m vi-insert -x '"\e[C": _bm_autocomplete_accept'`（失败则忽略）。
- 所有 bind 调用加 `2>/dev/null || :`，任何失败都不影响启动。
- 不绑定 vi 命令模式（右箭头保持移动）。

### 5.2 `_bm_autocomplete_accept` 逻辑

```
line=${READLINE_LINE-}; point=${READLINE_POINT-0}
若 point < ${#line} → READLINE_POINT=point+1；返回（保留右移，多行亦然）
若 line 含换行 → 直接返回（只在多行行尾禁止补全）
若 line 为空 → 返回
match=$(_bm_autocomplete_candidates | _bm_autocomplete_pick "$line") 或空 → 返回
只追加缺失后缀：line="${line}${match:${#line}}"（已输入前缀逐字节不变）
READLINE_LINE=$line
READLINE_POINT=${#line}
始终 return 0（避免 set -e 中断用户 shell）
```

注意：赋值历史文本到 `READLINE_LINE` 是纯字符串赋值，Bash 不会再次求值其中的 `$()`，无执行面。

### 5.3 匹配规则（`_bm_autocomplete_pick`）

- 输入：stdin 每行一个候选（已剥行号前缀），**旧→新**顺序；`$1` 为当前 buffer。
- buffer 为空 → 无匹配。
- 只保留 `[[ $candidate == "$buffer"* ]]` 的条目（buffer 中 `*`/`?`/`[` 等按字面处理，因为 buffer 在模式左侧被引号包住）。
- 跳过与 buffer 完全相同的条目（`$candidate == "$buffer"`）。
- 保留**最后**一个匹配（即最近一条），输出它；无匹配则返回 1 且不输出。
- 天然去重：后出现的覆盖先出现的。

### 5.4 历史候选（`_bm_autocomplete_candidates`）

`history` 把**每个条目的首行**格式化为行号：`%5d` 后跟两个空格，再跟命令；多行条目的续行不带行号。`history` 的行号始终连续（`erasedups` 与 `history -d` 之后也会重排为连续），故以「行号连续」重建条目边界：

- 匹配 `^[[:space:]]*([0-9]+)[[:space:]]{2}(.*)$` 且行号恰为上一条 +1（首条例外）：结束上一条，以捕获组作为新条目文本（原样保留命令内真实的前导空格）。
- 其余行（无行号的续行，或形似行号但不连续的行）：属于当前条目的续行（多行条目）。
- **多行条目整条丢弃**（v1 不支持补全到含换行的命令）。
- 丢弃空条目，以及含 `\r`、ESC 或其他控制字符的条目，避免污染终端显示。
- 输出：每条一行、无行号、旧→新顺序。

```
( unset HISTTIMEFORMAT; history 1000 ) 2>/dev/null | <按上述规则重建并过滤>
```

扫描上限 1000 条，兼顾召回与每次按键的开销。若 `history` 无历史或失败，输出为空，补全自然为 no-op。

### 5.5 CLI（`bm_autocomplete_cli <sub>`）

- `status`：打印是否支持（Bash 版本）、当前 shell 是否已绑定、默认启用状态。仅插件启用时可用；禁用时用 `bashmaster list` 查看。
- `test <prefix>`：用**当前 shell 的实时历史**（经 `bashmaster` 函数调用时 `history` 可见本 shell 历史）打印将补全成的整行；无匹配则返回 1。直连脚本（直接执行 `bashmaster.sh`）看不到交互式历史，此时结果可能为空。
- `on`：在当前 shell 重新绑定行尾右方向键，并校验绑定是否生效。
- `off`：在当前 shell 把右箭头恢复为 `forward-char`（`\e[C` 与 `\eOC`，含 emacs 与 vi-insert 模式），立即生效；持久关闭用 `bashmaster disable autocomplete`（仅对下一个 shell 生效）。要在当前 shell 立即停用并持久关闭，先 `off` 再 `disable`。
- `ghost on|off|status`：按用户要求的可选实验性行内灰字提示，默认关闭。开启时绑定可打印键与接受键（右方向键 `\e[C`/`\eOC`，End `\e[F`/`\eOF`/`\e[4~`/`\e[8~`）；关闭时恢复这些键的 readline 默认绑定，且重新 `source ~/.bashrc` 不会让已关闭的 ghost 复活。

不改动 `lib/core.sh` 的分派逻辑：插件被禁用时其 CLI 不参与分派，这是既有约定。

## 6. 安全

- 不 `eval`、不 `source`、不在命令替换中执行历史文本。
- 历史文本只作为字符串写入 `READLINE_LINE`。
- 非交互或版本不足时不绑定、不输出。
- 用户 shell 开启 `set -u`/`set -e` 时全部用 `${var-}` 安全展开，函数末尾 `return 0`。

## 7. 测试计划

单元（纯逻辑，`tests/test_autocomplete.sh`，通过 stdin 喂候选）：
- 空 buffer 无匹配。
- 无匹配时不输出、返回 1。
- 前缀命中取最近一条（多条时取最后）。
- 完全相同的条目被跳过。
- buffer 含 `*`、`?`、`[`、空格、`$`、反引号时按字面匹配、不执行。
- 行号前缀被正确剥离，命令内真实前导空格保留。
- 多行条目被整条丢弃；含 `\r`/ESC 的条目被丢弃。
- `_bm_autocomplete_supported`：major=3 返回 1，major=4/5 返回 0。

集成（PTY，`tests/test_accept_keys.py`）：交互式 shell 输入 `git pu`，验证行内灰字、四个接受键（`\e[C`/`\eOC`/`\e[F`/`\eOF` 及 `\e[4~`/`\e[8~`）、回车执行、无匹配时右箭头 no-op、行中右箭头不接受，以及外部关闭 ghost 后重新 `source ~/.bashrc` 不再绑定。

回归：除把默认启用列表改为 `banner quickcmd autocomplete` 需要更新的两处断言（`tests/test_config.sh`、`tests/test_install.sh`）外，不改变现有 48 个测试。

## 8. 分阶段实施

1. 插件骨架 + `supported`/`pick`/`candidates` 纯逻辑 + 单测。
2. `_bm_autocomplete_accept` + 绑定 + 版本/交互守卫。
3. CLI `status`/`test` + 默认启用配置 + 安装流程验证。
4. README 与安全清单更新、全量测试。

## 9. 由实现者决定的小事

- `history` 的扫描上限常量为 1000。
- bind 失败时的静默级别（不打印）。
- vi-insert 绑定是否成功取决于 Bash 版本，失败忽略。
- 多字节字符下 `READLINE_POINT` 与 `${#line}` 的计数差异：以 UTF-8 locale 为准，必要时用 `${#line}` 作为行尾判定上限。

## 10. 已确认

- v1 不做候选循环：已确认（取最近一条）。
- 本设计整体已批准并实现。
