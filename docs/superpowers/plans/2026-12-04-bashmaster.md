# BashMaster Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 从零构建 BashMaster 基座：单一入口 + 插件接口 + 两个内置插件（banner、quickcmd）+ 安装/卸载，满足清洁、安全、高效约束。

**Architecture:** `bashmaster.sh` 为唯一入口（被 source 时加载并派发启动钩子，被直接执行时作为 CLI）；`lib/{safe,config,core}.sh` 提供路径/权限护栏、白名单配置、插件加载与 CLI 分派；插件用约定式 `bm_<name>_init/startup/cli` 钩子接入；全部文件自包含单一安装目录，`.bashrc` 仅一行带标记。

**Tech Stack:** 纯 Bash（兼容 3.2+，不使用关联数组）、ShellCheck、纯 Bash 测试脚本。

**Spec:** `docs/superpowers/specs/2026-12-04-bashmaster-design.md`

## Global Constraints

- 纯 Bash；禁止运行时外部依赖（jq / dialog / python）。`stat` 仅用于权限位检查，需带 BSD 回退。
- 禁止 `eval`，禁止 `source` 配置/数据文件；配置用白名单键 + `printf -v` 赋值。
- `.bashrc` 恰好写入一行，行尾标记 `# bashmaster`，安装前去重。
- 所有文件自包含单一安装目录（默认 `~/.bashmaster`；`install.sh --dir PATH` 可指定）。
- 卸载零残留：删标记行 + 整个安装目录（含 `cache/`、`plugins/user/`）。
- 非交互式 shell：被 source 时立即返回，零输出零副作用；`BASHMASTER_DISABLE=1` 全局逃生。
- 插件名必须匹配 `^[a-z][a-z0-9_]*$`；函数名前缀固定为 `bm_<name>_`。
- 配置键白名单，由 `bm_config_register_keys` 注册；值不含换行。
- 路径护栏：拒绝指向安装目录外的符号链接；拒绝世界可写文件；写操作 `umask 077`。
- 并发写用锁文件（含 pid 所有权校验，可回收死锁）；写文件用同目录临时文件 + `mv` 原子替换。
- 版本号单点 `BM_VERSION`，定义在 `bashmaster.sh`。
- quickcmd 固定槽位 1–10；删除留空，新增填最小空位；命令只显示不执行；每条可选注释显示在命令后 `# 注释`。
- **不提交（用户明确要求）**：所有变更保留在工作区，不执行 `git commit` / 推送。

## Review Focus

1. **配置注入**：`BM_ENABLED_PLUGINS='$(touch /tmp/pwn)'` 这类值不得被执行 → Task 2 加注入测试（`bm_config_load` 后断言文件不存在）。
2. **符号链接逃逸**：`plugins/user/evil.sh` 指向安装目录外 → 不得加载执行 → Task 1 加 `bm_safe_file` 拒绝测试。
3. **世界可写文件**：配置/插件文件权限为 666 → 拒绝执行/写入 → Task 1 加 `bm_assert_private_file` 拒绝测试。
4. **非交互零输出**：`bash -c '. <dir>/bashmaster.sh'` → 无输出、无函数副作用 → Task 3 加启动守卫测试；`BASHMASTER_DISABLE=1` 同理。
5. **quickcmd 畸形字段**：标签/命令/注释含制表符、换行、`$()` → 拒绝写入且显示时不执行 → Task 5 加畸形字段测试。
6. **安装/卸载幂等与零残留**：重复安装 `.bashrc` 不出现第二行；卸载后无残留 → Task 6 加测试。

---

### Task 1: 测试骨架与安全原语

**Files:**
- Create: `tests/helpers.sh`
- Create: `tests/run.sh`
- Create: `tests/test_safe.sh`
- Create: `lib/safe.sh`

