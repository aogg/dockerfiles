# syntax=docker/dockerfile:1
# ============================================================
# DeepSeek Harness Rust（deepseek-harness-rs）——源码编译原装镜像
# 基于 https://github.com/aogg/deepseek-harness-rs （qiu7824 官方仓库的 aogg fork，
# fork 不带 tag，默认用 main 分支，也兼容 40 位 commit SHA / 官方 tag）源码自行编译；
# Web 前端（web/dist）、内置 8 插件（plugins）与运行时内核（runtime-js）已全部拆分到
# 独立 JS 资产仓库 https://github.com/aogg/deepseek-harness-rs-js （同样不带 tag，
# 默认 main 分支，也兼容 commit SHA），主 Rust 仓库已不再跟踪任何 JS，只提供
# 编译产物 dsh 与 config/agent-presets；本镜像在独立 js 阶段拉取 JS 仓库并在镜像内
# 构建 web/dist 与侧栏 vendor（js 仓 08060a0 起构建产物不入库，链路见 build-js-assets.sh），
# 按 JS_ROOT 目录约定放在 /opt/dsh 下（与可执行文件邻接，dsh web 默认即可发现），
# 即 /opt/dsh/web/dist + /opt/dsh/plugins + /opt/dsh/runtime-js。
# 与 node 版 deepseek-harness 的差异：
#   - web 入口为 `deepseek-harness-rs web --host <h> --port <p>`，
#     --host 官方就接受 0.0.0.0（只打 WARNING），不需要 node 版那套
#     cordis.patch.yml 配置层覆盖，也就没有 webserver patch 文件
#   - rs 目前只装「纯 Web 客户端插件」（dsh.client.platform=web），
#     插件安装只认 github:owner/repo#<40位commit>，内置 8 插件随 JS 仓库分发
# 编译加速（BuildKit，# syntax 指令必须在文件第一行、任何注释之前）：
#   - cargo-chef 分层：依赖清单（recipe）单独成层，Cargo.lock 不变时
#     「依赖编译」整层缓存命中，源码改动只重编译自有 crate
#   - RUN --mount=type=cache：cargo 下载缓存（registry）用 cache mount 跨构建持久化
#     （本次实测 crates.io 下载约 3 秒）；target 编译产物改放镜像层（不用 cache mount），
#     这样 cache-to: type=gha 才能导出、下次构建才能从缓存恢复，
#     让 cook 命中且源码未变时依赖产物可复用
#   - JS 仓库单独成阶段（js）：只随 ARGS_DSH_JS_REPO/ARGS_DSH_JS_REF（换 JS 源码）
#     或 ARGS_DSH_UPSTREAM_REPO/ARGS_DSH_UPSTREAM_REF（换上游前端工程）变化重新
#     构建，不触发 Rust 依赖编译层失效（主仓与 JS 仓缓存互不影响）。js 资产仓
#     08060a0 起 web/dist 与侧栏 vendor 5 文件不再入库，本阶段不再只是拉取——
#     由共享脚本 build-js-assets.sh 在镜像内完成「上游 workspace 构建 web/dist
#     + 运行时插件同步 + fork 补丁 + vendor 资源 + JS_ROOT 断言」全链（脚本由
#     Dockerfile.assets 与本文件复用，链路细节见脚本头注释）
# ============================================================

# ---------- 阶段一：chef，装 cargo-chef 与统一工具链 ----------
# 用 rust:1.97（bookworm，glibc 2.36）：官方镜像自带 rustup/cargo/gcc/git/ca-certificates，
# 不用再装编译工具链。bookworm 的 glibc 比 final 阶段 trixie（2.41）更老，
# 编译产物对 glibc 的要求只会更低，拿到 trixie 上运行没有问题。
# ---------- 基底按 digest 钉版（多架构 manifest 口径，计划条目 05） ----------
# digest 于 2026-12-24 经 Docker Hub registry API 现场采集（与
# `docker buildx imagetools inspect rust:1.97` 同口径，OCI index 清单）；钉多架构
# manifest digest，linux/amd64 等各平台镜像随该清单固定（当时 linux/amd64 单平台
# digest = sha256:4277ce860337f6cfa1b679891bbf689a447f4b3f4f55701742614ad31321cee7）。
# 换 Rust 版本 = 重新采集并替换本行，变化显式走 git 评审；基底 digest 不变时其后
# 所有层缓存键稳定，杜绝上游悄悄重建 rust:1.97 标签导致全缓存作废（约 12 分钟冷编译）。
FROM rust:1.97@sha256:b1b3c9c0d921d7fa0a6d1f9ec7e4eab87f8c8ec97644c3d791450f131dec813f AS chef

