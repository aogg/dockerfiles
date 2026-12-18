# syntax=docker/dockerfile:1
# ============================================================
# DeepSeek Harness Rust（deepseek-harness-rs）——源码编译原装镜像
# 基于 https://github.com/aogg/deepseek-harness-rs （qiu7824 官方仓库的 aogg fork，
# fork 不带 tag，源码引用一律用 commit SHA）源码自行编译，
# 与 node 版 deepseek-harness 的差异：
#   - web 入口为 `deepseek-harness-rs web --host <h> --port <p>`，
#     --host 官方就接受 0.0.0.0（只打 WARNING），不需要 node 版那套
#     cordis.patch.yml 配置层覆盖，也就没有 webserver patch 文件
#   - rs 目前只装「纯 Web 客户端插件」（dsh.client.platform=web），
#     插件安装只认 github:owner/repo#<40位commit>
# 编译加速（BuildKit，# syntax 指令必须在文件第一行、任何注释之前）：
#   - cargo-chef 分层：依赖清单（recipe）单独成层，Cargo.lock 不变时
#     「依赖编译」整层缓存命中，源码改动只重编译自有 crate
#   - RUN --mount=type=cache：cargo 下载缓存与 target 编译产物跨构建持久化
# ============================================================

# ---------- 阶段一：chef，装 cargo-chef 与统一工具链 ----------
# 用 rust:1.97（bookworm，glibc 2.36）：官方镜像自带 rustup/cargo/gcc/git/ca-certificates，
# 不用再装编译工具链。bookworm 的 glibc 比 final 阶段 trixie（2.41）更老，
# 编译产物对 glibc 的要求只会更低，拿到 trixie 上运行没有问题。
FROM rust:1.97 AS chef

# rust-toolchain.toml 钉了 1.97.1；rust:1.97 镜像默认 toolchain 可能是 1.97.0，
# 这里显式把 default 设为 1.97.1：planner 的 prepare、builder 的 cook 都发生在
# 没有 rust-toolchain.toml 的目录里，不设 default 会退回 1.97.0，
# 与 build 阶段（源码目录里 toml 生效 = 1.97.1）工具链不一致会让缓存作废重编。
RUN rustup default 1.97.1 && rustc --version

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
# 钉住源码 commit（40 位全 SHA；fork 不带 tag，也兼容传分支名/官方 tag）
ARG ARGS_DSH_RS_REF=233ba78ad437f2293a1ff590ca513e5087a07ad4

# 通用源码获取（兼容 commit SHA / 分支名 / tag）：
# GitHub 支持 fetch by sha；fork 不带 tag，--branch 克隆法不可用。
# --depth 1 拿到的 commit 树里 web/dist、config/agent-presets、release/plugins 齐全。
# 网络健壮性（宿主机实测踩坑定稿）：
#   - git 的 HTTP/2 偶发 "Error in the HTTP2 framing layer"，固定降到 HTTP/1.1；
#   - 跨境代理对 git CONNECT 隧道间歇掐断（"Proxy CONNECT aborted"），
#     重试升到 6 次、间隔 10 秒，跨过抖动窗口；
#   - 全流程只在这里 fetch 这一次，builder 阶段直接 COPY 本阶段产物（见下）。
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

ARG ARGS_DSH_RS_REPO=https://github.com/aogg/deepseek-harness-rs.git
ARG ARGS_DSH_RS_REF=233ba78ad437f2293a1ff590ca513e5087a07ad4

WORKDIR /build

# 依赖清单层：只 COPY recipe.json（内容只随 Cargo.lock/依赖声明变化）。
# 它不变时下面整个 cook 层直接缓存命中，改源码不触发依赖重编译。
COPY --from=planner /recipe.json /build/recipe.json
# cook 目录里放一份 rust-toolchain.toml：cook 在没有源码的工作目录执行，
# 有这份文件 cargo 才会按钉版 1.97.1 跑，与后面 build 阶段完全一致
COPY --from=planner /src/dsh-rs/rust-toolchain.toml /build/rust-toolchain.toml

