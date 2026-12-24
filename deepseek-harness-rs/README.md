# DeepSeek Harness Rust（deepseek-harness-rs）Docker 镜像

基于 [aogg/deepseek-harness-rs](https://github.com/aogg/deepseek-harness-rs)（[qiu7824/deepseek-harness-rs](https://github.com/qiu7824/deepseek-harness-rs) 官方仓库的 aogg fork，fork 不带 tag，默认用 `main` 分支、也兼容 commit SHA）源码编译的 Docker 镜像。主 Rust 仓库已不再跟踪任何 JS，只提供 `dsh` 二进制与 `config/agent-presets`；Web 前端、内置 8 插件与运行时内核已全部拆分到独立 JS 资产仓库 [aogg/deepseek-harness-rs-js](https://github.com/aogg/deepseek-harness-rs-js)（同样不带 tag，默认用 `main` 分支或 commit SHA）。JS 资产在镜像构建期按 `JS_ROOT` 约定放到可执行文件邻接目录 `/opt/dsh`（`/opt/dsh/web/dist` + `/opt/dsh/plugins` + `/opt/dsh/runtime-js`），`dsh web` 默认即可发现；其中 `web/dist` 与侧栏 vendor 5 文件自 js 仓 `08060a0`（2026-12-24「停止跟踪构建产物」）起不再入库，由镜像构建期在上游 monorepo workspace 环境里构建产出（见下方「JS 资产构建链」小节）。

与 node 版 [deepseek-harness](../deepseek-harness/) 的差异：

- rust 实现的 Harness，web 入口 `deepseek-harness-rs web --host <h> --port <p>`；`--host` 官方直接接受 `0.0.0.0`（只打 WARNING），不需要 node 版的 profile 配置层覆盖
- 插件体系目前只装「纯 Web 客户端插件」（`dsh.client.platform=web`），且安装只认 `github:owner/repo#<40位commit>`（npm 包 / 本地目录一律拒绝）
- 会话内执行命令使用 bubblewrap 沙箱；代码检索优先使用 `<exe目录>/runtime/search/rg`（镜像已放钉版 musl rg 15.2.0，apt ripgrep 作 PATH 兜底）
- Web 前端成品、内置 8 插件与运行时内核（`runtime-js/`）来自独立 JS 仓库，按 `JS_ROOT` 目录约定消费；主 Rust 仓库不再包含任何 JS

## adockero/deepseek-harness-rs:233ba78 镜像标签（源码编译原装）

- `adockero/deepseek-harness-rs:233ba78` - 从 fork 源码 commit `233ba78`（= `233ba78ad437f2293a1ff590ca513e5087a07ad4`，历史上游 main HEAD，2026-10-19）编译的原装镜像（rust:1.97 + cargo-chef 编译 + debian:trixie-slim 运行）
- `adockero/deepseek-harness-rs:latest` - 由「合并组装工作流」每次组装两个 main 滚动中间镜像（bin-main + assets-main）的最新产物：`dsh` 二进制与 `config/agent-presets` 来自 Rust 编译中间镜像、`web/dist` / 内置 8 插件 / `runtime-js` 来自 JS 资产中间镜像，合并阶段全程零 Rust 编译；latest 为滚动覆盖标签，恒对应 main 最新（详见下方「构建流程」小节）
- 换源码版本 = 先跑工作流 A / B（输入留空默认 main）出中间镜像，再跑合并组装工作流（输入留空即可，只剩 build_my 可勾选，无任何 SHA 输入）；本地手工 `docker build`（传 `main` 或 SHA）仍然支持，行为同旧一体化构建

### 构建参数（build-args）

| 构建参数 | 默认值 | 说明 |
|---------|-------|------|
| `ARGS_DSH_RS_REPO` | `https://github.com/aogg/deepseek-harness-rs.git` | 主 Rust 仓库，提供 `dsh` 二进制与 `config/agent-presets` |
| `ARGS_DSH_RS_REF` | `main` | 主 Rust 仓库 ref（分支名 / commit SHA / tag）；workflow 会先把 `main` 解析为 40 位 commit SHA 再传入，本地手工构建可直接传 `main` 或 SHA |
| `ARGS_DSH_JS_REPO` | `https://github.com/aogg/deepseek-harness-rs-js.git` | 独立 JS 资产仓库，提供 `JS_ROOT` 布局的 `web/dist`、`plugins` 与 `runtime-js` |
| `ARGS_DSH_JS_REF` | `main` | JS 仓库 ref；该仓库无 tag，请用分支名或 commit SHA。仅本地手工构建使用；CI 路径下 JS 资产由工作流 B 的 assets 中间镜像提供，合并工作流不再传该参数 |
| `ARGS_DSH_UPSTREAM_REPO` | `https://github.com/deepseek-ai/deepseek-harness.git` | 上游官方 monorepo（构建 web/dist 的 workspace 环境；fork 前端依赖全部 `workspace:^`，必须借上游 workspace 源码构建） |
| `ARGS_DSH_UPSTREAM_REF` | `master` | 上游 monorepo ref（默认分支是 master，滚动）；`patch_optional_plugin_boot.py` 的压缩产物契约断言若因上游漂移失败，把该参数改钉到已验证的 40 位 commit SHA。CI 由工作流 B 输入 `upstream_ref` 传入，本地手工构建可直接传 |
| `ARGS_DSH_JS_REPO` | `https://github.com/aogg/deepseek-harness-rs-js.git` | JS 资产仓 URL；`Dockerfile.assets` 里供构建链从历史提取 dist/plugins 基底使用（与上方拉取参数同名复用） |
| `ARGS_DSH_JS_BASE_REF` | `990ac8d715492b935bd705359d85da8e3acc4030` | js 仓历史提交（上一次入库 `web/dist/plugins` 的版本，manifest 47 entry + 53 个 js）；官方 vite 产物无 dist/plugins，构建链按此 ref 从 js 仓历史浅提取做基底。js 仓再入库 dist 后更新此默认值 |
| `ARGS_CARGO_JOBS` | `4` | cargo 并行作业数（默认对齐 GitHub Actions 4 核） |

工作流 A（Rust 编译，`deepseek-harness-rs-build-rs.yml`）的缓存 scope 沿用 `deepseek-harness-rs`（与历史构建同键，存量缓存直接命中）：修改 Dockerfile 后的第一次构建为冷缓存（预计 12 分钟以上），之后同源码重跑约 1–2 分钟；其余工作流的 scope 分配见下方「构建流程」小节。工作流 B 自 2026-12-24 起改为容器内构建（见下），同样有依赖缓存：scope `deepseek-harness-rs-js-assets`，lockfile 与上游不变时 pnpm/npm 依赖层直接命中。

### 构建流程（GitHub Actions 三工作流拆分）

2026-12-24 起，镜像构建从单一工作流拆为三个，旧一体化工作流 `deepseek-harness-rs.yml` 已删除（文件在 git 历史中可随时恢复）：

| 工作流文件 | 对应仓库 | 职责 | 产物 |
|------|------|------|------|
| `.github/workflows/deepseek-harness-rs-build-rs.yml` | aogg/deepseek-harness-rs（Rust 主仓） | 只编译 Rust（`target=artifacts`，零 JS 零 apt），保留全部三层缓存 | 中间镜像 `adockero/deepseek-harness-rs:bin-main`（滚动覆盖） |
| `.github/workflows/deepseek-harness-rs-build-js.yml` | aogg/deepseek-harness-rs-js（JS 资产仓） | 容器内构建三目录再打包：在上游 monorepo workspace 环境构建 web/dist、生成侧栏 vendor 资产、同步 fork 运行时插件与补丁（链路见下方「JS 资产构建链」），构建后做 JS_ROOT 必需文件断言；不再是纯拉取打包 | 中间镜像 `adockero/deepseek-harness-rs-js:assets-main`（滚动覆盖） |
| `.github/workflows/deepseek-harness-rs-merge.yml` | 不对应源码仓（合并组装） | 拉两个中间镜像做 COPY 组装 + apt/rg/entrypoint 层，零 Rust 编译；勾选 build_my 追加构建 `:my` | 最终镜像 `latest`（滚动覆盖）；勾选 build_my 时追加 `:my` |

产物全部为滚动覆盖标签（bin-main / assets-main / latest，每次运行覆盖，无版本标签堆积，用户决策 2026-12-24）。

手动出镜像的常见路径（均为 workflow_dispatch 手动触发，全部输入留空即可、无 SHA 输入；标签策略 2026-12-24 起钉版重建已随版本标签一并取消）：

- 出最新版：工作流 A（rs_ref 留空默认 main）→ 工作流 B（js_ref 留空）→ 工作流 C（输入留空，只剩 build_my 可勾选）；B 与 A 互不依赖可并行
- 只改 JS：B → C，Rust 侧完全不动
- my 变体：C 勾选 build_my，基底恒为本次刚推送的 latest
- 手动跑 C 不编译 Rust 的前提：`bin-main` 与 `assets-main` 已在 Docker Hub；缺失时 C 前置检查秒级失败并在日志提示先跑 A 或 B
- 历史版本不可按标签回取（标签策略 2026-12-24：全部为滚动覆盖标签、无版本标签堆积）；镜像内 `/opt/dsh/PACKAGE.json` 的 `version` 字段记录了构建时的源码 7 位短哈希，可用于追溯

缓存 scope 分配：A 沿用 `deepseek-harness-rs`（与历史构建同键，存量缓存直接命中）；C 组装层用独立 `deepseek-harness-rs-merge`；my 用独立 `deepseek-harness-rs-my`；B 用独立 `deepseek-harness-rs-js-assets`（2026-12-24 起含前端构建层；此前 B 不配缓存——当时无编译层）。注意 10 GB 是仓库级总配额，scope 只隔离可见性、不隔离配额。

换 JS 仓库或版本（例如钉 JS 仓 commit SHA）示例：

```bash
docker build \
  --build-arg ARGS_DSH_RS_REF=main \
  --build-arg ARGS_DSH_JS_REPO=https://github.com/aogg/deepseek-harness-rs-js.git \
  --build-arg ARGS_DSH_JS_REF=<JS 仓 commit SHA 或其他分支> \
  --build-arg ARGS_DSH_UPSTREAM_REF=<上游 master 或 40 位 commit SHA> \
  -t adockero/deepseek-harness-rs:custom .
```

### JS 资产构建链（web/dist 为什么在镜像里构建）

js 资产仓 `08060a0`（2026-12-24「停止跟踪构建产物」）起，`web/dist` 与侧栏 vendor 5 文件（`plugins/dsh-sidebar-workbench-suite/lib/editor|markdown|mermaid|docx|pdf.js`）不再入库；fork `web/` 前端依赖全部是 `workspace:^`（上游官方 monorepo 的 workspace 包），独立检出装不了依赖。因此构建链整体搬进镜像（共享脚本 `build-js-assets.sh`，由 `Dockerfile.assets` 与主 `Dockerfile` 的 js 阶段复用同一份）：

1. 浅克隆上游 monorepo `deepseek-ai/deepseek-harness`（默认 `master`，可用 `ARGS_DSH_UPSTREAM_REF` / 工作流 B 的 `upstream_ref` 输入钉 commit）
2. 用 fork `web/` 替换上游 `apps/web`（同名 workspace 包 `@deepseek-ai/dsh-web-frontend` 唯一，fork 前端源码生效；vite alias 的 `../../packages/` 路径正好指回 monorepo 源码）
3. `pnpm install --filter "@deepseek-ai/dsh-web-frontend..."`（只装前端包及其 workspace 依赖链；CI 下 pnpm 默认 frozen-lockfile，fork 与上游 lock 有差异，显式 `--no-frozen-lockfile`；`PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1` 跳过浏览器下载）
4. `vite build` 产出 `web/dist` → 移回 js 仓树
5. **从 js 仓 git 历史提取 `dist/plugins` 基底**（按构建参数 `ARGS_DSH_JS_BASE_REF` 浅提取，默认 js 仓提交 `990ac8d`——上一次入库 `web/dist/plugins` 的历史版本：`manifest.json` 47 个 entry + 53 个 js）：官方 master 的 vite 产物没有 `dist/plugins`（已核对官方 npm 包与 `apps/web/public` 均无），而下一步的 `build:runtime-plugins` 要求 `manifest.json` 预先存在，且其中 13 个上游侧 js（typert-registry / api-remotes / ui-theme 等）fork 源码里没有、缺了对应 entry 会 404——基底提取后由 fork 35 个源文件覆盖同名文件；dockerfiles 仓不存放任何静态资产，js 仓将来再入库 dist 时只需更新 `ARGS_DSH_JS_BASE_REF` 默认值
6. vendor 链：`vendor-src` 内 `npm ci`（锁文件入库）→ `python3 tools/build_sidebar_assets.py`（esbuild 按锁定依赖树打包 5 个侧栏 `lib/*.js` + `web/dist/plugins/docx-preview-runtime.js` + THIRD_PARTY_NOTICES）
7. `npm run build:runtime-plugins`：fork 35 个运行时插件源码覆盖进 `web/dist/plugins`、合并 `src/runtime-plugin-manifest.json` additions、重算 manifest rev（node 标准库脚本，无需装依赖）
8. `python3 tools/patch_optional_plugin_boot.py`（可选插件启动适配器注入 `assets/index-*.js`，脚本自带上游压缩产物契约断言）+ `python3 tools/patch_web_bundle.py`（ui-conversation 样式/任务 dock 补丁，幂等）
9. 最终按最终文件内容重算 manifest 各 entry.rev（sha256 前 16 位，与 js 仓 `stage_js_bundle.py` 同算法），保证前端缓存键不漂移
10. JS_ROOT 必需项断言（index.html、manifest.json、optional-plugin-boot 一致性、index-*.js 唯一、manifest 逐 entry 存在且 rev 一致、runtime-js 4 件、每个插件 package.json + lib/client.js），残缺产物不进镜像

已知边界：第 8 步的契约断言锚定上游 `client-web` 源码的压缩产物签名（函数名/变量名），上游 master 漂移到契约断裂时构建会在此明确报错——处置办法是把 `ARGS_DSH_UPSTREAM_REF`（或工作流 B 的 `upstream_ref`）钉到已验证的 40 位 commit SHA，不需要改脚本。

镜像内 `JS_ROOT=/opt/dsh` 的布局（来自独立 JS 仓库；web/dist 与侧栏 vendor 为镜像构建期产物）：

```
/opt/dsh/
  web/dist/index.html
  web/dist/plugins/manifest.json
  web/dist/plugins/*.js
  plugins/<pkg>/package.json + lib/client.js
  runtime-js/runner.cjs
  runtime-js/computer-js.cjs
  runtime-js/acorn.cjs
  runtime-js/browser-video.js
  runtime-js/ACORN-LICENSE
```

`runtime-js/` 下 4 个运行时内核脚本随 JS 仓库分发（这 4 件仍入库），是 `JS_ROOT` 必需项，宿主 `validate_root` 启动时会强制校验，缺失会直接报错启动失败。JS 仓库里的 `installer/native-install-upgrade.cjs` 只被 Windows 打包脚本使用，运行时不需要，镜像不复制。`/opt/dsh/config/agent-presets` 与 `/opt/dsh/deepseek-harness-rs` 二进制来自主 Rust 仓库。

运行时 JS 资产来源优先级为 CLI（`--js-dir` / `--js-url`） > 环境变量（`DSH_JS_DIR` / `DSH_JS_URL` / `DSH_JS_SHA256`） > `$DSH_HOME/settings.json` 的 `jsBundle` > 默认可执行文件邻接目录（镜像内即 `/opt/dsh`）；需要临时替换前端/插件/runtime-js 目录可传 `-e DSH_JS_DIR=<目录>`（目录需满足 `JS_ROOT` 布局），或直接透传 `--js-dir` / `--js-url` / `--js-sha256` 给 web 子命令。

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
| `-e DSH_JS_DIR=<目录>` | 否 | 临时替换 JS 资产目录（web/dist、plugins、runtime-js），目录需满足 `JS_ROOT` 布局 |
| `-e DSH_JS_URL=<https地址>` | 否 | 改为从远端 bundle 下载 JS 资产（仅 `https://`，本地测试可用 `http://127.0.0.1`/`localhost`），与 `DSH_JS_DIR` 二选一 |
| `-e DSH_JS_SHA256=<hex>` | 否 | 与 `DSH_JS_URL` 搭配，对下载的响应体做 sha256 校验 |

### 环境变量

| 环境变量 | 默认值 | 说明 |
|---------|-------|------|
| `DSH_PORT` | `3080` | web 监听端口，`--port` 参数（0-65535） |
| `DSH_HOST` | `0.0.0.0` | web 监听地址，`--host` 参数；只接受 `127.0.0.1` / `0.0.0.0`，要收紧到本机传 `DSH_HOST=127.0.0.1` |
| `DSH_HOME` | `/root/.dsh` | 数据目录（profiles、插件、凭据、会话都在这），一般不改 |
| `DSH_JS_DIR` | 空（默认用 `/opt/dsh`） | 覆盖 JS 资产目录，优先级高于默认邻接目录，目录需满足 `JS_ROOT` 布局（含 `web/dist`、`plugins`、`runtime-js`） |
| `DSH_JS_URL` | 空 | 从远端下载 JS 资产 bundle（仅 `https://`）；与 `DSH_JS_DIR` 二选一 |
| `DSH_JS_SHA256` | 空 | 与 `DSH_JS_URL` 搭配的 sha256 校验值 |

### 插件管理

rs 版插件安装器自带 git clone（容器内已装 git），直接在容器里执行：

```bash
docker exec deepseek-harness-rs \
  deepseek-harness-rs plugin --profile web add github:aogg/dsh-resume-on-restart#58049d62b02c2d06abf950369948277a9bd00ab7

docker exec deepseek-harness-rs \
  deepseek-harness-rs plugin --profile web list
```

- 安装格式固定 `github:owner/repo#<40位commit>`，必须是完整 40 位 commit SHA
- 只装纯 Web 客户端插件：仓库 `package.json` 需声明 `dsh.client.platform=web` 与 `exports["./client"]`，client bundle 不得超过 2 MiB

### 注意事项

- 无鉴权纯 HTTP：web 服务没有登录/密码机制，务必只在可信内网使用，公网暴露请自行加反向代理认证
- 数据持久化：镜像声明了 `VOLUME /root/.dsh`，profiles/web、已装插件（`profiles/web/node_modules`）、凭据（`.credentials.yaml`）、会话历史全部落在该目录，升级/重建容器只要挂同一个卷数据就在
- 内置 8 个插件（dsh-artifacts / dsh-auto-review / dsh-better-sidebar / dsh-context-jump / dsh-schedule / dsh-sidebar-workbench-suite / dsh-time-context / dsh-voice-input）来自独立 JS 仓库的 `JS_ROOT/plugins`，会在启动时自动同步进 profile，无需手动安装
- 运行时内核 `runtime-js/`（`runner.cjs`、`computer-js.cjs`、`acorn.cjs`、`browser-video.js` + `ACORN-LICENSE`）同样来自独立 JS 仓库，是启动必需项；若用旧版 JS 目录（不含 `runtime-js/`）覆盖或挂载，`dsh web` 会因 `validate_root` 校验失败而拒绝启动
- 额外参数透传：`docker run ... adockero/deepseek-harness-rs:latest --js-dir /path --trusted-host example.com` 会经入口脚本 `"$@"` 原样传给 `deepseek-harness-rs web`
- 会话内执行命令依赖 bubblewrap，镜像已内置；代码检索用钉版 rg 15.2.0（musl 静态）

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

改完后第一次运行（改 Dockerfile/换 scope）为冷缓存，预计 12–13 分钟；同一源码重跑（workflow_dispatch / 重跑）planner、js、cook、build、apt、COPY 应全部 `CACHED`，只剩导出与推送，约 1–2 分钟；上游 main 只改业务源码、依赖没变时 `cook` 层 `CACHED`，`build` 只重编自有 140 个 crate（约 7–8 分钟），不再重编第三方依赖。

验证方式：看 Actions 日志里 `builder` 阶段的 `cargo chef cook` 是否显示 `CACHED`；看 `cargo build` 的 `Compiling` 列表是否只剩 `dsh-*` / `cordis` 这类自有 crate（没有 `proc-macro2`、`serde` 等第三方 crate）。

## adockero/deepseek-harness-rs:my 镜像标签（预装 aogg 社区插件）

- `adockero/deepseek-harness-rs:my` - 在原装镜像之上预装 6 个 aogg 社区插件（构建期固定 commit；3 个直接安装 + 3 个构建后布局）

预装插件（3 个直接安装 + 3 个构建后布局）：

| 插件 | 仓库 commit | 说明 |
|------|------------|------|
| dsh-resume-on-restart | `aogg/dsh-resume-on-restart#58049d62b02c2d06abf950369948277a9bd00ab7` | 工作区空闲时自动激活会话 |
| dsh-im | `aogg/dsh-im#4dfd264b262ab817d5aac3484d12e21ed8f5e676` | IM 即时通讯 |
| dsh-ssh-workspace | `aogg/dsh-ssh-workspace#054b11035bbd1e2c379d7e365d07880e2e31dbc8` | 远程 SSH 工作区 |
| dsh-git-idea | `aogg/dsh-git-idea#1138650587efbee869b64d63c454c55e7685385a` | IDEA 风格 git 面板（构建期出 dist/ 再布局） |
| dsh-better-sidebar | `aogg/DSH-better-sidebar#955f7db27ced2b8e9bbf2707a0045ffa5c1ac041` | 增强侧边栏（构建期出 lib/ 再布局） |
| dsh-genui-a2ui | `aogg/dsh-genui-a2ui#097b17168dbd5ed7f1603f72c0c23a49ef3ae16e` | Google A2UI 生成式界面（构建期出 lib/ 再布局） |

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
| `-e DSH_JS_DIR=<目录>` | 否 | 临时替换 JS 资产目录（web/dist、plugins、runtime-js），目录需满足 `JS_ROOT` 布局 |

### 注意事项

- 预装插件在镜像构建期完成（模板放在 `/root/.dsh_bak`，容器首次启动播种到 `/root/.dsh`），换插件版本需要重建镜像（改 my/Dockerfile 里的 commit）
- 容器运行后仍可用 `deepseek-harness-rs plugin --profile web add github:...` 追加其他插件，追加的数据进挂载卷，与镜像预装互不影响
- aogg 插件均为纯 Web 客户端插件；其中 dsh-better-sidebar 的懒加载 chunk（编辑器/mermaid 等）上游走插件 host 侧路由，rs 运行时不执行 host 侧代码，该部分功能不可用，属上游与 rust 版的兼容边界
- 无鉴权纯 HTTP、数据持久化等同原装标签

## 相关链接

- [aogg/deepseek-harness-rs（本镜像源码 fork）](https://github.com/aogg/deepseek-harness-rs)
- [aogg/deepseek-harness-rs-js（Web 前端与内置插件 JS 资产仓库）](https://github.com/aogg/deepseek-harness-rs-js)
- [qiu7824/deepseek-harness-rs（上游官方仓库）](https://github.com/qiu7824/deepseek-harness-rs)
- [node 版 deepseek-harness 镜像](../deepseek-harness/README.md)
- [aogg 插件仓库](https://github.com/aogg)