# rust-toolchain.toml 钉了 1.97.1；rust:1.97 镜像默认 toolchain 可能是 1.97.0，
# 这里显式把 default 设为 1.97.1：planner 的 prepare、builder 的 cook 都发生在
# 没有 rust-toolchain.toml 的目录里，不设 default 会退回 1.97.0，
# 与 build 阶段（源码目录里 toml 生效 = 1.97.1）工具链不一致会让缓存作废重编。
RUN rustup default 1.97.1 && rustc --version

# ---------- 关增量编译：target 镜像层不含 incremental 目录（计划条目 04） ----------
# cook 与 build 均为 --release（cargo 对 release 档默认已关增量），此行是显式声明：
# 防上游 profile 显式开启增量、或将来改 dev 档时，增量产物混进 target 镜像层、
# 随 cache-to: type=gha,mode=max 导出后推高缓存体积被 LRU（最近最少使用淘汰）逐出。
# 不用 RUSTFLAGS=-C incremental=no：那会改变全部编译单元的缓存键，一次性全量重编；
# CARGO_INCREMENTAL 是 cargo 层面的开关，不改动 rustc 参数集，fingerprint 不漂移。
ENV CARGO_INCREMENTAL=0

# ---------- cargo 网络健壮性参数（弱网余量声明，计划条目 07） ----------
# crates.io 下载实测约 3 秒且稳定（见文件头注释），此块是弱网余量，非必要项：
# sparse 为 cargo 1.70+ 默认协议，显式声明防基底默认值漂移；
# ENV 不改变编译缓存键（cargo fingerprint 输入不含它们），插入不影响层命中。
ENV CARGO_NET_RETRY=10 \
    CARGO_HTTP_TIMEOUT=120 \
    CARGO_REGISTRIES_CRATES_IO_PROTOCOL=sparse

# ---------- 限 CPU（宿主机实测补充）：限制 cargo 并行作业数 ----------
# cook 与 build 归根结底都是 cargo 在编译，读 CARGO_BUILD_JOBS 环境变量即可
# 同时约束两个阶段（ARG 在 chef 阶段声明，ENV 求值后随阶段继承带进
# planner/builder；final 阶段是独立基底，不会把这个 ENV 带进运行时镜像）。
# 默认 4 对齐 GitHub Actions ubuntu-latest 的 4 核，CI 默认构建行为不变；
# 宿主机自建时传 --build-arg ARGS_CARGO_JOBS=<核数一半>（本机 11 核实测传 5，
# 配合 buildx --cgroup-parent 预建限组把整机 CPU 峰值压在一半以内）。
ARG ARGS_CARGO_JOBS=4
ENV CARGO_BUILD_JOBS=${ARGS_CARGO_JOBS}

# cargo-chef 获取双路径（宿主机实测踩坑定稿）：
#   首选 GitHub releases 的 musl 预编译二进制（2MB，秒级）；
#   跨境网络对 github CDN 间歇断流（curl exit 56，--retry 3 都熬不过去），
#   失败则自动降级用 crates.io 编译安装（crates.io 下载实测稳定，代价是多花
#   2-4 分钟编译）——两条路都通向可用 cargo-chef，不再炸构建。
#   ⚠️ 不用 ADD 远程 URL：BuildKit 每次 ADD 都要重新请求远端算缓存键，
#   差网络下直接炸构建；RUN curl 的层缓存键就是命令本身，成功后不再访问远端。
#   rust:1.97 镜像自带 curl/git，只缺 xz-utils（tar.xz 用 busybox 解不开）。
RUN set -eux; \
    apt-get update && apt-get install -y --no-install-recommends xz-utils && rm -rf /var/lib/apt/lists/*; \
    if curl -fsSL --retry 8 --retry-all-errors --retry-delay 3 -o /tmp/chef.tar.xz \
        https://github.com/LukeMathWalker/cargo-chef/releases/download/v0.1.78/cargo-chef-x86_64-unknown-linux-musl.tar.xz; then \
        tar -xJf /tmp/chef.tar.xz -C /usr/local/bin --strip-components=1 --wildcards '*/cargo-chef'; \
        chmod +x /usr/local/bin/cargo-chef; \
        rm -f /tmp/chef.tar.xz; \
    else \
        echo "[chef] github release 下载失败，降级 crates.io 编译安装（约 2-4 分钟）"; \
        cargo install cargo-chef --version 0.1.78 --locked; \
    fi; \
    cargo chef --version