# cook：把 dsh-host-cli 闭包内的全部依赖编译进缓存挂载的 target。
#   -p dsh-host-cli 必须带：否则 cook 会按 recipe 编译整个 workspace 成员骨架，
#   连带 launcher 的 GTK4 系依赖（无显示环境必挂）——实测 cargo-chef 0.1.78 的
#   cook 子命令原生支持 -p（cargo chef cook --help 有 -p, --package 条目），
#   且实测编译列表里无任何 gtk4/gdk4/pango/cairo 系 crate；
#   ⚠️ cook 不接受 --locked（0.1.78 的参数表没有它，传了 clap 直接报错），
#   recipe 本身就是按 Cargo.lock 生成的骨架，版本已被钉死，语义等价；
#   ⚠️ 两个缓存挂载都用显式 id（dsh-rs-cargo-*）：BuildKit 的 cache mount
#   默认按 target 路径区分缓存，cook 在 /build/target、build 在 /src/dsh-rs/target，
#   路径不同默认就是两份缓存，依赖产物根本传不过去——显式同 id 才是同一份缓存，
#   cook 编好的依赖 .rlib 在 build 阶段被 cargo 直接增量复用。
RUN --mount=type=cache,id=dsh-rs-cargo-registry,target=/usr/local/cargo/registry \
    --mount=type=cache,id=dsh-rs-cargo-target,target=/build/target \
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
# target 挂缓存挂载（显式 id 与 cook 层一致）：cook 已把依赖编译产物留在里面，
# cargo 自动增量，本层只编译自有 crate；⚠️ 缓存挂载内容不进镜像层，所以编译完必须把
# 产物 cp 到普通目录 /buildout，后面 final 阶段才能 COPY 到。
RUN --mount=type=cache,id=dsh-rs-cargo-registry,target=/usr/local/cargo/registry \
    --mount=type=cache,id=dsh-rs-cargo-target,target=/src/dsh-rs/target \
    cargo build --release --locked -p dsh-host-cli --bin dsh \
 && mkdir -p /buildout \
 && cp target/release/dsh /buildout/dsh

# 网页前端成品（web/dist）、智能体预设（config/agent-presets）、
# 内置 8 个插件（release/plugins）都是仓库里 git 跟踪的现成文件，
# 直接 COPY 即可——rs 仓库里的 vite 构建跑不通，绝不要试图自己构建前端。


# ---------- 阶段二：final，运行时镜像 ----------
FROM debian:trixie-slim

ENV DSH_HOME=/root/.dsh \
    DSH_PORT=3080 \
    PATH="/opt/dsh:${PATH}"

ARG ARGS_DSH_RS_REF=233ba78ad437f2293a1ff590ca513e5087a07ad4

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

# 主二进制：cargo 产物在 builder 阶段已 cp 到 /buildout（缓存挂载外的普通目录，
# 缓存挂载内容不进镜像层，直接 COPY target 会拿不到文件），放 /opt/dsh/deepseek-harness-rs（已在 PATH）
COPY --from=builder /buildout/dsh /opt/dsh/deepseek-harness-rs
RUN chmod +x /opt/dsh/deepseek-harness-rs

# 网页前端成品：rs 的 web 入口从这里 serve（源码约定 <exe 同目录>/web/dist）
COPY --from=builder /src/dsh-rs/web/dist /opt/dsh/web/dist

# 智能体预设：5 个预设（源码约定 <exe 同目录>/config/agent-presets）
COPY --from=builder /src/dsh-rs/config/agent-presets /opt/dsh/config/agent-presets

# 内置 8 插件：dsh-artifacts / dsh-auto-review / dsh-better-sidebar / dsh-context-jump /
# dsh-schedule / dsh-sidebar-workbench-suite / dsh-time-context / dsh-voice-input
# rs 启动时 materialize_bundled 会把它们同步进 profile 的 node_modules
COPY --from=builder /src/dsh-rs/release/plugins /opt/dsh/plugins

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

# 打包元信息（release 根目录的大写 PACKAGE.json 同款字段；故意小写不作为 node anchor）。
# version 用源码 ref 的前 7 位短哈希（cut 而非 bash 子串切片，RUN 的默认 shell 是 dash），
# 与镜像 tag（短哈希）一一对应。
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