**Interfaces:**
- Produces:
  - `bm_test_init` / `bm_test_cleanup`：创建/清理 `BM_TEST_TMP`。
  - `assert_eq <actual> <expected> <msg>`、`assert_true <condition> <msg>`、`assert_contains <haystack> <needle> <msg>`、`assert_exit_code <expected> -- <cmd...>`；失败累加 `TEST_FAILURES`。
  - `bm_safe_contains <dir> <path>`：0 = path 的物理父目录在 dir 内。
  - `bm_safe_file <dir> <path>`：0 = contains + 普通文件 + 非符号链接 + 存在。
  - `bm_assert_private_file <path>`：0 = 普通文件、属主为当前用户、非世界可写。
  - `bm_write_file <dest>`：从 stdin 读，同目录临时文件 + `mv`，`umask 077`。
  - `bm_lock_acquire <lockfile>` / `bm_lock_release <lockfile>`：基于 `mkdir`/`kill -0` 的锁，可回收死锁。
  - 每个 `tests/test_*.sh` 必须定义 `run_tests`；`tests/run.sh` source 全部测试文件并调用各自 `run_tests`。

- [ ] **Step 1: 写失败测试（路径/权限护栏）**

在 `tests/test_safe.sh` 中定义 `test_safe_rejects_symlink_escape`、`test_safe_rejects_world_writable`、`test_write_file_is_atomic`。断言：
- 在 `BM_TEST_TMP/allowed/` 外创建目标文件，`plugins/user/evil.sh` 符号链接指向它 → `bm_safe_file "$BM_TEST_TMP/allowed" ".../evil.sh"` 返回非 0。
- `chmod 666` 的文件 → `bm_assert_private_file` 返回非 0。
- `bm_write_file` 写入中途不留下 `.tmp` 文件；写入后权限非世界可写。

- [ ] **Step 2: 运行测试确认失败**

Run: `bash tests/run.sh`
Expected: FAIL（函数未定义）。

- [ ] **Step 3: 实现 `lib/safe.sh`**

按接口实现。目录解析用 `${p%/*}` / `${p##*/}` + `cd -P && pwd -P`（纯 Bash，不用 `dirname`/`readlink`）；世界可写位用 `stat -c %a` 并回退 `stat -f %Lp`；`bm_write_file` 写入 `dest.tmp.$$` 后 `mv`；锁用 `mkdir` 创建 `lockfile.d` 并写入 `$$`，`kill -0` 判断死锁后回收。

- [ ] **Step 4: 运行测试确认通过**

Run: `bash tests/run.sh`
Expected: PASS。

---

### Task 2: 白名单配置读写

**Files:**
- Create: `lib/config.sh`
- Create: `tests/test_config.sh`
- Modify: `tests/run.sh`（在列表加入 `test_config.sh`）

**Interfaces:**
- Consumes: `bm_write_file <dest>`、`bm_assert_private_file <path>`（Task 1）。
- Produces:
  - `bm_config_register_keys KEY...`：追加允许键。
  - `bm_config_is_allowed KEY`：0 = 允许。
  - `bm_config_defaults`：设置 `BM_ENABLED_PLUGINS="banner quickcmd"`、`BANNER_ART_FILE=""`、`QUICKCMD_STARTUP_SHOW=1`。
  - `bm_config_load <file>`：逐行读 `KEY=VALUE`，跳过空行/注释，键必须在白名单，去掉值的成对引号，用 `printf -v "$key" '%s' "$value"` 赋值。
  - `bm_config_get <key>`：打印值。
  - `bm_config_set <key> <value>`：校验键与值（无换行）后更新变量，重写整个配置文件（用 `bm_write_file`）。

- [ ] **Step 1: 写失败测试（含注入用例）**

在 `tests/test_config.sh` 定义 `test_config_load_safe`、`test_config_rejects_injection`、`test_config_set_roundtrip`。断言：
- 文件含 `BANNER_ART_FILE="a b"` → `bm_config_get BANNER_ART_FILE` 输出 `a b`。
- 写入 `BM_ENABLED_PLUGINS='$(touch $BM_TEST_TMP/pwn)'` 后 `bm_config_load` → `$BM_TEST_TMP/pwn` 不存在。
- `bm_config_set QUICKCMD_STARTUP_SHOW 0` 后重新 load → 值为 `0`。

- [ ] **Step 2: 运行测试确认失败**

Run: `bash tests/run.sh`
Expected: FAIL。

- [ ] **Step 3: 实现 `lib/config.sh`**

按接口实现。键白名单存索引数组（Bash 3.2 兼容）；`printf -v` 天然不解析 `$()`，不能用 `eval`/`source`。重写文件时按注册顺序逐键输出 `KEY="value"`。

