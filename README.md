# BashMaster

[![CI](https://github.com/attackhelicopter9178/BashMaster/actions/workflows/ci.yml/badge.svg)](https://github.com/attackhelicopter9178/BashMaster/actions/workflows/ci.yml)

BashMaster 是一个 Bash 插件基座：用一个统一入口加载、管理、使用插件，并向插件开发者提供稳定的接口。它自带三个内置插件——终端美化（banner）、快捷命令（quickcmd）与历史补全（autocomplete）。

> 当前状态：功能已完整实现并通过全量测试（76/76）。设计见 [`docs/superpowers/specs/2026-12-04-bashmaster-design.md`](docs/superpowers/specs/2026-12-04-bashmaster-design.md) 与 [`docs/superpowers/specs/2026-12-05-autocomplete-design.md`](docs/superpowers/specs/2026-12-05-autocomplete-design.md)。
>
> CI：`.github/workflows/ci.yml` 在 push 到 `main` / PR 时运行 `bash tests/run.sh`（76 项）和 `python3 tests/test_accept_keys.py`（幽灵补全接受键的 PTY 端到端测试，22 项；需要 Bash 4.0+ 与 Python 3）。

## 设计目标

- **安全**：配置只按白名单解析、从不执行；**quickcmd 命令只在显式选择时执行**（`bmq` 菜单、`bmq <序号>` 或 `bashmaster quickcmd run <序号>`；`list`/`show`/启动显示只显示不执行）；无网络、无端口、无守护进程；默认路径不启动后台进程。路径与权限有护栏；同名短命令不会被劫持（见下方常见问题）。
- **按需求启用的机制**：显式执行快捷命令用 `builtin eval`；显式开启的幽灵补全按你的设计在每个按键后起一个短命后台子 shell 绘制灰色提示（默认关闭）。
- **稳定**：非交互式 shell 无副作用，安装/卸载幂等。
- **高效**：启动路径以 Bash 内建为主；权限校验用 `stat`，配置缺失自愈时用 `mkdir`/`cat`/`mv`；插件按需加载。
- **清洁**：所有文件在一个安装目录；`.bashrc` 只写一行；卸载零残留。

## 功能

- 统一 CLI 入口：`bashmaster`（短命令 `bm`）；直接输入 `bashmaster` 或 `bm` 显示帮助。已有同名函数/别名/命令时保留原定义并告警，不劫持。
- 插件管理：`list` / `enable` / `disable` / `config`。
- **banner 插件**：启动时先显示一行当前 `PS1`（含当前目录），下方以**小固定缩进**显示彩色大字 "BashMaster"（细线 figlet、大小写混合，不做绝对居中，避免窗口缩放时错位）；只作为启动输出打印，不修改 `PS1`；渲染逻辑可覆盖。`bashmaster banner set-art <文件>` 可把安装目录外的私有普通文件校验后复制进 `config/art/`（渲染时仍只使用安装目录内的字符画）。
- **quickcmd 插件**：管理 1–10 条快捷命令，每条可附一条可选注释（显示在命令后）。新终端**默认不自动列出**（保持启动干净），需要时用 `bashmaster quickcmd startup on` 开启。`bmq` 打开交互菜单：**0 退出，1-10 在当前 shell 执行**；`bmq 3` 直接执行第 3 条；`bmq add ...` 等同 `bashmaster quickcmd add ...`。`--` 可省略；标签/命令/说明含制表符、换行或回车时会被拒绝并提示。**执行的是你保存的命令文本，请只添加可信命令。** 没有条目时 `bmq` 会给出添加示例。
- **autocomplete 插件**：交互式 shell 中，光标在行尾时按右方向键，把当前行补成最近一条以它开头历史命令；只追加后缀、不改已输入前缀。要求 Bash 4.0+（低版本自动禁用）。`bashmaster autocomplete status` 查看状态，`bashmaster autocomplete test <前缀>` 预览补全结果（可写多个词，失败时会说明原因），`bashmaster autocomplete on` 在当前 shell 重新启用，`bashmaster autocomplete off` 在当前 shell 恢复右箭头的普通移动。可选实验性行内灰色提示：`bashmaster autocomplete ghost on`（默认关闭；输入时显示历史后缀，右方向键或 End 接受，含 `\e[F`/`\eOF`/`\e[4~`/`\e[8~`；按你的设计在每个按键后起一个短命后台子 shell 绘制提示，可能有闪烁/残影，窗口缩放后可按 `Ctrl-L` 刷新）。

> 关闭补全要注意顺序：`bashmaster autocomplete off` 只影响当前 shell，`bashmaster disable autocomplete` 只影响新启动的 shell。若要在当前 shell 立即停用并持久关闭，先执行 `bashmaster autocomplete off`，再执行 `bashmaster disable autocomplete`；只做 `disable` 时当前 shell 仍然生效。
>
> 升级用户注意：安装只在 `config/bm.conf` 缺失时写入默认启用列表，已有配置不会被覆盖；已有安装请执行 `bashmaster enable autocomplete` 启用补全。

## 快速开始

```bash
# 安装（默认 ~/.bashmaster，可 --dir 指定目录）
./install.sh

# 安装后让当前 shell 立即生效（或直接打开一个新终端）
source ~/.bashrc

# 查看全部命令（直接输入 bashmaster 或 bm 也可以）
bashmaster help

# 查看插件
bashmaster list

# 快捷命令：添加后输入 bmq 打开菜单（0 退出，1-10 执行）
bashmaster quickcmd add "磁盘" -- "df -h" --comment "查看磁盘占用"
bmq
```

## 常见问题

- **输入 `bashmaster` / `bm` 提示找不到命令**：安装只改 `~/.bashrc`，当前 shell 需要先 `source ~/.bashrc` 或打开新终端。若使用登录 shell 且 `~/.bash_profile` 不引入 `~/.bashrc`，请在 `~/.bash_profile` 中加入 `. ~/.bashrc`。
- **`bm` / `bmq` 没生效并提示“跳过短命令”**：当前 shell 已有同名函数、别名或 PATH 命令，BashMaster 按设计保留你的定义并告警；用全拼 `bashmaster ...` 仍可使用全部功能。安装时也会对 PATH 级冲突告警。
- **`bmq` / `quickcmd add`**：`bmq` 打开交互菜单（0 退出，1-10 执行）；`bmq 3` 直接执行第 3 条；`bmq add ...` 等同 `bashmaster quickcmd add ...`。`add` 的标签/命令/说明不能含换行、制表符或回车（数据文件一行一条）。**菜单执行的是你保存的命令文本，请只添加可信命令。**
- **右方向键补全没反应 / `test` 失败**：需要 Bash 4.0+、光标在行尾，且历史中存在以当前输入为前缀的其他命令；多行历史命令会被跳过。先 `bashmaster autocomplete status`，再 `bashmaster autocomplete on` 重新绑定当前 shell；`test` 现在会说明失败原因。幽灵提示是实验性功能：`bashmaster autocomplete ghost on|off`，默认关闭，仅 emacs 模式；它按每个按键重绘，可能出现闪烁或缩放残影，按 `Ctrl-L` 可刷新；`ghost off` 会把这些按键恢复为 readline 默认绑定，可能覆盖你自己的自定义绑定。

## 插件开发（接口）

插件是安装目录 `plugins/` 下的 `.sh` 文件，文件名即插件名：

```bash
BM_PLUGIN_NAME="hello"
BM_PLUGIN_VERSION="1.0.0"

bm_hello_init()    { :; }   # 加载时调用一次
bm_hello_startup() { :; }   # 交互式 shell 启动时调用
bm_hello_cli()     { :; }   # bashmaster hello ... 时调用
```

只替换 banner 的显示内容时，要先加载内置插件，否则 `bm_banner_startup` 钩子也会一起丢失：

```bash
# plugins/user/banner.sh
. "$BM_BM_DIR/plugins/banner.sh"
BM_PLUGIN_NAME="banner"
bm_banner_render() { printf '我的 Banner\n'; }
```

核心提供配置读写、路径护栏、钩子派发等接口，详见设计文档。

## 目录结构

```
.
├── bashmaster.sh        # 唯一被 .bashrc source 的入口
├── lib/                 # core / config / safe
├── plugins/             # banner、quickcmd、autocomplete、user/
├── install.sh
├── uninstall.sh
├── tests/
├── docs/
├── .github/workflows/ci.yml
└── .gitignore
```

## 安全清单 → 对应测试

| # | 风险 / 失效模式（Review Focus） | 对应测试文件 | 用例名 |
|---|---|---|---|
| 1 | 配置注入：单引号/双引号 payload（如 `$(touch /tmp/pwn)`）不得被执行 | `tests/test_config.sh` | `test_config_rejects_injection`、`test_config_rejects_double_quote_injection` |
| 2 | 符号链接逃逸：`plugins/user/*.sh` 指向安装目录外不得加载执行 | `tests/test_safe.sh` | `test_safe_rejects_symlink_escape` |
| 3 | 世界可写文件：配置/插件权限为 666 时拒绝执行/写入 | `tests/test_safe.sh` | `test_safe_rejects_world_writable` |
| 4 | 非交互零输出 / `BASHMASTER_DISABLE=1` 静默无副作用 | `tests/test_core.sh` | `test_non_interactive_silent`、`test_disable_silent` |
| 5a | quickcmd 畸形字段：标签/命令/注释含制表符或换行时拒绝写入 | `tests/test_quickcmd.sh` | `test_quickcmd_rejects_malformed_fields` |
| 5b | quickcmd 的 render/list 不执行：`$(...)` 等字面命令原样显示；只有 `bmq` 菜单/`run` 显式执行 | `tests/test_quickcmd.sh` | `test_quickcmd_never_executes`、`test_quickcmd_menu_and_run` |
| 5c | autocomplete 历史文本含多行或控制字符（CR/ESC 等）时整条丢弃，避免污染终端显示 | `tests/test_autocomplete.sh` | `test_parse_drops_multiline_and_control` |
| 5d | autocomplete 版本判定：Bash < 4 时判为不支持（按键绑定由 startup 的版本守卫保证） | `tests/test_autocomplete.sh` | `test_supported_version` |
| 5e | autocomplete 非交互式 shell 静默：不绑定按键、不产生输出 | `tests/test_autocomplete.sh` | `test_startup_noninteractive_silent` |
| 6 | 安装/卸载幂等与零残留：重复安装只写一行、卸载无残留 | `tests/test_install.sh` | `test_install_idempotent`、`test_install_single_bashrc_line`、`test_uninstall_no_residue`、`test_uninstall_rejects_non_bm_dir` |
| 附 | 锁所有权与死锁回收 | `tests/test_safe.sh` | `test_lock_acquire_success`、`test_lock_rejects_live_owner`、`test_lock_reclaims_dead_owner`、`test_lock_release_only_own` |
| 附 | banner art 文件校验：外部私有普通文件可复制进安装目录；符号链接/世界可写/缺失文件被拒绝 | `tests/test_banner.sh` | `test_banner_set_art_accepts_external_file`、`test_banner_set_art_rejects_symlink`、`test_banner_set_art_rejects_world_writable`、`test_banner_set_art_rejects_missing` |
| 附 | 短命令不劫持：已有同名函数/别名/PATH 命令时保留用户定义并告警，重复 source 不误告警 | `tests/test_core.sh` | `test_shortcut_name_conflict`、`test_shortcut_resource_is_quiet` |
| 附 | 只读 / 符号链接 `.bashrc` 的安装与卸载 | `tests/test_install.sh` | `test_readonly_bashrc_roundtrip`、`test_bashrc_symlink_preserved` |
| 附 | 相对 `--dir` 规范化：`.bashrc` 写绝对路径；标记行指向别处时拒绝卸载清理 | `tests/test_install.sh` | `test_install_relative_dir_bashrc_is_absolute`、`test_uninstall_relative_dir_rejects_mismatch` |
| 附 | 配置缺失自愈：CLI 重建默认配置而非静默失败 | `tests/test_core.sh` | `test_cli_recreates_missing_config` |

全量测试：`bash tests/run.sh`（76/76 PASS）+ `python3 tests/test_accept_keys.py`（22 项 PTY 端到端检查）。安装/卸载测试在临时 `HOME` 下进行，从不触碰真实 `~/.bashrc`。

## 许可证

待定。
