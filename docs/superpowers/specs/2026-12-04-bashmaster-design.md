# BashMaster 设计文档

- 日期：2026-12-04
- 状态：已批准（2026-12-04）；批准前不写实现代码、不提交
- 仓库：`/work/BashMaster`（当前为空仓库，分支 `master`，以本次需求为准从零设计）

## 1. 目标与动机

BashMaster 是一个 Bash 插件基座：统一加载、管理、使用插件，并向插件开发者提供稳定的接口。它自带三个插件，作为接口用法的示范：

1. **终端美化（banner）**：默认在交互式终端启动时显示彩色大字 "BashMaster"。重点不是那幅字，而是把"显示内容"做成可替换接口，为用户未来定制显示效果打下基础。
2. **快捷命令（quickcmd）**：开启后可显示 1–10 条快捷命令，每条可附一条可选注释（用户自行决定是否填写），注释显示在命令后面；用户可自由增删编辑每一条。触发方式同时支持"新终端启动时显示"和"触发命令随时调出"。
3. **历史补全（autocomplete）**：行尾按右方向键，把当前行补成最近一条前缀匹配的历史命令；只追加后缀。详见 `2026-12-05-autocomplete-design.md`。

动机：用户要一个干净、安全、稳定的 Bash 扩展基座，既能自己用，也能长期承载自定义插件。

## 2. 目标 / 非目标 / 反目标

**目标**
- 纯 Bash 实现，单一入口，插件可插拔。
- 三个内置插件（banner、quickcmd、autocomplete）。
- 安全、稳定、高效；安装目录可指定；卸载零残留。

**非目标**
- Web UI、守护进程、后台服务。
- 非 Bash 插件（Python/Node/编译型）。
- quickcmd 默认只显示与管理；只有用户通过 `bmq` 菜单显式选择时才执行（2026-12-05 修订）。

**反目标（做了就算失败）**
- 引入运行时外部依赖（如 jq、dialog、python）。
- 对配置/数据文件使用 `eval` 或 `source`。
- 在 `.bashrc` 写入超过一行的启动逻辑。
- 在未经用户显式选择的情况下自动执行快捷命令（`bmq` 菜单选择属于显式操作）。
- 守护进程、端口监听、缓存无限增长。

## 3. 约束

- 所有文件自包含在一个安装目录（默认 `~/.bashmaster`，安装时可用 `--dir` 指定）。
- `.bashrc` 只加一行，带行尾标记 `# bashmaster`，便于精确删除。
- 卸载删除该行与整个安装目录，零残留。
- 交互式 shell 才执行启动钩子；非交互式（scp/ssh 非交互命令、脚本）必须无输出、无副作用。
- 配置/数据文件必须白名单解析，禁止执行其内容。

## 4. 方案选择

### 4.1 管理入口（已与用户确认：纯 CLI）

| 方案 | 取舍 | 结论 |
|---|---|---|
| **A. 纯 CLI** | 一个 `bashmaster` 命令 + 子命令；零依赖、最贴合清洁与安全 | **已选** |
| B. 终端 TUI | 直观，但需 ANSI 键盘处理或 dialog/whiptail，增加依赖与复杂度 | 不选，与清洁性冲突 |
| C. CLI + TUI | 功能最全，工作量最大 | 不选，可后续作为插件扩展 |

### 4.2 插件发现契约（本次设计决定）

| 方案 | 取舍 | 结论 |
|---|---|---|
| **A. 约定式命名函数** | 文件名即插件名，函数名前缀固定；实现简单、可静态校验 | **已选** |
| B. 显式注册 API | 更灵活，但注册本身要执行代码，解析更复杂 | 不选 |

### 4.3 配置存储（本次设计决定）

| 方案 | 取舍 | 结论 |
|---|---|---|
| **A. 白名单 KEY=VALUE** | 逐行解析、键白名单、值原样赋值；无执行面 | **已选** |
| B. `source` shell 配置 | 简洁但等同执行任意代码，世界可写时是漏洞 | 不选 |
| C. JSON + jq | 引入外部依赖 | 不选 |

### 4.4 快捷命令触发（已与用户确认：二者都支持）

| 方案 | 取舍 | 结论 |
|---|---|---|
| **A. 启动显示 + 触发命令** | 同时提供 startup 与 command 两类钩子，为自定义留足空间 | **已选** |
| B. 仅启动显示 | 最简单，但运行时无法再调出 | 不选 |
| C. 仅触发命令 | 启动最干净，但失去开机提醒 | 不选 |

## 5. 架构

### 5.1 仓库结构（源码）

