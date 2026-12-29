# ============================================================
# DeepSeek Harness Rust（deepseek-harness-rs）——my 版：预装 aogg 社区插件
# 在源码编译原装镜像（latest，已含 Node 24 + pnpm 11）之上，构建期预装 6 个 aogg 插件。
#
# 2026-12-29 改版（对齐官方 pnpm 插件链路）：
#   - 插件管理已走 pnpm（`dsh plugin add` 内部就是 pnpm add），本文件不再手工改
#     profile/node_modules，6 个插件全部经 `deepseek-harness-rs plugin --profile web add`
#     安装（与运行时用户手动装插件同一条链路，插件清单/校验/启用状态全部由 dsh 写入）。
#   - 6 个插件在构建期按固定 40 位 commit 检出 → 需要构建的先构建 → 整棵工作树打成
#     npm 包 tar.gz 放到 /opt/dsh-my-plugin-packages/ 持久保存；profile 的 package.json
#     里依赖写成 file:/opt/dsh-my-plugin-packages/<name>.tgz，保留该目录，容器内后续
#     pnpm add/remove 才能继续解析这些 file: 依赖。
#   - 依赖里带原生构建脚本的（dsh-ssh-workspace 的 ssh2/cpu-features）会被 pnpm 11 的
#     allowBuilds 门禁拦下：安装脚本捕获 pending-builds 清单 → DSH_APPROVED_BUILDS
#     批准 → 重试一次后安装成功。
# 换插件版本 = 改下方各 commit 后重建镜像；容器运行后仍可用
# `deepseek-harness-rs plugin --profile web add github:...` 追加其他插件。
# ============================================================

# 基底 tag 必须与 registry 里的实际镜像 tag 一致（源码编译版的 tag 是源码
# commit 短哈希，如 233ba78 = 233ba78ad437f2293a1ff590ca513e5087a07ad4；
# workflow 同样传短哈希），本地 docker build 默认参数才能拉到基底
ARG ARGS_FROM=233ba78

FROM adockero/deepseek-harness-rs:${ARGS_FROM}

# 基底镜像已含：deepseek-harness-rs（/opt/dsh，在 PATH）/ git / bubblewrap /
# Node 24（/usr/local/bin/node，DSH_NODE_BIN 指向它）/ pnpm 11（/usr/local/bin/pnpm）/
# ripgrep（钉版 musl + apt 兜底）/ ca-certificates / curl / python3 / make / g++。
# 数据目录模板机制：基底 entrypoint 首次启动时把 ${DSH_HOME}_bak 播种到 $DSH_HOME，
# 所以本 Dockerfile 全程在临时目录 /root/.dsh_wk 里定制，最后一刻 mv 成 _bak（见文件末尾）。

# ------------------------------------------------------------
# aogg 六插件清单（commit 均为核实过的仓库 HEAD，40 位全 SHA）：
#
# 1) dsh-resume-on-restart @58049d62b02c2d06abf950369948277a9bd00ab7
#    工作区空闲时自动激活会话；免构建（lib 已提交）
# 2) dsh-im                @7f88f3896864e9c3bb4a050ac99676592b2f5362
#    IM 即时通讯（npm 包名 @xmanrui/dsh-im）；免构建（lib/ 已提交）
# 3) dsh-ssh-workspace     @6587ffaae5ff1cc3d55026064ae06f10db3dcd95
#    远程 SSH 工作区（npm 包名 @shiqyka/dsh-ssh-workspace）；免构建（lib/ 已提交）；
#    运行依赖 ssh2/cpu-features 带原生构建脚本，安装期经 allowBuilds 批准（见第二步）
# 4) dsh-git-idea          @1138650587efbee869b64d63c454c55e7685385a
#    IDEA 风格 git 面板；纯 node 拼接构建（node build.mjs && node build-package.mjs，零依赖）
# 5) DSH-better-sidebar    @27e087eb6106bf1732722d681800c7d6a370f799
#    增强侧边栏；pnpm install（prepare=tsdown）+ pnpm run build 出 lib/
# 6) dsh-genui-a2ui        @097b17168dbd5ed7f1603f72c0c23a49ef3ae16e
#    Google A2UI 生成式界面；package-lock.json 经 pnpm import 转换 → pnpm install
#    --frozen-lockfile --ignore-scripts → pnpm run build；engines 要求 node ^22.18 || >=24.11，
#    镜像 Node 24 满足
#
# 6 个插件现在都同时声明 dsh.bundle.patch（Node 宿主/混合插件）与 dsh.client.platform=web，
# 安装走 pnpm 并在 profile 登记 bundle 行；宿主半部由镜像内置 Node 24 插件宿主加载。
# ------------------------------------------------------------

