# DeepSeek Harness Rust（deepseek-harness-rs）Docker 镜像

基于 [aogg/deepseek-harness-rs](https://github.com/aogg/deepseek-harness-rs)（[qiu7824/deepseek-harness-rs](https://github.com/qiu7824/deepseek-harness-rs) 官方仓库的 aogg fork，fork 不带 tag，默认用 `main` 分支、也兼容 commit SHA）源码编译的 Docker 镜像。主 Rust 仓库已不再跟踪任何 JS，只提供 `dsh` 二进制与 `config/agent-presets`；Web 前端、内置 8 插件与运行时内核已全部拆分到独立 JS 资产仓库 [aogg/deepseek-harness-rs-js](https://github.com/aogg/deepseek-harness-rs-js)（同样不带 tag，默认用 `main` 分支或 commit SHA）。JS 资产在镜像构建期按 `JS_ROOT` 约定放到可执行文件邻接目录 `/opt/dsh`（`/opt/dsh/dist/web` + `/opt/dsh/plugins` + `/opt/dsh/runtime-js`），`dsh web` 默认即可发现；其中 `dist/web` 前端产物由镜像构建期执行 js 仓标准构建命令（`npm ci` + `npm run build`，镜像零逻辑）产出（见下方「JS 资产构建链」小节）。

与 node 版 [deepseek-harness](../deepseek-harness/) 的差异：

- rust 实现的 Harness，web 入口 `deepseek-harness-rs web --host <h> --port <p>`；`--host` 官方直接接受 `0.0.0.0`（只打 WARNING），不需要 node 版的 profile 配置层覆盖
- 插件管理对齐官方走 pnpm（镜像内置 pnpm 11 + Node 24）：`dsh plugin add/remove/list` 与 Web 设置→插件、插件市场都调用 pnpm 安装，支持 npm 包、Git 来源（`github:owner/repo[#ref]` 等）、本地目录与 tarball；既支持纯 Web 插件（`dsh.client.platform=web`），也支持声明 `dsh.bundle.patch` 的 Node 宿主/混合插件（宿主半部由内置 Node 24 插件宿主运行）
- 会话内执行命令使用 bubblewrap 沙箱；代码检索优先使用 `<exe目录>/runtime/search/rg`（镜像已放钉版 musl rg 15.2.0，apt ripgrep 作 PATH 兜底）
- Web 前端成品、内置 8 插件与运行时内核（`runtime-js/`）来自独立 JS 仓库，按 `JS_ROOT` 目录约定消费；主 Rust 仓库不再包含任何 JS

## adockero/deepseek-harness-rs:233ba78 镜像标签（源码编译原装）

- `adockero/deepseek-harness-rs:233ba78` - 从 fork 源码 commit `233ba78`（= `233ba78ad437f2293a1ff590ca513e5087a07ad4`，历史上游 main HEAD，2026-10-19）编译的原装镜像（rust:1.97 + cargo-chef 编译 + debian:trixie-slim 运行）
- `adockero/deepseek-harness-rs:latest` - 由「合并组装工作流」每次组装两个 main 滚动中间镜像（bin-main + assets-main）的最新产物：`dsh` 二进制与 `config/agent-presets` 来自 Rust 编译中间镜像、`dist/web` / 内置 8 插件 / `runtime-js` 来自 JS 资产中间镜像，合并阶段全程零 Rust 编译；latest 为滚动覆盖标签，恒对应 main 最新（详见下方「构建流程」小节）
- 换源码版本 = 先跑工作流 A / B（输入留空默认 main）出中间镜像，再跑合并组装工作流（输入留空即可，只剩 build_my 可勾选，无任何 SHA 输入）；最终镜像只由 `Dockerfile.merge` 构建（用户拍板 2026-12-29：主构建文件只处理 Rust 并改名 `Dockerfile.rust`，一体化本地 `docker build` 已随 js/final 阶段移除而取消）

### 构建参数（build-args）

| 构建参数 | 默认值 | 说明 |
|---------|-------|------|
| `ARGS_DSH_RS_REPO` | `https://github.com/aogg/deepseek-harness-rs.git` | 主 Rust 仓库，提供 `dsh` 二进制与 `config/agent-presets` |
| `ARGS_DSH_RS_REF` | `main` | 主 Rust 仓库 ref（分支名 / commit SHA / tag）；workflow 会先把 `main` 解析为 40 位 commit SHA 再传入，本地手工构建可直接传 `main` 或 SHA |
| `ARGS_CARGO_JOBS` | `4` | cargo 并行作业数（默认对齐 GitHub Actions 4 核） |

`ARGS_DSH_JS_REPO` / `ARGS_DSH_JS_REF` 已随一体化构建取消（2026-12-29 职责拆分）：JS 资产由工作流 B 以 js 仓检出目录为构建上下文经 `Dockerfile.assets` 构建，换 JS 版本走工作流 B 的 `js_ref` 输入。

工作流 A（Rust 编译，`deepseek-harness-rs-build-rs.yml`）的缓存 scope 沿用 `deepseek-harness-rs`（与历史构建同键，存量缓存直接命中）：修改 `Dockerfile.rust` 后的第一次构建为冷缓存（预计 12 分钟以上），之后同源码重跑约 1–2 分钟；其余工作流的 scope 分配见下方「构建流程」小节。工作流 B 有依赖缓存：scope `deepseek-harness-rs-js-assets`，lockfile 不变时 npm 依赖层直接命中（2026-12-25 起镜像零逻辑，依赖安装只用 npm）。

### 构建流程（GitHub Actions 三工作流拆分）

2026-12-24 起，镜像构建从单一工作流拆为三个，旧一体化工作流 `deepseek-harness-rs.yml` 已删除（文件在 git 历史中可随时恢复）。镜像构建文件分工（用户拍板 2026-12-29：主构建文件只处理 Rust）：`Dockerfile.rust`（只编译 Rust，由一体化主 `Dockerfile` 改名并移除 js/final 阶段，旧文件名已不存在）→ `Dockerfile.assets`（JS 资产三目录）→ `Dockerfile.merge`（唯一最终镜像构建文件，产出 `latest`；`my` 变体由 `deepseek-harness-rs/my/Dockerfile` 叠加）：

| 工作流文件 | 对应仓库 | 职责 | 产物 |
|------|------|------|------|
| `.github/workflows/deepseek-harness-rs-build-rs.yml` | aogg/deepseek-harness-rs（Rust 主仓） | 只编译 Rust（构建文件 `Dockerfile.rust`，`target=artifacts`，零 JS 零 apt），保留全部三层缓存 | 中间镜像 `adockero/deepseek-harness-rs:bin-main`（滚动覆盖） |
| `.github/workflows/deepseek-harness-rs-build-js.yml` | aogg/deepseek-harness-rs-js（JS 资产仓） | 镜像零逻辑构建三目录再打包：以 js 仓检出目录为构建上下文，镜像只执行 js 仓标准命令 `npm ci` + `npm run build` 产出 `dist/web`（无上游参数、无断言、无补丁，见下方「JS 资产构建链」）；不再内置任何构建逻辑 | 中间镜像 `adockero/deepseek-harness-rs-js:assets-main`（滚动覆盖） |
| `.github/workflows/deepseek-harness-rs-merge.yml` | 不对应源码仓（合并组装） | 拉两个中间镜像做 COPY 组装 + apt/rg/entrypoint 层，零 Rust 编译；勾选 build_my 追加构建 `:my` | 最终镜像 `latest`（滚动覆盖）；勾选 build_my 时追加 `:my` |

产物全部为滚动覆盖标签（bin-main / assets-main / latest，每次运行覆盖，无版本标签堆积，用户决策 2026-12-24）。

手动出镜像的常见路径（均为 workflow_dispatch 手动触发，全部输入留空即可、无 SHA 输入；标签策略 2026-12-24 起钉版重建已随版本标签一并取消）：

- 出最新版：工作流 A（rs_ref 留空默认 main）→ 工作流 B（js_ref 留空）→ 工作流 C（输入留空，只剩 build_my 可勾选）；B 与 A 互不依赖可并行
- 只改 JS：B → C，Rust 侧完全不动
- my 变体：C 勾选 build_my，基底恒为本次刚推送的 latest
- 手动跑 C 不编译 Rust 的前提：`bin-main` 与 `assets-main` 已在 Docker Hub；缺失时 C 前置检查秒级失败并在日志提示先跑 A 或 B
- 历史版本不可按标签回取（标签策略 2026-12-24：全部为滚动覆盖标签、无版本标签堆积）；镜像内 `/opt/dsh/PACKAGE.json` 的 `version` 字段记录了构建时的源码 7 位短哈希，可用于追溯

缓存 scope 分配：A 沿用 `deepseek-harness-rs`（与历史构建同键，存量缓存直接命中）；C 组装层用独立 `deepseek-harness-rs-merge`；my 用独立 `deepseek-harness-rs-my`；B 用独立 `deepseek-harness-rs-js-assets`（2026-12-24 起含前端构建层；此前 B 不配缓存——当时无编译层）。注意 10 GB 是仓库级总配额，scope 只隔离可见性、不隔离配额。

换 JS 仓库或版本（例如钉 JS 仓 commit SHA）：走工作流 B 的 `js_ref` 输入 → 再跑工作流 C。本地手工构建（可选）示例：

```bash
# 资产中间镜像（对应工作流 B）：js 仓新鲜 clone 后以检出目录为上下文
git clone --depth 1 https://github.com/aogg/deepseek-harness-rs-js.git /tmp/dsh-js
docker build -f deepseek-harness-rs/Dockerfile.assets -t adockero/deepseek-harness-rs-js:assets-local /tmp/dsh-js

# 最终镜像（对应工作流 C）：bin/assets 指向两个中间镜像（本地 tag 或 Docker Hub tag 均可）
docker buildx build \
  --build-context bin=adockero/deepseek-harness-rs:bin-main \
  --build-context assets=adockero/deepseek-harness-rs-js:assets-main \
  -f deepseek-harness-rs/Dockerfile.merge \
  -t adockero/deepseek-harness-rs:local \
  deepseek-harness-rs
```

### JS 资产构建链（镜像零逻辑：只执行 js 仓标准命令）

2026-12-25 起，镜像侧不再内置任何 JS 构建逻辑（旧共享脚本 `build-js-assets.sh` 已整体删除：浅克隆上游 monorepo、历史提取 dist/plugins 基底、fork 补丁、修订号重算、产物断言等 10 步全部下线）。`Dockerfile.assets` 只做最普通的事——执行 JS 资产源码仓库自己提供的标准命令（原一体化主 `Dockerfile` 的 js 阶段已随 2026-12-29 职责拆分移除）：

1. `npm ci`（按 js 仓根锁文件安装依赖；标准参数 `--no-audit --no-fund --ignore-scripts`，环境变量 `CYPRESS_INSTALL_BINARY=0` 跳过 Cypress 浏览器下载）
2. `npm run build`（js 仓 `web/scripts/build.mjs` 内部六步：vite build 输出 `dist/web` → 铺设 `vendor/deepseek-harness/prebuilt/plugins/` 预编译基线插件 → 运行时插件覆盖并重写清单修订号 → 侧栏 5 资源构建（依赖装到 `dist/build/sidebar`，`plugins/` 下不残留 `node_modules`）→ 可选插件启动补丁 → 内置插件资源自检（js 仓 1e546cb 起并入）；构建环境需要系统提供 `python3`（标准库即可）与可联网 npm）
3. `COPY` 装载三目录：`dist/web`、`plugins`、`runtime-js`（最终镜像放 `JS_ROOT=/opt/dsh`）

侧栏资源构建与产物自检已并入 js 仓 `npm run build`（js 仓 1e546cb 起）；镜像里不写任何补丁、断言、修订号重算、清理代码。

**已知状态（2026-12-29 更新）**：js 仓 `1e546cb` 已落实 2026-12-25 提出的三项必须修改：①侧栏 5 个浏览器资源（`plugins/dsh-sidebar-workbench-suite/lib/editor|markdown|mermaid|docx|pdf.js`）的构建已并入 `npm run build`；②依赖安装自包含（侧栏依赖装到 `dist/build/sidebar`），`plugins/` 下不残留 `node_modules`；③产物自检已并入 build。`npm run verify` 未单独提供——资源自检在 `npm run build` 内执行（缺文件直接构建失败），完整校验（index.html、manifest 修订号、启动补丁一致性等）仍在 `npm run bundle`。

镜像内 `JS_ROOT=/opt/dsh` 的布局（来自独立 JS 仓库；`dist/web` 为镜像构建期产物，按 js 仓新布局口径装载）：

```
/opt/dsh/
  dist/web/index.html
  dist/web/plugins/manifest.json
  dist/web/plugins/*.js
  dist/web/assets/*
  plugins/<pkg>/package.json + lib/client.js
  runtime-js/runner.cjs
  runtime-js/computer-js.cjs
  runtime-js/acorn.cjs
  runtime-js/browser-video.js
  runtime-js/ACORN-LICENSE
  runtime-js/plugin-host/index.cjs（JS 插件宿主入口）
  runtime-js/plugin-host/vendor/node_modules/（随仓库携带）
```

新旧布局兼容：`dist/web` 为新布局（js 仓统一后的产物路径）；Rust 宿主自提交 `3f3563e7` 起新布局优先识别（`dist/web` 与旧布局 `web/dist` 同时存在时优先新布局）、旧布局兼容回退。本镜像按新布局放 `/opt/dsh/dist/web`，因此要求构建镜像所用的 Rust 宿主 ref 包含 `3f3563e7` 或更新；若仍需搭配旧版 Rust 宿主（只认 `/opt/dsh/web/dist`），把 `Dockerfile.merge` 的前端复制行改回旧布局映射 `/opt/dsh/web/dist` 即可（旧布局写法新旧宿主都兼容）。

`runtime-js/` 下 4 个运行时内核脚本随 JS 仓库分发（这 4 件仍入库），是 `JS_ROOT` 必需项，宿主 `validate_root` 启动时会强制校验，缺失会直接报错启动失败。`runtime-js/plugin-host/` 随 `runtime-js/**` 整目录进镜像，宿主按 `<JS_ROOT>/runtime-js/plugin-host/index.cjs` 定位。JS 仓库里的 `installer/native-install-upgrade.cjs` 只被 Windows 打包脚本使用，运行时不需要，镜像不复制。`/opt/dsh/config/agent-presets` 与 `/opt/dsh/deepseek-harness-rs` 二进制来自主 Rust 仓库。

运行时 JS 资产来源优先级为 CLI（`--js-dir` / `--js-url`） > 环境变量（`DSH_JS_DIR` / `DSH_JS_URL` / `DSH_JS_SHA256`） > `$DSH_HOME/settings.json` 的 `jsBundle` > 默认可执行文件邻接目录（镜像内即 `/opt/dsh`）；需要临时替换前端/插件/runtime-js 目录可传 `-e DSH_JS_DIR=<目录>`（目录需满足 `JS_ROOT` 布局——新布局 `dist/web` 或旧布局 `web/dist` 二者其一，宿主 Rust 版本决定认哪种，见上方新旧布局兼容说明），或直接透传 `--js-dir` / `--js-url` / `--js-sha256` 给 web 子命令（`--js-dir` 指向的目录同样满足 `JS_ROOT` 布局：新布局 `dist/web` 或旧布局 `web/dist`）。

`dsh web` 还支持 `--trusted-host`（可信主机名）定义额外放行的 Host；但 `--host 0.0.0.0` 时远端 Host 仍全部放行（`WebTrustPolicy::for_bind(AllInterfaces)` 会设置 `allow_remote_host=true`），容器默认场景无需额外传 `--trusted-host`。入口脚本以 `"$@"` 透传 `docker run ... <镜像> <额外参数>` 末尾的额外参数（如 `--js-dir`、`--trusted-host`）。

### 快速开始

```bash
docker run -d --name deepseek-harness-rs \
  -v /data/dsh-rs:/root/.dsh \
  -p 3080:3080 \
  adockero/deepseek-harness-rs:233ba78
```

浏览器打开 `http://<宿主机IP>:3080`。

### docker run 参数

| 参数 | 是否必需 | 说明 |
|------|---------|------|
| `-p <宿主机端口>:3080` | 是 | 把容器内 web 端口映射到宿主机；容器内监听端口默认 3080，可配合 `-e DSH_PORT` 调整，常写 `-p 3080:3080` |
| `-v <宿主机目录>:/root/.dsh` | 建议 | 挂载数据卷，持久化 profiles、已装插件、凭据、会话历史；不挂载则容器重建后数据丢失 |
| `-e DSH_PORT=<端口>` | 否 | 容器内 web 监听端口，默认 `3080`，对应 `--port` 参数（0-65535） |
| `-e DSH_HOST=<地址>` | 否 | 容器内 web 监听地址，默认 `0.0.0.0`，对应 `--host` 参数；只接受 `127.0.0.1` / `0.0.0.0` |
| `-e DSH_HOME=<目录>` | 否 | 容器内数据目录，默认 `/root/.dsh`，一般不改；改后 `-v` 挂载路径要同步改 |
| `-e DSH_JS_DIR=<目录>` | 否 | 临时替换 JS 资产目录（前端目录为新布局 `dist/web` 或旧布局 `web/dist`、外加 plugins、runtime-js），目录需满足 `JS_ROOT` 布局 |
| `-e DSH_JS_URL=<https地址>` | 否 | 改为从远端 bundle 下载 JS 资产（仅 `https://`，本地测试可用 `http://127.0.0.1`/`localhost`），与 `DSH_JS_DIR` 二选一 |
| `-e DSH_JS_SHA256=<hex>` | 否 | 与 `DSH_JS_URL` 搭配，对下载的响应体做 sha256 校验 |

### 环境变量

| 环境变量 | 默认值 | 说明 |
|---------|-------|------|
| `DSH_PORT` | `3080` | web 监听端口，`--port` 参数（0-65535） |
| `DSH_HOST` | `0.0.0.0` | web 监听地址，`--host` 参数；只接受 `127.0.0.1` / `0.0.0.0`，要收紧到本机传 `DSH_HOST=127.0.0.1` |
| `DSH_HOME` | `/root/.dsh` | 数据目录（profiles、插件、凭据、会话都在这），一般不改 |
| `DSH_JS_DIR` | 空（默认用 `/opt/dsh`） | 覆盖 JS 资产目录，优先级高于默认邻接目录，目录需满足 `JS_ROOT` 布局（前端目录为新布局 `dist/web` 或旧布局 `web/dist`，另含 `plugins`、`runtime-js`） |
| `DSH_JS_URL` | 空 | 从远端下载 JS 资产 bundle（仅 `https://`）；与 `DSH_JS_DIR` 二选一 |
| `DSH_JS_SHA256` | 空 | 与 `DSH_JS_URL` 搭配的 sha256 校验值 |
| `DSH_NODE_BIN` | `/usr/local/bin/node` | 插件宿主（bundle 插件的宿主半部）使用的 node 可执行文件路径；插件宿主要求 Node.js 22+，镜像已内置 node 24（取自 node:24-bookworm 基底，经 `Dockerfile.merge` 的 node-runtime 阶段复制；该阶段按用户 2026-12-29 拍板用标签不钉 digest）并默认指向它，一般不改；apt 的 nodejs（trixie 20.19.2）不满足 22+，仅作 TS code 模式的系统 node |

### 插件管理

rs 版插件管理已对齐官方：`dsh plugin` 在 profile 目录里转发给 pnpm（容器已装 git，镜像内置 pnpm 11 + Node 24 + python3/make/g++），直接在容器里执行：

```bash
docker exec deepseek-harness-rs \
  deepseek-harness-rs plugin --profile web add github:aogg/dsh-resume-on-restart#58049d62b02c2d06abf950369948277a9bd00ab7

docker exec deepseek-harness-rs \
  deepseek-harness-rs plugin --profile web list
```

- 安装来源对齐官方语法：`github:owner/repo[#ref]`（支持完整 40 位 commit 或分支/tag）、npm 包名 / `name@range`、本地目录绝对路径、本地或远程 tarball；Web 设置→插件与插件市场走同一条 pnpm 链路
- 支持纯 Web 插件（`dsh.client.platform=web` + `exports["./client"]`，client 入口不超过 2 MiB）和 Node 宿主/混合插件（`dsh.bundle.patch`，宿主半部由内置 Node 24 插件宿主 `<JS_ROOT>/runtime-js/plugin-host/index.cjs` 运行）
- pnpm 11 构建脚本门禁：带原生/prepare 构建脚本的插件安装会被拦下并列出待批准项（`allowBuilds`）；用 `dsh plugin --profile web pending-builds` 查看待批准清单，再用 `DSH_APPROVED_BUILDS='["包名"]' dsh plugin --profile web add <来源>` 批准后重试
- entrypoint 启动前会确保 `$DSH_HOME/profiles/web/pnpm-workspace.yaml` 带 `minimumReleaseAge: 0`（避开 pnpm 11 新包发布年龄门禁，否则刚发布的插件版本会被静默装成旧版）

### 注意事项

- 无鉴权纯 HTTP：web 服务没有登录/密码机制，务必只在可信内网使用，公网暴露请自行加反向代理认证
- 数据持久化：镜像声明了 `VOLUME /root/.dsh`，profiles/web、已装插件（`profiles/web/node_modules`）、凭据（`.credentials.yaml`）、会话历史全部落在该目录，升级/重建容器只要挂同一个卷数据就在
- 内置 8 个插件（dsh-artifacts / dsh-auto-review / dsh-better-sidebar / dsh-context-jump / dsh-schedule / dsh-sidebar-workbench-suite / dsh-time-context / dsh-voice-input）来自独立 JS 仓库的 `JS_ROOT/plugins`，会在启动时自动同步进 profile，无需手动安装
- 运行时内核 `runtime-js/`（`runner.cjs`、`computer-js.cjs`、`acorn.cjs`、`browser-video.js` + `ACORN-LICENSE`）同样来自独立 JS 仓库，是启动必需项；若用旧版 JS 目录（不含 `runtime-js/`）覆盖或挂载，`dsh web` 会因 `validate_root` 校验失败而拒绝启动
- 额外参数透传：`docker run ... adockero/deepseek-harness-rs:latest --js-dir /path --trusted-host example.com` 会经入口脚本 `"$@"` 原样传给 `deepseek-harness-rs web`
- 会话内执行命令依赖 bubblewrap，镜像已内置；代码检索用钉版 rg 15.2.0（musl 静态）
- 插件宿主（bundle 插件的宿主半部）要求 Node.js 22+：最终镜像（`Dockerfile.merge`）已从 node-runtime 阶段（node:24-bookworm 标签，用户 2026-12-29 拍板不钉 digest）复制 `/usr/local/bin/node`（24 版）并设 `DSH_NODE_BIN=/usr/local/bin/node` 指定给插件宿主；apt 安装的 nodejs（trixie 20.19.2）仍是 TS code 模式的系统 node，插件宿主不会用到它
- 插件安装依赖 pnpm 11：最终镜像从同一 node-runtime 阶段复制了 pnpm（`/usr/local/bin/pnpm` + `/usr/local/lib/node_modules/pnpm`，方案 A 只加 pnpm，不复制 npm/corepack）；apt 另装 `python3`/`make`/`g++`，供插件依赖里带原生构建脚本（node-gyp）时编译

### 编译加速（本镜像构建的三层缓存机制）

镜像构建是大工程（Cargo.lock 锁定 877 个包，Linux 侧参与编译约 750-800 个 crate），已做三层缓存：

1. **cargo-chef 依赖分层**：依赖清单（recipe.json，只随 Cargo.lock 变化）单独成层，`cook` 层把 dsh-host-cli 闭包内的全部依赖预编译掉；Cargo.lock 不变时该层直接缓存命中，源码改动只重编译自有 crate。`cook -p dsh-host-cli` 已实测可正确限定编译范围（编译列表无任何 GTK4 系依赖）
2. **BuildKit cache mount + 镜像层 target**：cargo 下载缓存（registry）用显式 id `dsh-rs-cargo-registry` 的 cache mount 跨构建持久化（实测 crates.io 下载约 3 秒）；target 编译产物改为放镜像层（`ENV CARGO_TARGET_DIR=/build/target`，不再用 cache mount，因为 cache mount 内容不进镜像层、`cache-to: type=gha` 导不出去），cook 与 build 共用该目录，cook 命中的依赖产物可在 build 阶段复用
3. **GitHub Actions gha 缓存**：workflow 用 `docker/setup-buildx-action`（gha 缓存后端必需 docker-container 驱动）+ 显式 `cache-from/cache-to: type=gha,mode=max,scope=deepseek-harness-rs`，把上面两层缓存远端持久化，每次 CI 构建直接复用。构建前会先把源码 ref 归一化成 40 位 commit SHA 再传 `build-args`：源码变了缓存键必变会重新拉取，源码没变则复用缓存，避免 BuildKit 把 `fetch origin main` 缓存命中而跳过拉取导致用到旧源码
4. **防御性加固（2026-12-24）**：基底镜像按 digest 钉版（`rust:1.97@sha256:b1b3c9c0...`，多架构 manifest 口径，2026-12-24 现场采集；上游重建 `rust:1.97` 标签不再悄悄打穿全部缓存键、触发约 12 分钟全量冷编译）；`ENV CARGO_INCREMENTAL=0` 显式关增量编译（release 档默认已关，此为防配置漂移：避免 incremental 产物混进 target 层、随 mode=max 导出推高缓存体积被逐出）；cargo 网络参数 `CARGO_NET_RETRY=10` / `CARGO_HTTP_TIMEOUT=120` / `CARGO_REGISTRIES_CRATES_IO_PROTOCOL=sparse` 作弱网余量（ENV 不改变编译缓存键）

2026-12-18 首跑实测（GitHub 托管 runner，gha 缓存为空的冷编译），单 job 14 分 30 秒：

- `:233ba78` 12 分 28 秒：全量冷编译，唯一一次
- `:my` 1 分 38 秒：基于刚推送的原装镜像，只装插件
- `:latest` 4 秒：与 `:233ba78` 同源码，缓存直接命中

2026-12-22 第二次运行（提交 `bce1a21`，`:latest` 单次构建，约 11 分 50 秒）核对结论：当时 target 仍在 cache mount 里，跨 run 会丢，实际只命中了 chef 基础环境层，`cargo chef cook` 与 `cargo build` 都重新执行；本次已按上述改为 target 放镜像层并使用独立 scope。

改完后第一次运行（改 `Dockerfile.rust`/换 scope）为冷缓存，预计 12–13 分钟；同一源码重跑（workflow_dispatch / 重跑）planner、cook、build 应全部 `CACHED`，只剩导出与推送，约 1–2 分钟（apt/COPY 运行层已移入工作流 B/C 的构建文件）；上游 main 只改业务源码、依赖没变时 `cook` 层 `CACHED`，`build` 只重编自有 140 个 crate（约 7–8 分钟），不再重编第三方依赖。

验证方式：看 Actions 日志里 `builder` 阶段的 `cargo chef cook` 是否显示 `CACHED`；看 `cargo build` 的 `Compiling` 列表是否只剩 `dsh-*` / `cordis` 这类自有 crate（没有 `proc-macro2`、`serde` 等第三方 crate）。

## adockero/deepseek-harness-rs:my 镜像标签（预装 aogg 社区插件）

- `adockero/deepseek-harness-rs:my` - 在原装镜像之上预装 6 个 aogg 社区插件（构建期固定 commit；按 commit 检出/构建后打成 tar.gz 放 `/opt/dsh-my-plugin-packages`，统一经 pnpm 插件链路安装进 profile）

预装插件（6 个均声明 `dsh.bundle.patch` + `dsh.client.platform=web`，构建期按 commit 检出并打包为 tar.gz 后经 `dsh plugin --profile web add` 安装）：

| 插件 | 仓库 commit | 说明 |
|------|------------|------|
| dsh-resume-on-restart | `aogg/dsh-resume-on-restart#58049d62b02c2d06abf950369948277a9bd00ab7` | 工作区空闲时自动激活会话（免构建） |
| dsh-im | `aogg/dsh-im#7f88f3896864e9c3bb4a050ac99676592b2f5362` | IM 即时通讯（免构建） |
| dsh-ssh-workspace | `aogg/dsh-ssh-workspace#6587ffaae5ff1cc3d55026064ae06f10db3dcd95` | 远程 SSH 工作区（免构建；ssh2/cpu-features 原生构建脚本在构建期批准） |
| dsh-git-idea | `aogg/dsh-git-idea#1138650587efbee869b64d63c454c55e7685385a` | IDEA 风格 git 面板（构建期 node build.mjs 出 dist/） |
| dsh-better-sidebar | `aogg/DSH-better-sidebar#27e087eb6106bf1732722d681800c7d6a370f799` | 增强侧边栏（构建期 pnpm install + pnpm run build 出 lib/） |
| dsh-genui-a2ui | `aogg/dsh-genui-a2ui#097b17168dbd5ed7f1603f72c0c23a49ef3ae16e` | Google A2UI 生成式界面（构建期 pnpm import + pnpm run build 出 lib/） |

### 快速开始

```bash
docker run -d --name deepseek-harness-rs-my \
  -v /data/dsh-rs-my:/root/.dsh \
  -p 3080:3080 \
  adockero/deepseek-harness-rs:my
```

环境变量与原装标签完全一致（见上表）。

### docker run 参数

| 参数 | 是否必需 | 说明 |
|------|---------|------|
| `-p <宿主机端口>:3080` | 是 | 把容器内 web 端口映射到宿主机，常写 `-p 3080:3080`；容器内监听端口可由 `-e DSH_PORT` 调整 |
| `-v <宿主机目录>:/root/.dsh` | 建议 | 挂载数据卷，持久化 profiles、已装插件、凭据、会话历史；不挂载则容器重建后数据丢失 |
| `-e DSH_PORT=<端口>` | 否 | 容器内 web 监听端口，默认 `3080` |
| `-e DSH_HOST=<地址>` | 否 | 容器内 web 监听地址，默认 `0.0.0.0`；只接受 `127.0.0.1` / `0.0.0.0` |
| `-e DSH_HOME=<目录>` | 否 | 容器内数据目录，默认 `/root/.dsh`，一般不改 |
| `-e DSH_JS_DIR=<目录>` | 否 | 临时替换 JS 资产目录（前端目录为新布局 `dist/web` 或旧布局 `web/dist`、外加 plugins、runtime-js），目录需满足 `JS_ROOT` 布局 |

### 注意事项

- 预装插件在镜像构建期完成：6 个 tar.gz 持久保存在 `/opt/dsh-my-plugin-packages/`，构建期经 `deepseek-harness-rs plugin --profile web add <tgz>`（pnpm add）安装进 profile，依赖登记为 `file:/opt/dsh-my-plugin-packages/<name>.tgz`；模板放在 `/root/.dsh_bak`，容器首次启动播种到 `/root/.dsh`。`/opt/dsh-my-plugin-packages` 不要删除（容器内后续 pnpm 操作需要解析这些 file: 依赖）；换插件版本需要改 my/Dockerfile 里的 commit 后重建镜像
- 容器运行后仍可用 `deepseek-harness-rs plugin --profile web add github:...` 追加其他插件，追加的数据进挂载卷，与镜像预装互不影响
- 6 个 aogg 插件均同时声明 `dsh.bundle.patch` 与 Web 客户端清单，由镜像内置的 Node 24 插件宿主运行宿主半部（dsh-better-sidebar 的懒加载 chunk 等 host 侧路由现已可用）；早期「rs 不执行 host 侧代码」的兼容边界已随插件宿主上线解除
- 无鉴权纯 HTTP、数据持久化等同原装标签

## 相关链接

- [aogg/deepseek-harness-rs（本镜像源码 fork）](https://github.com/aogg/deepseek-harness-rs)
- [aogg/deepseek-harness-rs-js（Web 前端与内置插件 JS 资产仓库）](https://github.com/aogg/deepseek-harness-rs-js)
- [qiu7824/deepseek-harness-rs（上游官方仓库）](https://github.com/qiu7824/deepseek-harness-rs)
- [node 版 deepseek-harness 镜像](../deepseek-harness/README.md)
- [aogg 插件仓库](https://github.com/aogg)