# ---------- 阶段二：planner，生成依赖清单 recipe.json ----------
FROM chef AS planner

ARG ARGS_DSH_RS_REPO=https://github.com/aogg/deepseek-harness-rs.git
# 源码 ref 默认 main 分支（fork 不带 tag，也兼容钉 40 位 commit SHA / 官方 tag）
# 工作流会先把 main 解析成 40 位 commit SHA 再传入，避免 BuildKit 把上次的
# `git fetch origin main` 当作缓存命中而跳过拉取；默认值 main 仍保留供本地手动构建
ARG ARGS_DSH_RS_REF=main

# 通用源码获取（兼容分支名 / commit SHA / tag）：
# GitHub 支持 fetch by sha；fork 不带 tag，--branch 克隆法不可用。
# --depth 1 拿到的 commit 树里 config/agent-presets 齐全；
# 主仓已不再跟踪任何 JS（web/dist、release/plugins 均已移除），全部 JS 资产
# 改由独立 js 阶段从 JS 仓库获取。
# 网络健壮性（宿主机实测踩坑定稿）：
#   - git 的 HTTP/2 偶发 "Error in the HTTP2 framing layer"，固定降到 HTTP/1.1；
#   - 跨境代理对 git CONNECT 隧道间歇掐断（"Proxy CONNECT aborted"），
#     重试升到 6 次、间隔 10 秒，跨过抖动窗口；
#   - 全流程里 Rust 主仓只在这里 fetch 这一次，builder 阶段直接 COPY 本阶段产物（见下）；
#     JS 资产仓在独立 js 阶段 fetch 一次（见下）。
RUN set -eux; \
    git config --global http.version HTTP/1.1; \
    git init /src/dsh-rs; \
    git -C /src/dsh-rs remote add origin "${ARGS_DSH_RS_REPO}"; \
    ok=0; \
    for i in 1 2 3 4 5 6; do \
        if GIT_TERMINAL_PROMPT=0 git -C /src/dsh-rs fetch --depth 1 origin "${ARGS_DSH_RS_REF}"; then ok=1; break; fi; \
        echo "fetch 第 ${i} 次失败，10 秒后重试"; \
        sleep 10; \
    done; \
    [ "${ok}" = 1 ]; \
    git -C /src/dsh-rs checkout --detach FETCH_HEAD

WORKDIR /src/dsh-rs
# prepare 只生成依赖清单（workspace 全成员的依赖声明，不含任何业务代码），秒级完成
RUN cargo chef prepare --recipe-path /recipe.json

# ---------- 阶段三：builder，先 cook 依赖层再编译业务源码 ----------
FROM chef AS builder

WORKDIR /build
# target 目录固定在 /build/target（镜像层，可随 gha 层缓存导出）：
# cook 与 build 共用同一目录，依赖产物在 build 阶段被 cargo 直接增量复用
ENV CARGO_TARGET_DIR=/build/target

# 依赖清单层：只 COPY recipe.json（内容只随 Cargo.lock/依赖声明变化）。
# 它不变时下面整个 cook 层直接缓存命中，改源码不触发依赖重编译。
COPY --from=planner /recipe.json /build/recipe.json
# cook 目录里放一份 rust-toolchain.toml：cook 在没有源码的工作目录执行，
# 有这份文件 cargo 才会按钉版 1.97.1 跑，与后面 build 阶段完全一致
COPY --from=planner /src/dsh-rs/rust-toolchain.toml /build/rust-toolchain.toml