# ============================================================
# 第一步：按固定 commit 检出 6 个插件，需要构建的构建，统一打成 tar.gz 放到
# /opt/dsh-my-plugin-packages/（整棵工作树剔除 .git 与 node_modules）。
# 构建工具全部用基底自带 node 24 / pnpm 11；临时目录 /tmp/build 同一 RUN 内清掉，
# 顺手清空 pnpm store（改由第二步重新拉取，避免把构建期 store 打进镜像层）。
# ============================================================
RUN set -eux; \
    fetch_commit() { \
      git -C "$1" config http.version HTTP/1.1; \
      ok=0; \
      i=1; \
      while [ "$i" -le 6 ]; do \
        if GIT_TERMINAL_PROMPT=0 git -C "$1" fetch -q --depth 1 origin "$2"; then ok=1; break; fi; \
        echo "fetch 第 ${i} 次失败，10 秒后重试"; \
        sleep 10; \
        i=$((i+1)); \
      done; \
      [ "${ok}" = 1 ]; \
    }; \
    clone_at() { \
      mkdir -p "/tmp/build/$1"; \
      git -C "/tmp/build/$1" init -q; \
      git -C "/tmp/build/$1" remote add origin "https://github.com/aogg/$1.git"; \
      fetch_commit "/tmp/build/$1" "$2"; \
      git -C "/tmp/build/$1" checkout -q --detach FETCH_HEAD; \
    }; \
    pack_tree() { \
      tar --exclude=.git --exclude=node_modules --transform='s,^\./,package/,' \
          -czf "/opt/dsh-my-plugin-packages/$1.tgz" -C "$2" .; \
    }; \
    mkdir -p /tmp/build /opt/dsh-my-plugin-packages; \
    \
    # 1) dsh-resume-on-restart（免构建） \
    clone_at dsh-resume-on-restart 58049d62b02c2d06abf950369948277a9bd00ab7; \
    pack_tree dsh-resume-on-restart /tmp/build/dsh-resume-on-restart; \
    \
    # 2) dsh-im（免构建） \
    clone_at dsh-im 7f88f3896864e9c3bb4a050ac99676592b2f5362; \
    pack_tree xmanrui-dsh-im /tmp/build/dsh-im; \
    \
    # 3) dsh-ssh-workspace（免构建） \
    clone_at dsh-ssh-workspace 6587ffaae5ff1cc3d55026064ae06f10db3dcd95; \
    pack_tree shiqyka-dsh-ssh-workspace /tmp/build/dsh-ssh-workspace; \
    \
    # 4) dsh-git-idea（纯 node 构建，零依赖） \
    clone_at dsh-git-idea 1138650587efbee869b64d63c454c55e7685385a; \
    cd /tmp/build/dsh-git-idea; \
    node build.mjs; \
    node build-package.mjs; \
    test -f dist/client/client.js; \
    pack_tree dsh-git-idea /tmp/build/dsh-git-idea; \
    \
    # 5) DSH-better-sidebar（pnpm install 触发 prepare=tsdown，pnpm run build 出全量 lib） \
    clone_at DSH-better-sidebar 27e087eb6106bf1732722d681800c7d6a370f799; \
    cd /tmp/build/DSH-better-sidebar; \
    pnpm install --frozen-lockfile; \
    pnpm run build; \
    test -f lib/client.js; \
    pack_tree dsh-better-sidebar /tmp/build/DSH-better-sidebar; \
    \
    # 6) dsh-genui-a2ui（package-lock.json 经 pnpm import 转换后用 pnpm 安装与构建） \
    clone_at dsh-genui-a2ui 097b17168dbd5ed7f1603f72c0c23a49ef3ae16e; \
    cd /tmp/build/dsh-genui-a2ui; \
    pnpm import; \
    pnpm install --frozen-lockfile --ignore-scripts; \
    pnpm run build; \
    test -f lib/client.js; \
    pack_tree dsh-genui-a2ui /tmp/build/dsh-genui-a2ui; \
    \
    cd /; \
    ls -la /opt/dsh-my-plugin-packages; \
    rm -rf /tmp/build /root/.local/share/pnpm/store /root/.cache /root/.npm

# ============================================================
# 第二步：初始化 web profile 并经 `deepseek-harness-rs plugin --profile web add`
# 逐个安装 /opt/dsh-my-plugin-packages/*.tgz（内部走 pnpm add）。
#   - 先给 profile 的 pnpm-workspace.yaml 补 minimumReleaseAge: 0（避开 pnpm 11
#     新包发布年龄门禁；与 entrypoint 对运行期新 profile 的处理一致）
#   - 若某插件安装被 pnpm 的构建脚本门禁拦下（exit 1 并写入 allowBuilds 待批准项），
#     读取 `plugin pending-builds` 输出的待批准清单，用 DSH_APPROVED_BUILDS 批准后
#     重试一次（DSH_APPROVED_BUILDS 是 dsh 插件安装的官方批准入口）
#   - 最后断言 6 个插件都在 plugin list 中、且没有残留事务 journal
# ============================================================
RUN set -eux; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs web --dump-config; \
    WS=/root/.dsh_wk/profiles/web/pnpm-workspace.yaml; \
    grep -qE '^[[:space:]]*minimumReleaseAge[[:space:]]*:' "$WS" || printf '\nminimumReleaseAge: 0\n' >> "$WS"; \
    add_plugin() { \
      pkg="$1"; \
      if DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web add "$pkg"; then return 0; fi; \
      pending="$(DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web pending-builds)"; \
      echo "待批准构建脚本（$pkg）: ${pending}"; \
      DSH_APPROVED_BUILDS="${pending}" DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web add "$pkg"; \
    }; \
    for pkg in /opt/dsh-my-plugin-packages/*.tgz; do add_plugin "$pkg"; done; \
    echo "== 6 插件安装完成，plugin list 全量校验 =="; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web list | tee /tmp/plugin-list.txt; \
    [ "$(wc -l < /tmp/plugin-list.txt)" -ge 6 ]; \
    test ! -e /root/.dsh_wk/profiles/web/.dsh-plugin-transaction.json; \
    cat /root/.dsh_wk/profiles/web/pnpm-workspace.yaml; \
    rm -f /tmp/plugin-list.txt

# ============================================================
# 第三步：定制完成，把临时目录变成 entrypoint 首启播种用的模板。
# mv 必须最后：基底 entrypoint 的播种判断是「_bak 存在 且 $DSH_HOME 为空」，
# 顺序反了会把中间态当模板。构建期绝不能碰真实 /root/.dsh（VOLUME 挂载点）。
# ============================================================
RUN rm -rf /root/.dsh_bak && mv /root/.dsh_wk /root/.dsh_bak