```
/work/BashMaster/
├── README.md
├── bashmaster.sh          # 唯一被 .bashrc source 的文件；核心 + 启动派发
├── lib/
│   ├── core.sh            # 插件注册表、钩子派发、CLI 分派
│   ├── config.sh          # 白名单配置读写、原子写
│   └── safe.sh            # 路径/权限/符号链接校验、 umask、锁
├── plugins/
│   ├── banner.sh          # 内置插件 1
│   ├── quickcmd.sh        # 内置插件 2
│   ├── autocomplete.sh    # 内置插件 3（Bash 4.0+）
│   └── user/              # 用户插件目录（升级保留；同名覆盖内置）
├── install.sh
├── uninstall.sh
├── tests/
│   ├── run.sh             # 纯 Bash 断言，无框架
│   ├── test_*.sh          # 分模块测试
│   └── test_accept_keys.py # 幽灵补全接受键的 PTY 端到端测试
├── .github/workflows/ci.yml
├── .gitignore
└── docs/superpowers/specs/2026-12-04-bashmaster-design.md
```

### 5.2 安装目录结构

```
<INSTALL_DIR>/             # 默认 ~/.bashmaster，可用 --dir 指定
├── bashmaster.sh
├── lib/{core,config,safe}.sh
├── plugins/{banner,quickcmd,autocomplete}.sh
├── plugins/user/          # 用户插件（升级时不动）
├── config/
│   ├── bm.conf            # 全局配置（白名单 KEY=VALUE）
│   ├── quickcmd.tsv       # 快捷命令数据，最多 10 行
│   └── art/               # set-art 复制进来的字符画
├── install.sh
└── uninstall.sh
```

### 5.3 启动流程（`bashmaster.sh`）

`bashmaster.sh` 双模式：被 `.bashrc` source 时按下列流程；被直接执行时跳过启动钩子，直接 `bm_cli_dispatch "$@"`（供非交互脚本调用 CLI）。

```
.bashrc 一行 source
  ├─ 非交互式？→ 立即返回（无输出、无副作用）
  ├─ BASHMASTER_DISABLE=1？→ 立即返回（逃生开关）
  ├─ 定位安装目录（BASH_SOURCE 解析 + 路径护栏）
  ├─ 载入 lib/{safe,config,core}.sh
  ├─ 读 config/bm.conf（白名单解析）→ 得到启用插件列表（唯一加载依据）
  ├─ 对每个启用插件：校验路径/权限 → source → 调用 bm_<name>_init
  ├─ 对每个支持 startup 的插件：调用 bm_<name>_startup
  │    ├─ banner：输出提示行 + 彩色大字（可被用户覆盖）
  │    ├─ quickcmd：若 QUICKCMD_STARTUP_SHOW=1，打印 1–10 条（含可选注释）
  │    └─ autocomplete：支持则绑定行尾右方向键；ghost 开启时额外绑定可打印键
  └─ 定义 bashmaster() / bm() / bmq() 函数（仅函数定义；同名已存在则保留用户定义并告警）
```

### 5.4 插件接口（ABI）

插件文件名即插件名，须匹配 `^[a-z][a-z0-9_]*$`（防止函数名注入）。插件可定义以下函数，均可选：

```bash
BM_PLUGIN_NAME="banner"      # 必须与文件名一致
BM_PLUGIN_VERSION="1.0.0"

bm_<name>_init()      { :; }   # 加载后调用一次
bm_<name>_startup()   { :; }   # 交互式 shell 启动时调用
bm_<name>_cli()       { :; }   # bashmaster <name> ... 时调用，收子命令为 $1
```

核心提供：

- `bm_plugin_load <name>`：在 `plugins/user/<name>.sh` 与 `plugins/<name>.sh` 中定位，用户插件优先；校验通过后 source。
- `bm_plugin_init_all` / `bm_plugin_startup_all`：按启用顺序派发。
- `bm_cli_dispatch "$@"`：先处理核心子命令，再交给 `bm_<name>_cli`。
- `bm_config_get <key>` / `bm_config_set <key> <value>`：白名单配置读写，原子写。
- `bm_safe_contains <dir> <path>`：路径必须在安装目录内（拒绝越界符号链接）。
- `bm_assert_private_file <path>`：拒绝世界可写 / 非属主文件。

**banner 的自定义接口**（本插件的核心价值）：

- 渲染函数 `bm_banner_render` 只负责输出文本；用户可在 `plugins/user/banner.sh` 中定义同名函数覆盖，或设置 `BANNER_ART_FILE` 指向安装目录内的自定义字符画文件。
- `bashmaster banner set-art <file>` 会把外部文件校验后复制到 `<INSTALL_DIR>/config/art/`，配置里只存相对路径（用户无需手动放置文件）。
- 渲染内容只读、不执行；允许 ANSI 颜色序列。