# cook：把 dsh-host-cli 闭包内的全部依赖编译进 /build/target（CARGO_TARGET_DIR，
# 放进镜像层而不是 cache mount，这样 cache-to: type=gha 才能导出、下次构建才能恢复）。
#   -p dsh-host-cli 必须带：否则 cook 会按 recipe 编译整个 workspace 成员骨架，
#   连带 launcher 的 GTK4 系依赖（无显示环境必挂）——实测 cargo-chef 0.1.78 的
#   cook 子命令原生支持 -p（cargo chef cook --help 有 -p, --package 条目），
#   且实测编译列表里无任何 gtk4/gdk4/pango/cairo 系 crate；
#   ⚠️ cook 不接受 --locked（0.1.78 的参数表没有它，传了 clap 直接报错），
#   recipe 本身就是按 Cargo.lock 生成的骨架，版本已被钉死，语义等价；
#   ⚠️ registry 缓存挂载用显式 id（dsh-rs-cargo-registry）；target 不再用 cache mount
#   （cache mount 内容不进镜像层，cache-to: type=gha 导不出去），改由 ENV
#   CARGO_TARGET_DIR=/build/target 固化在镜像层，cook 编好的依赖 .rlib 在 build
#   阶段被 cargo 直接增量复用。
RUN --mount=type=cache,id=dsh-rs-cargo-registry,target=/usr/local/cargo/registry \
    cargo chef cook --release -p dsh-host-cli --recipe-path recipe.json

# 再取业务源码：整树 COPY planner 阶段 fetch 好的源码。
# 同一 REF 必然同一棵 commit 树，绝不再走第二次网络 fetch——
# 宿主机实测跨境代理对 git CONNECT 隧道间歇掐断，少一次网络依赖，
# 构建成功率直接翻倍；daemon 内层复制秒级完成。
COPY --from=planner /src/dsh-rs /src/dsh-rs

WORKDIR /src/dsh-rs

# 只编译 host CLI 这一个包：
#   -p dsh-host-cli 必须带，否则会编译整个 workspace，
#   把桌面端（GTK4）一起拉进来，在无显示环境的容器里必挂；
#   --locked 严格按仓库自带 Cargo.lock（877 个包）拉依赖，保证可复现；
#   依赖 ring/zstd-sys/libsqlite3-sys 需要 gcc（镜像自带），TLS 全走 rustls 不需要 libssl；
#   仓库零 git 依赖，cargo 不需要调 git 拉源码。
# target 用 ENV CARGO_TARGET_DIR=/build/target（与 cook 层同一目录）：cook 已把
# 依赖编译产物留在镜像层里，cargo 自动增量，本层只编译自有 crate；⚠️ target 在镜像层
# 才随 cache-to: type=gha 导出，编译完仍把产物 cp 到普通目录 /buildout，后面 final
# 阶段才能 COPY 到。
RUN --mount=type=cache,id=dsh-rs-cargo-registry,target=/usr/local/cargo/registry \
    cargo build --release --locked -p dsh-host-cli --bin dsh \
 && mkdir -p /buildout \
 && cp /build/target/release/dsh /buildout/dsh

# 智能体预设（config/agent-presets）仍是主 Rust 仓库里 git 跟踪的现成文件，直接 COPY；
# 网页前端成品（web/dist）、内置 8 个插件（plugins）与运行时内核（runtime-js）
# 已全部拆到独立 JS 资产仓库，由下面独立的 js 阶段拉取并构建（web/dist 与侧栏
# vendor 5 文件 08060a0 起不入库，构建在 js 阶段镜像内完成）、在 final 阶段
# 直接 COPY——注意构建链用的是 js 资产仓 + 上游 monorepo workspace，与 rs 仓库无关。

# ---------- 阶段三·B：artifacts，工作流 A 的中间镜像目标（计划条目 10） ----------
# 供合并工作流 C 经 buildx named context 消费（Dockerfile.merge 的 COPY --from=bin）。
# 放在 builder 之后、js 之前：artifacts 只引用 builder（向前无引用），
# 且不带 --target 的默认构建目标仍保持为文件最后的 final 阶段（本地 docker build 行为不变）。
# 只承载 Rust 仓两样产物，FROM scratch 无工具链无 apt，体积约等于产物本身：
#   - /buildout/dsh          ：编译二进制（builder 已 cp，见上方 build 层）
#   - /config/agent-presets  ：智能体预设（主仓 git 跟踪文件，final 阶段同源 COPY）
# docker-entrypoint.sh 不进 bin 镜像：它由 dockerfiles 仓库构建上下文提供
# （final 阶段 COPY docker-entrypoint.sh 行为不变），entrypoint 改动只重跑 C，
# 不应触发 Rust 编译工作流 A。
# 以 target=artifacts 构建时 js 与 final 阶段无依赖边、不参与执行——零 JS 零 apt；
# chef/planner/builder 前缀层与 final 构建完全同键，存量 gha 缓存直接命中。
FROM scratch AS artifacts