- [ ] **Step 4: 运行测试确认通过**

Run: `bash tests/run.sh`
Expected: PASS。

---

### Task 3: 核心加载与 CLI 派发

**Files:**
- Create: `lib/core.sh`
- Create: `bashmaster.sh`
- Create: `tests/test_core.sh`
- Modify: `tests/run.sh`（加入 `test_core.sh`）

**Interfaces:**
- Consumes: Task 1、Task 2 全部接口。
- Produces:
  - `BM_VERSION="0.1.0"`（单点，在 `bashmaster.sh`）。
  - `BM_BM_DIR`：安装目录（物理路径）。
  - `bm_plugin_is_valid_name <name>`：0 = 匹配 `^[a-z][a-z0-9_]*$`。
  - `bm_plugin_load <name>`：在 `plugins/user/<name>.sh` 后 `plugins/<name>.sh` 定位；校验名字、`bm_safe_file`、`bm_assert_private_file`；source 后校验 `BM_PLUGIN_NAME == name`。
  - `bm_plugin_init_all` / `bm_plugin_startup_all`：按 `BM_ENABLED_PLUGINS` 顺序，用 `declare -F` 判断可选钩子存在再调用。
  - `bm_cli_dispatch <args...>`：核心命令 `list|enable|disable|config|version|help`；若 `$1` 是启用插件且 `bm_<name>_cli` 存在，则 `shift` 后转交。
  - `bashmaster.sh` 双模式：source 时非交互/`BASHMASTER_DISABLE=1` 立即返回；否则载入 lib、config defaults/load、加载并 init 插件、交互时调用 startup hooks、定义 `bashmaster()`/`bm()`/`bmq()`。直接执行时载入后直接 `bm_cli_dispatch "$@"`。

- [ ] **Step 1: 写失败测试（启动守卫 + 派发）**

在 `tests/test_core.sh` 定义 `test_non_interactive_silent`、`test_disable_silent`、`test_cli_help_and_version`、`test_plugin_name_validation`。断言：
- `out=$(bash -c '. "$BM_TEST_TMP/bashmaster.sh"' 2>&1)` → `$out` 为空。
- `BASHMASTER_DISABLE=1 bash -c '. ...'` → 无输出、`bm_cli_dispatch` 未定义。
- `bash "$BM_TEST_TMP/bashmaster.sh" version` → 输出含 `BM_VERSION` 值。
- `bm_plugin_is_valid_name "bad-name"` 返回非 0。

- [ ] **Step 2: 运行测试确认失败**

Run: `bash tests/run.sh`
Expected: FAIL。

- [ ] **Step 3: 实现 `lib/core.sh` 与 `bashmaster.sh`**

按接口实现。安装目录从 `${BASH_SOURCE[0]%/*}` 解析（纯 Bash）；直接执行判定用 `[[ "${BASH_SOURCE[0]}" == "$0" ]]`。`bm()` 转发 `bashmaster "$@"`；`bmq()` 转发 `bashmaster quickcmd show`（quickcmd 未启用时输出提示并返回非 0）。

- [ ] **Step 4: 运行测试确认通过**

Run: `bash tests/run.sh`
Expected: PASS。

---

### Task 4: banner 插件（含可覆盖渲染接口）

**Files:**
- Create: `plugins/banner.sh`
- Create: `tests/test_banner.sh`
- Modify: `tests/run.sh`（加入 `test_banner.sh`）

**Interfaces:**
- Consumes: `BM_BM_DIR`、`bm_config_register_keys/get/set`、`bm_safe_contains`、`bm_assert_private_file`、`bm_write_file`（Task 1–3）。
- Produces:
  - `BM_PLUGIN_NAME="banner"`、`BM_PLUGIN_VERSION="1.0.0"`。
  - `bm_banner_init`：注册 `BANNER_ART_FILE` 键。
  - `bm_banner_render`：输出字符画。优先 `BANNER_ART_FILE`（仅当 `bm_safe_contains "$BM_BM_DIR" "$path"` 且 `bm_assert_private_file` 通过时用纯 Bash `while read` 输出），否则输出内置彩色 "BashMaster"（ANSI 转义 + printf）。可被用户在 `plugins/user/banner.sh` 中重定义覆盖。
  - `bm_banner_startup`：调用 `bm_banner_render`。
  - `bm_banner_cli <subcommand> [args]`：`preview` 调用 render；`set-art <file>` 校验源文件为普通私有文件后复制到 `config/art/`，文件名清洗为 `[a-z0-9_.-]`（否则 `art_<pid>`），设置 `BANNER_ART_FILE="config/art/<name>"`。