### 5.5 CLI 命令表

核心：

| 命令 | 作用 |
|---|---|
| `bashmaster list` | 列出插件及启用状态 |
| `bashmaster enable <name>` / `disable <name>` | 启停插件（只写 `BM_ENABLED_PLUGINS`，是插件加载的唯一依据） |
| `bashmaster config [get\|set] <key> [value]` | 查看/修改白名单配置 |
| `bashmaster version` | 版本（版本号在 `BM_VERSION` 单点定义） |
| `bashmaster help` | 帮助 |

插件：

| 命令 | 作用 |
|---|---|
| `bashmaster banner preview` | 预览当前字符画 |
| `bashmaster banner set-art <file>` | 复制外部字符画到 `config/art/` 并设为当前显示 |
| `bashmaster quickcmd add <label> -- <command> [--comment <note>]` | 新增（最多 10 条）；注释可选 |
| `bashmaster quickcmd remove <n>` | 删除第 n 条 |
| `bashmaster quickcmd edit <n> [--label <l>] [--command <c>] [--comment <note>]` | 编辑第 n 条（含注释） |
| `bashmaster quickcmd list \| show` | 列出编号/标签/命令（只显示不执行） |
| `bashmaster quickcmd menu` | 交互菜单：0 退出、1-10 在当前 shell 执行 |
| `bashmaster quickcmd run <序号>` | 直接执行第 n 条（`bmq <序号>` 等价） |
| `bashmaster quickcmd startup on\|off` | 开关"新终端启动时显示"（写 `QUICKCMD_STARTUP_SHOW`） |

短命令：`bm` = `bashmaster`；`bmq` 无参数打开交互菜单、`bmq N` 直接执行第 N 条、`bmq add ...` 等是 `bashmaster quickcmd ...` 的简写。三者都是函数，不增加 `.bashrc` 行数；若当前 shell 已有同名函数/别名/PATH 命令，保留用户定义并告警跳过该短命令，用全拼 `bashmaster ...` 仍可用全部功能。非交互脚本可直接运行 `<INSTALL_DIR>/bashmaster.sh <命令>` 调用 CLI（双模式，见 5.3）。

### 5.6 配置与数据格式

`config/bm.conf`（白名单键，值原样，不解析执行）：

```
BM_ENABLED_PLUGINS="banner quickcmd autocomplete"
BANNER_ART_FILE=""
QUICKCMD_STARTUP_SHOW=0
AUTOCOMPLETE_GHOST=0
```

插件是否加载只看 `BM_ENABLED_PLUGINS`，不再设各插件 `*_ENABLED` 键，避免双状态不一致。

`config/quickcmd.tsv`：每行 `序号<TAB>标签<TAB>命令<TAB>注释`，最多 10 行，序号为固定槽位 1–10。注释由用户可选填写，为空时显示时不输出；显示格式为 `序号. 标签  命令  # 注释`（无注释则省略 `#` 部分）。删除某条后该序号空出，新增时填入最小空位；`edit <n>` / `remove <n>` 中的 n 指固定槽位号。新增时校验标签/命令/注释不含制表符与换行；**默认只显示；只有 `bmq` 菜单选择或 `quickcmd run` 显式执行时才交给 shell。**

### 5.7 安装 / 卸载

- `install.sh [--dir PATH]`：默认 `~/.bashmaster`；目录已存在且非空且非本工具安装 → 拒绝，不覆盖用户数据；重复安装幂等。
- `.bashrc` 写入恰好一行：
  ```
  . "<INSTALL_DIR>/bashmaster.sh" # bashmaster
  ```
  安装前检测标记避免重复；用临时文件 + `mv` 原子替换。
- `uninstall.sh`：删除所有带 `# bashmaster` 标记的行；删除整个安装目录（含 `plugins/user/` 与 `config/art/`）；校验零残留。卸载会移除用户插件，执行前提示。

### 5.8 安全设计