COPY --from=builder /buildout/dsh /buildout/dsh
COPY --from=builder /src/dsh-rs/config/agent-presets /config/agent-presets

# ---------- 阶段四：js，拉取 JS 资产仓库并构建 web/dist/vendor（开发即运行布局） ----------
# JS_ROOT 目录约定（来自 https://github.com/aogg/deepseek-harness-rs-js）：
#   web/dist/index.html、web/dist/plugins/manifest.json、web/dist/plugins/*.js、
#   web/dist/assets/*、plugins/<pkg>/package.json + lib/client.js、
#   runtime-js/runner.cjs、runtime-js/computer-js.cjs、runtime-js/acorn.cjs、
#   runtime-js/browser-video.js（另附 runtime-js/ACORN-LICENSE）
# 其中 runtime-js 的 4 个运行时内核脚本已随 JS 仓库分发，是 JS_ROOT 的必需项
# （主仓 js_bundle.rs 的 validate_root 会强制校验，缺了启动报错）。
# 仓库里的 installer/native-install-upgrade.cjs 只被 Windows 打包脚本使用，
# 运行时不需要，镜像不复制。
# 与主仓同样用 fetch --depth 1 + checkout --detach FETCH_HEAD，兼容分支名 / commit SHA；
# 独立阶段保证只换 JS ref 或上游 ref 时 Rust 的 recipe/cook/build 层全命中，反之亦然。
# 基底从 chef（rust 镜像）换成 node:24-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f：
# rust 镜像没有 node/pnpm/python3，js 资产仓 08060a0 起 web/dist 必须真正构建
# （链路见 build-js-assets.sh），node 镜像才是正确基底；digest 于 2026-12-24 经
# Docker Hub registry API 现场采集（OCI index 多架构清单），与 Dockerfile.assets
# 的构建阶段同基底，换 node 版本 = 重新采集替换两处，显式走 git 评审。
# artifacts 目标阶段只引用 builder，本阶段基底变更不影响工作流 A（零重编译）。
FROM node:24-bookworm@sha256:94e2ee3f505eff24c7ce2b866a6df9285f9652c42c9beefd1070ec3effc13e1f AS js

ARG ARGS_DSH_JS_REPO=https://github.com/aogg/deepseek-harness-rs-js.git
# fork 不带 tag，默认 main 分支，也兼容钉 40 位 commit SHA
# 工作流会先把 main 解析成 40 位 commit SHA 再传入，避免 BuildKit 把上次的
# `git fetch origin main` 当作缓存命中而跳过拉取；默认值 main 仍保留供本地手动构建
ARG ARGS_DSH_JS_REF=main

RUN set -eux; \
    git config --global http.version HTTP/1.1; \
    git init /src/dsh-js; \
    git -C /src/dsh-js remote add origin "${ARGS_DSH_JS_REPO}"; \
    ok=0; \
    for i in 1 2 3 4 5 6; do \
        if GIT_TERMINAL_PROMPT=0 git -C /src/dsh-js fetch --depth 1 origin "${ARGS_DSH_JS_REF}"; then ok=1; break; fi; \
        echo "fetch JS 第 ${i} 次失败，10 秒后重试"; \
        sleep 10; \
    done; \
    [ "${ok}" = 1 ]; \
    git -C /src/dsh-js checkout --detach FETCH_HEAD

# 上游 monorepo 与 ref（构建 web/dist 的 workspace 环境，默认 master 滚动）：
# patch_optional_plugin_boot.py 的契约断言锚定上游 client-web 源码的压缩产物
# 签名，上游漂移到契约断裂时把本参数改钉已验证的 40 位 commit SHA。
# ARG 放在 fetch 之后、构建 RUN 之前：换上游 ref 只让构建层失效，不重拉 JS 仓。
ARG ARGS_DSH_UPSTREAM_REPO=https://github.com/deepseek-ai/deepseek-harness.git
ARG ARGS_DSH_UPSTREAM_REF=master