- [ ] **Step 1: 写失败测试**

在 `tests/test_banner.sh` 定义 `test_banner_default_render`、`test_banner_set_art`、`test_banner_set_art_rejects_outside_path`。断言：
- `bm_banner_render` 输出含 `BashMaster` 且含 ANSI 转义序列。
- `set-art` 后 `BANNER_ART_FILE` 以 `config/art/` 开头，且该文件存在于 `BM_BM_DIR` 下。
- 指向安装目录外的文件 → `set-art` 返回非 0，配置不变。

- [ ] **Step 2: 运行测试确认失败**

Run: `bash tests/run.sh`
Expected: FAIL。

- [ ] **Step 3: 实现 `plugins/banner.sh`**

按接口实现。内置字符画用 heredoc 存入变量，避免启动期 `cat`。`set-art` 复制用纯 Bash 管道：`while IFS= read -r line; do printf '%s\n' "$line"; done < "$src" | bm_write_file "$dest"`。

- [ ] **Step 4: 运行测试确认通过**

Run: `bash tests/run.sh`
Expected: PASS。

---

### Task 5: quickcmd 插件（含可选注释）

**Files:**
- Create: `plugins/quickcmd.sh`
- Create: `tests/test_quickcmd.sh`
- Modify: `tests/run.sh`（加入 `test_quickcmd.sh`）

**Interfaces:**
- Consumes: `BM_BM_DIR`、`bm_config_register_keys/get/set`、`bm_write_file`、`bm_lock_acquire/release`（Task 1–3）。
- Produces:
  - `BM_PLUGIN_NAME="quickcmd"`、`BM_PLUGIN_VERSION="1.0.0"`。
  - `bm_quickcmd_init`：注册 `QUICKCMD_STARTUP_SHOW` 键；数据文件 `BM_BM_DIR/config/quickcmd.tsv`，每行 `idx<TAB>label<TAB>command<TAB>comment`。
  - `bm_quickcmd_render`：按 idx 升序输出 `%2d. %s  %s`；comment 非空时追加 `  # %s`；不执行命令。
  - `bm_quickcmd_cli <sub>`：
    - `add <label> -- <command> [--comment <note>]`：校验字段无制表符/换行；找最小空槽（1–10），满则返回非 0。
    - `remove <n>`：删除槽位 n，留空。
    - `edit <n> [--label <l>] [--command <c>] [--comment <note>]`：仅更新给定字段。
    - `list` / `show`：调用 render。
    - `startup on|off`：写 `QUICKCMD_STARTUP_SHOW`。
  - `bm_quickcmd_startup`：仅当 `QUICKCMD_STARTUP_SHOW=1` 时调用 render。
  - 所有写操作先 `bm_lock_acquire`，结束 `bm_lock_release`。

- [ ] **Step 1: 写失败测试（含畸形字段 + 槽位规则）**

在 `tests/test_quickcmd.sh` 定义 `test_quickcmd_add_and_render_with_comment`、`test_quickcmd_fixed_slots`、`test_quickcmd_rejects_malformed_fields`、`test_quickcmd_never_executes`。断言：
- add 后 render 输出形如 ` 1. 磁盘  df -h  # 查看磁盘占用`。
- add 三条后 remove 2，再 add → 新条目槽位为 `2`。
- label 含 `%s\n` 或 command 含 `$(touch ...)` → add 返回非 0，且 touch 未发生。
- 渲染后的文本不含 touch 产生的文件（证明只显示不执行）。

- [ ] **Step 2: 运行测试确认失败**

Run: `bash tests/run.sh`
Expected: FAIL。

- [ ] **Step 3: 实现 `plugins/quickcmd.sh`**

按接口实现。TSV 读写用 `IFS=$'\t' read -r idx label cmd note`；字段校验用 `[[ $v == *$'\t'* || $v == *$'\n'* ]]`；最小空槽用 1–10 循环检查已用 idx；写文件用 `bm_write_file`。