- 路径护栏：`bm_safe_contains` 用物理路径比较，拒绝指向安装目录外的符号链接。
- 权限护栏：`bm_assert_private_file` 拒绝世界可写文件；写操作 `umask 077`。
- 禁止执行配置/数据：白名单键 + `printf -v` 赋值；插件名正则校验。
- 无网络、无端口、无守护进程。默认路径无 `eval`、不启动后台进程；按用户明确要求的机制例外：显式执行的快捷命令用 `builtin eval` 在当前 shell 运行；显式开启的幽灵补全用 `eval` 生成按键函数、每个按键起一个短命后台子 shell（内含 `sleep`）绘制灰色提示。
- 短命令不劫持：shell 启动时检测 `bashmaster` / `bm` / `bmq` 是否已有同名函数、别名或 PATH 命令；冲突则保留用户定义并告警，跳过该短命令；安装时对 PATH 级冲突另做告警。
- 非交互式 shell 直接返回；`BASHMASTER_DISABLE=1` 全局逃生开关。
- 并发写：CLI 修改配置/数据时用目录锁文件（含 pid 所有权校验），避免多终端竞态。
- 原子写：同目录临时文件 + `mv`，避免半写文件。

### 5.9 性能设计

- 启动路径以 Bash 内建为主（`[[ ]]`、`read`、`printf`、glob）；权限护栏用 `stat` 读取 mode，是唯一的外部命令。
- 只 source 启用插件；字符画存在变量/heredoc，不调 `cat`。
- CLI 函数仅定义，不预解析参数。

## 6. 分阶段实施（供后续计划使用）

1. **框架**：核心 `bashmaster.sh` + `lib/` 三件套 + 配置/安全原语 + 测试骨架。
2. **插件一 banner**：彩色大字 + 可覆盖渲染接口 + 预览/设置命令。
3. **插件二 quickcmd**：增删编辑、启动显示、触发命令、10 条上限。
4. **安装/卸载**：幂等安装、单行 `.bashrc`、零残留卸载。
5. **审查与测试**：ShellCheck、全量测试、README 安全清单 → 测试映射。

## 7. 由实现者决定的小事（无需再问用户）

- 具体 ANSI 配色与字符画样式。
- 版本号初始值（单点 `BM_VERSION`）。
- 短命令名 `bm` / `bmq` / `bashmaster` 的冲突规避：安装时对 PATH 中的同名命令告警；shell 启动时用 `declare -F` / `type -t` 检测函数、别名、内建与 PATH 命令，冲突则保留用户定义、打印告警并跳过该短命令；三个短命令互不依赖，全拼 `bashmaster` 始终可用（若它本身冲突则用 `<INSTALL_DIR>/bashmaster.sh` 直接执行）。
- 文档语言：中文文档、英文标识符。
- 测试框架：纯 Bash 脚本断言，不引外部库。

## 8. 批准状态

- 2026-12-04：用户批准整体设计，并确认"只显示不执行"。
- 追加需求（已并入本文档）：每条快捷命令可带一条可选注释，由用户管理，显示在命令后面。

## 9. 审查后补充的决定（2026-12-04）

- 插件加载状态只有 `BM_ENABLED_PLUGINS` 一个来源；删除原 `BANNER_ENABLED` / `QUICKCMD_ENABLED`，避免双状态不一致。
- `bashmaster quickcmd enable|disable` 改名为 `bashmaster quickcmd startup on|off`，明确它只控制启动显示。
- 快捷命令用固定槽位 1–10；删除留空，新增填最小空位。
- `banner set-art <file>` 把外部文件校验后复制到 `<INSTALL_DIR>/config/art/`，配置只存相对路径。

## 10. 2026-12-05 修订

- 启动只显示 banner；`QUICKCMD_STARTUP_SHOW` 默认改为 `0`，需要时用 `quickcmd startup on` 开启。
- `bmq` 改为交互菜单：`0` 退出，`1-10` 执行对应槽位；`bmq 3` 直接执行第 3 条；`bmq add ...` 等仍是 `bashmaster quickcmd ...` 的简写，全拼保留。
- 快捷命令执行使用 `builtin eval` 在**当前 shell** 运行（支持 `cd`、别名）；数据文件权限 `0600` 且仅属主可写。只应添加可信命令。渲染/列出仍然不执行。
- banner 改为紧凑的 4 行细线 figlet，大小写混合，使用**固定小缩进**（8 空格）而不是按终端宽度绝对居中，避免窗口缩放时错位。
- 幽灵补全为**实验性、默认关闭**（`AUTOCOMPLETE_GHOST=0`），按用户明确要求实现：`bashmaster autocomplete ghost on` 绑定可打印键，每个按键后起一个短命后台子 shell（含外部 `sleep`），在 readline 重绘后于行尾绘制灰色后缀。右方向键 `\e[C`/`\eOC` 与 End `\e[F`/`\eOF`/`\e[4~`/`\e[8~` 接受。每个按键都会触发重绘，可能出现闪烁、缩放残影和与其它 readline 绑定的冲突，属于已知限制；`ghost off` 恢复默认绑定。