# 构建依赖：python3（patch 与 vendor 脚本标准库实现）；node/npm/corepack 基底自带，
# git/ca-certificates bookworm 变体自带（本阶段不用 apt 装过别的，独立小层换上游
# ref 不失效、镜像 tag 重建时若 digest 未变整层命中）。
RUN apt-get update \
    && apt-get install -y --no-install-recommends python3 \
    && rm -rf /var/lib/apt/lists/*

# 共享构建链脚本：与 Dockerfile.assets 复用同一文件（构建上下文 = 本目录，
# 工作流 A/C 的 context 即 ./deepseek-harness-rs，天然包含）。
COPY build-js-assets.sh /build-js-assets.sh

# js 仓 URL 与 dist/plugins 基底的历史提交：官方 vite 产物没有 dist/plugins，
# build:runtime-plugins 需要 manifest.json 预先存在、且其中 13 个上游侧 js 在
# fork 源码里没有——构建链按 BASE_REF 从 js 仓自己的 git 历史浅提取上一次
# 入库的 dist/plugins（manifest 47 条 entry + 53 个 js）做基底，fork 35 个源
# 文件随后覆盖同名；仓库里不存任何静态资产。js 仓将来再入库 dist 时，更新
# BASE_REF 默认值即可。JS 仓 URL 复用上方 fetch 用的 ARG。
ARG ARGS_DSH_JS_BASE_REF=990ac8d715492b935bd705359d85da8e3acc4030

# 执行构建链：pnpm store 与 npm 缓存挂 cache mount（lockfile 不变时依赖零下载，
# 换 JS ref / 上游 ref 不连累依赖下载层）；链路末尾自带 JS_ROOT 必需项断言与
# manifest 一致性校验，残缺产物不会进 final 阶段。
RUN --mount=type=cache,target=/root/.local/share/pnpm/store \
    --mount=type=cache,target=/root/.npm \
    bash /build-js-assets.sh /src/dsh-js "${ARGS_DSH_UPSTREAM_REPO}" "${ARGS_DSH_UPSTREAM_REF}" "${ARGS_DSH_JS_REPO}" "${ARGS_DSH_JS_BASE_REF}"

# ---------- 阶段五：final，运行时镜像 ----------
FROM debian:trixie-slim

ENV DSH_HOME=/root/.dsh \
    DSH_PORT=3080 \
    PATH="/opt/dsh:${PATH}"

# 运行时依赖：
# - git                ：`plugin add github:owner/repo#<commit>` 内部就是 git clone/fetch（rs 安装器自实现）
# - ca-certificates/curl：HTTPS 与健康检查、下载钉版 rg
# - bubblewrap         ：rs 版会话内执行命令走 bwrap 沙箱，不装会话执行命令功能缺失
# - ripgrep            ：PATH 兜底。rs 找 rg 优先 <exe目录>/runtime/search/rg，
#                        找不到才回退 PATH——apt 的 ripgrep（trixie 14.1.1）作后备
# - nodejs             ：TS code 模式运行时依赖 node（trixie 20.19.2），非必需但不装缺功能；
#                        注意源码编译版不带官方 release 的 runtime/node，node 只能来自系统包
# - procps/tree/openssh-client/rsync：对齐 node 版参考的基础排障与远程工作区工具
RUN apt-get update \
    && apt-get install -y --no-install-recommends git ca-certificates bubblewrap curl ripgrep nodejs procps tree openssh-client rsync \
    && git config --global core.autocrlf false \
    && git config --global core.safecrlf false \
    && git config --global --add safe.directory '*' \
    && rm -rf /var/lib/apt/lists/*

# 主二进制：cargo 产物在 builder 阶段已 cp 到 /buildout（普通目录，
# 不依赖 cache mount，final 阶段可直接 COPY），放 /opt/dsh/deepseek-harness-rs（已在 PATH）
COPY --from=builder /buildout/dsh /opt/dsh/deepseek-harness-rs
RUN chmod +x /opt/dsh/deepseek-harness-rs

# 网页前端成品：来自独立 JS 仓库的 web/dist，放到可执行文件邻接目录 /opt/dsh/web/dist。
# 与下面的 /opt/dsh/plugins、/opt/dsh/runtime-js 共同构成 JS_ROOT=/opt/dsh
# （默认即 <exe 同目录>），dsh web 无需额外的 --js-dir / DSH_JS_DIR 即可发现 JS 资产。
COPY --from=js /src/dsh-js/web/dist /opt/dsh/web/dist

# 智能体预设：5 个预设（源码约定 <exe 同目录>/config/agent-presets）
COPY --from=builder /src/dsh-rs/config/agent-presets /opt/dsh/config/agent-presets

# 内置 8 插件（来自独立 JS 仓库的 JS_ROOT/plugins，不再是主仓的 release/plugins）：
# dsh-artifacts / dsh-auto-review / dsh-better-sidebar / dsh-context-jump /
# dsh-schedule / dsh-sidebar-workbench-suite / dsh-time-context / dsh-voice-input
# rs 启动时 materialize_bundled 会把它们同步进 profile 的 node_modules
COPY --from=js /src/dsh-js/plugins /opt/dsh/plugins

# 运行时内核（来自独立 JS 仓库的 JS_ROOT/runtime-js）：
# 4 个脚本（runner.cjs、computer-js.cjs、acorn.cjs、browser-video.js）随 JS 仓库
# 分发，是 JS_ROOT 的必需项——主仓 js_bundle.rs 的 validate_root 强制校验，
# 缺了 dsh web 启动直接报错；与 web/dist、plugins 一样放可执行文件邻接目录。
COPY --from=js /src/dsh-js/runtime-js /opt/dsh/runtime-js

# 钉版 rg：官方 release 用 musl 静态链接的 15.2.0（无任何 so 依赖，不怕 glibc 版本）。
# rs 找 rg 的第一优先路径是 <exe目录>/runtime/search/rg，即 /opt/dsh/runtime/search/rg，
# 放这里优先于 apt 的 ripgrep 生效；上面的 apt ripgrep 只作 PATH 兜底。
# github CDN 间歇断流时下载失败不炸构建：() 子 shell 失败走 || 降级提示，
# 继续 apt ripgrep 兜底（功能兼容，rs 解析顺序里 PATH 回退可用，宿主机实测定稿）。
RUN mkdir -p /opt/dsh/runtime/search; \
    ( curl -fsSL --retry 8 --retry-all-errors --retry-delay 3 -o /tmp/rg.tar.gz \
       https://github.com/BurntSushi/ripgrep/releases/download/15.2.0/ripgrep-15.2.0-x86_64-unknown-linux-musl.tar.gz \
      && tar -xzf /tmp/rg.tar.gz -C /tmp \
      && mv /tmp/ripgrep-15.2.0-x86_64-unknown-linux-musl/rg /opt/dsh/runtime/search/rg \
      && chmod +x /opt/dsh/runtime/search/rg \
      && rm -rf /tmp/rg.tar.gz /tmp/ripgrep-15.2.0-x86_64-unknown-linux-musl ) \
    || echo "[rg] github release 下载失败，继续用 apt 的 ripgrep（PATH 兜底，功能兼容）"

# 打包元信息用的主仓 ref（JS 仓 ref 由上面的 js 阶段消费，不进运行时环境）。
# 放在这里而不是 apt 前：从本次日志看，ARG 值会进入其后步骤的缓存键，
# 换了 ref 只让 PACKAGE.json 这一层失效，不连累 apt 装包层。
ARG ARGS_DSH_RS_REF=main

# 打包元信息（release 根目录的大写 PACKAGE.json 同款字段；故意小写不作为 node anchor）。
# version 用源码 ref 的前 7 位（cut 而非 bash 子串切片，RUN 的默认 shell 是 dash）：
# 传 40 位 commit SHA 时即 7 位短哈希、与镜像 tag 一一对应；传 main 分支时即 "main"、
# 对应 latest 标签。
RUN printf '%s\n' \
        '{' \
        '  "name": "deepseek-harness-rs",' \
        '  "version": "'"$(printf '%s' "${ARGS_DSH_RS_REF}" | cut -c1-7)"'",' \
        '  "host": "deepseek-harness-rs"' \
        '}' > /opt/dsh/PACKAGE.json

COPY docker-entrypoint.sh /docker-entrypoint.sh
# git 提交的文件 mode 不保证可执行位，显式 chmod 保证 ENTRYPOINT 能跑
RUN chmod +x /docker-entrypoint.sh

VOLUME [ "$DSH_HOME" ]

EXPOSE 3080

# HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
#     CMD curl -fsS --noproxy '*' "http://127.0.0.1:${DSH_PORT}/" >/dev/null || exit 1

ENTRYPOINT ["/docker-entrypoint.sh"]