- [ ] **Step 4: 运行测试确认通过**

Run: `bash tests/run.sh`
Expected: PASS。

---

### Task 6: 安装 / 卸载

**Files:**
- Create: `install.sh`
- Create: `uninstall.sh`
- Create: `tests/test_install.sh`
- Modify: `tests/run.sh`（加入 `test_install.sh`）

**Interfaces:**
- Consumes: 无（安装脚本自包含，运行时不依赖 lib）。
- Produces:
  - `install.sh [--dir PATH]`：默认 `~/.bashmaster`；目标非空且非本工具安装 → 拒绝；复制文件（跳过已存在的 `plugins/user/`）；创建 `config/art/`、`cache/`；写 `.bashrc` 一行 `. "<dir>/bashmaster.sh" # bashmaster`（去重，原子写）；幂等。
  - `uninstall.sh [--dir PATH] [--yes]`：删除 `.bashrc` 中所有含 `# bashmaster` 的行；删除整个安装目录（含 user 插件与 cache）；非 TTY 无需确认；校验零残留。

- [ ] **Step 1: 写失败测试（幂等 + 零残留）**

在 `tests/test_install.sh` 定义 `test_install_single_bashrc_line`、`test_install_idempotent`、`test_uninstall_no_residue`。使用 `BM_TEST_TMP` 作为 HOME 与安装目录，断言：
- 安装两次后 `.bashrc` 含标记的行数 == 1。
- 安装目录含 `bashmaster.sh`、`lib/`、`plugins/`、`config/bm.conf`。
- 卸载后标记行为 0、安装目录不存在、`.bashrc.bm.*` 临时文件不存在。

- [ ] **Step 2: 运行测试确认失败**

Run: `bash tests/run.sh`
Expected: FAIL。

- [ ] **Step 3: 实现 `install.sh` 与 `uninstall.sh`**

按接口实现。安装用 `cp -R`（安装期允许外部命令）到目标，保留 `plugins/user/`；判断是否本工具安装看 `config/bm.conf` 是否存在。`.bashrc` 用临时文件 + `mv` 原子替换，按标记过滤去重。卸载同样原子重写 `.bashrc`，再 `rm -rf` 安装目录。

- [ ] **Step 4: 运行测试确认通过**

Run: `bash tests/run.sh`
Expected: PASS。

---

### Task 7: 全量校验与文档收尾

**Files:**
- Modify: `README.md`（追加"安全清单 → 对应测试"映射表）

**Interfaces:**
- Consumes: 全部测试文件与实现文件。

- [ ] **Step 1: 运行全量测试**

Run: `bash tests/run.sh`
Expected: PASS，输出通过用例数。

- [ ] **Step 2: 运行静态检查**

Run: `command -v shellcheck >/dev/null && shellcheck -S warning bashmaster.sh lib/*.sh plugins/*.sh install.sh uninstall.sh tests/*.sh || echo "shellcheck 未安装，跳过"`
Expected: 无 warning 及以上告警；若未安装则显示跳过。

- [ ] **Step 3: 补齐 README 安全映射表**

追加表格，每行对应 Review Focus 的一条输入/失效模式与其测试文件与用例名。

- [ ] **Step 4: 最终核验**

Run: `bash tests/run.sh && git status --short`
Expected: 测试 PASS；工作区仅含新增/修改文件，**无提交**。

---

## Self-Review

- **Spec coverage**：设计文档 §1–§9 均有对应任务；§8 追加的"可选注释"落在 Task 5；双模式落在 Task 3；清洁性落在 Task 6。
- **Step scan**：每步只决定一件事；测试步骤给出具体断言，实现步骤给出签名与关键算法，无 TBD。
- **Type consistency**：`bm_safe_*` / `bm_config_*` / `bm_plugin_*` / `bm_banner_*` / `bm_quickcmd_*` 命名在各任务一致；`BM_PLUGIN_NAME`、`BM_ENABLED_PLUGINS`、`QUICKCMD_STARTUP_SHOW`、`BANNER_ART_FILE` 拼写一致。
- **Review Focus**：6 条均已绑定到 Task 1/2/3/5/6 的测试。
- **Proportion**：计划只记录决策与接口，未写出函数体。
