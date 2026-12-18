# ============================================================
# DeepSeek Harness Rust（deepseek-harness-rs）——my 版：预装 aogg 社区插件
# 在源码编译原装镜像之上，构建期预装 6 个 aogg 插件（3 个直接安装 + 3 个构建后布局）。
# 换插件版本 = 改下方各 commit 后重建镜像；容器运行后仍可用
# `deepseek-harness-rs plugin --profile web add github:...` 追加其他插件。
# ============================================================

# 基底 tag 必须与 registry 里的实际镜像 tag 一致（源码编译版的 tag 是源码
# commit 短哈希，如 233ba78 = 233ba78ad437f2293a1ff590ca513e5087a07ad4；
# workflow 同样传短哈希），本地 docker build 默认参数才能拉到基底
ARG ARGS_FROM=233ba78

FROM adockero/deepseek-harness-rs:${ARGS_FROM}

# 基底镜像已含：deepseek-harness-rs（/opt/dsh，在 PATH）/ git / bubblewrap /
# nodejs 20（apt）/ ripgrep（钉版 musl + apt 兜底）/ ca-certificates / curl。
# 数据目录模板机制：基底 entrypoint 首次启动时把 ${DSH_HOME}_bak 播种到 $DSH_HOME，
# 所以本 Dockerfile 全程在临时目录 /root/.dsh_wk 里定制，最后一刻 mv 成 _bak（见文件末尾）。

# ------------------------------------------------------------
# aogg 六插件清单（commit 均为核实过的仓库 HEAD，40 位全 SHA）：
#
# 直接安装（rs 安装器原生支持：仓库里 lib/client.js 等构建产物已被 git 跟踪）：
#   1) github:aogg/dsh-resume-on-restart#58049d62b02c2d06abf950369948277a9bd00ab7
#      工作区空闲时自动激活会话；lib/client.js 已提交 516KB
#   2) github:aogg/dsh-im#4dfd264b262ab817d5aac3484d12e21ed8f5e676
#      IM 即时通讯；lib/client.js 已提交 2,023,200B，贴着 rs 的 2 MiB(2,097,152B)
#      运行时门禁但未超（余量约 72KB）
#   3) github:aogg/dsh-ssh-workspace#054b11035bbd1e2c379d7e365d07880e2e31dbc8
#      远程 SSH 工作区；lib/client.js 已提交 524KB
#
# 必须构建后再布局（dist/ 或 lib/ 在上游被 .gitignore，git 拿到的仓库物理缺失
# client 入口文件，直接 add 会在 rs 校验 exports["./client"] 时失败）：
#   4) aogg/dsh-git-idea      @1138650587efbee869b64d63c454c55e7685385a
#      纯 node 拼接构建（node build.mjs && node build-package.mjs，零依赖），
#      产物 dist/client/client.js 实测 1,864,306B < 2MiB ✅
#   5) aogg/DSH-better-sidebar@955f7db27ced2b8e9bbf2707a0045ffa5c1ac041
#      lib/ 被 .gitignore；构建 = tsc + tsdown（pnpm，packageManager 钉 11.8.0），
#      产物 lib/client.js 实测 1,307,993B < 2MiB ✅（懒 chunk 见下方限制说明）
#   6) aogg/dsh-genui-a2ui    @097b17168dbd5ed7f1603f72c0c23a49ef3ae16e
#      lib/ 被 .gitignore；构建 = tsdown --config-loader native；
#      engines 要求 node ^22.18.0 || >=24.11.0，基底 apt nodejs 20 不满足，
#      故构建期临时下载官方 node v24.11.0（engines 第二分支下限；产物结构/体积
#      已在本地 node 24 线实测核证），构建完即丢弃（运行时静态 bundle 不依赖 node 版本），
#      产物 lib/client.js 实测 83,219B ✅
#
# —— 3 个构建型插件的路线决策（读 rs 源码后选定「手工布局」而非放弃）——
# rs 安装器只吃 github: 仓库原文（native_plugin.rs 的 add 只认
# github:owner/repo#<40位commit>，不执行任何 build），这 3 个无法用 add 安装。
# 但 rs 的运行时加载端没有任何「必须由安装器写入」的强校验（已核对源码）：
#   - 启动加载 discover()（crates/host/dsh-host/src/client_plugins.rs）只按
#     profile 的 package.json dependencies 键名找 node_modules/<pkg>/package.json，
#     校验 dsh.client.platform=web + exports["./client"] + 入口 ≤2MiB；
#   - plugins.json 条目只需是含非空 id/name 字符串的对象（plugin_profile.rs 的 validate）；
#   - 事务 journal（.dsh-plugin-transaction.json）只在本机文件存在时才触发恢复回滚，
#     手工布局不产生 journal，不会被回滚；对 node_modules 内容没有 sha256 摘要比对；
#   - 内置插件同步 materialize_bundled 只跳过 dependencies 值 == "bundled" 的名字，
#     手工写入的 github: 值不受影响（dsh-better-sidebar 恰与内置插件同名，借此完成
#     接管：内置目录停止同步，profile 里只有 aogg 版，不会双加载）。
# 结论：git clone 固定 commit → 本地构建 → 产物按 exports 结构放进
# profiles/web/node_modules/<pkg>/，再手工更新 profile 的 package.json dependencies
# 与 plugins.json 条目（格式完全对照 rs add 的写入），运行时加载与直装无异。
#
# —— 已知功能边界（上游与 rust 版的兼容面，非布局缺陷）——
# rs 只运行纯 Web 客户端、只 serve 入口 + dsh.client.assets 声明的资产；
#   - dsh-better-sidebar 的懒 chunk（editor/mermaid/terminal 等，editor 2.5MB、
#     mermaid 7.08MB）上游经插件 host 侧 /sidebar/bundle 路由加载，rs 不执行
#     host 侧代码，该部分懒加载不可用；核心文件树/任务/侧聊（入口内联部分）可用；
#   - dsh-genui-a2ui 的 4 个懒 chunk 经 require.async 相对引用，rs 侧以
#     dsh.client.assets 显式声明补齐（见下方 node -e 注入），单 chunk 最大
#     mermaid 2.6MB < 8MiB 资产上限、合计约 5.4MB < 32MiB 总上限；
#   - dsh-git-idea 的 /api/* 只读数据接口在 host 侧，rs 下面板数据能力受限。
# ------------------------------------------------------------

# ============================================================
# 第一步：初始化 web profile + 直接安装 3 个免构建插件
# 构建期不能用真实 $DSH_HOME（/root/.dsh 是 VOLUME 且要留给 entrypoint 播种），
# 用临时 DSH_HOME=/root/.dsh_wk；`web --dump-config` 只初始化 profiles/web
# （package.json / cordis.patch.yml / pnpm-workspace.yaml）后立即退出，不启动服务。
# rs 的 plugin add 自带 git clone+fetch（内部调 git，基底已装），不经过 pnpm；
# rs 安装器内部 git 无重试，跨境代理会间歇掐断 git CONNECT 隧道（宿主机实测踩坑：
# "Proxy CONNECT aborted"），所以每条 add 外套 6 次重试、间隔 10 秒，最后用
# plugin list | grep 逐个断言装上，绝不带病继续。
# ============================================================
RUN set -eux; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs web --dump-config; \
    ok=0; \
    for i in 1 2 3 4 5 6; do \
        if DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web add github:aogg/dsh-resume-on-restart#58049d62b02c2d06abf950369948277a9bd00ab7; then ok=1; break; fi; \
        echo "add dsh-resume-on-restart 第 ${i} 次失败，10 秒后重试"; \
        sleep 10; \
    done; \
    [ "${ok}" = 1 ]; \
    ok=0; \
    for i in 1 2 3 4 5 6; do \
        if DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web add github:aogg/dsh-im#4dfd264b262ab817d5aac3484d12e21ed8f5e676; then ok=1; break; fi; \
        echo "add dsh-im 第 ${i} 次失败，10 秒后重试"; \
        sleep 10; \
    done; \
    [ "${ok}" = 1 ]; \
    ok=0; \
    for i in 1 2 3 4 5 6; do \
        if DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web add github:aogg/dsh-ssh-workspace#054b11035bbd1e2c379d7e365d07880e2e31dbc8; then ok=1; break; fi; \
        echo "add dsh-ssh-workspace 第 ${i} 次失败，10 秒后重试"; \
        sleep 10; \
    done; \
    [ "${ok}" = 1 ]; \
    echo "== 直装 3 插件完成，逐个断言 =="; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web list | grep dsh-resume-on-restart; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web list | grep dsh-im; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web list | grep dsh-ssh-workspace

# ============================================================
# 第二步：3 个构建型插件——临时 node24 构建 + 手工布局进 profile
# 全部放在一个 RUN 里：node24 是构建期一次性工具，同层下载同层删除，
# 不给运行时镜像留下第二个 node。
#
# register_plugin 是手工注册的公共函数（rs add 写入格式的复刻，读源码对照过）：
#   - profile package.json：dependencies["<pkg>"] = "github:<owner>/<repo>#<commit>"
#     （保留 init_profile 生成的 dsh.profile.bundles 等其余字段，原地读改写）；
#   - plugins.json：追加 { "id": <pkg>, "name": <pkg>, "disabled": false }
#     （格式对照 native_plugin.rs update_documents 的写入）；
# 校验 client 入口存在且 ≤2MiB（对齐 rs discover 的运行时门禁）。
# 注意：node -e 的单引号脚本体里绝不能出现行尾反斜杠（会被 JS 当字面字符）。
# ============================================================
RUN set -eux; \
    # ---- 临时 node v24.11.0：满足 dsh-genui-a2ui 的 engines ^22.18.0 || >=24.11.0
    # ---- 与 tsdown --config-loader native（node20 不满足 engines）；选 24 线因产物
    # ---- 已在本地 node 24 实测核证；用 .tar.gz 而非 .tar.xz，省掉 trixie-slim
    # ---- 可能没有的 xz-utils
    curl -fsSL --retry 3 -o /tmp/node.tar.gz \
        https://nodejs.org/dist/v24.11.0/node-v24.11.0-linux-x64.tar.gz; \
    mkdir -p /opt/node-build; \
    tar -xzf /tmp/node.tar.gz -C /opt/node-build --strip-components=1; \
    rm -f /tmp/node.tar.gz; \
    export PATH=/opt/node-build/bin:${PATH}; \
    node -v; \
    npm install -g pnpm@11.8.0; \
    # ---- 仓库浅取公共函数：固定 http/1.1（跨境 git HTTP2 偶发 framing 断流）
    # ---- + 6 次重试间隔 10 秒（代理间歇掐 git CONNECT 隧道，宿主机实测踩坑）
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
    register_plugin() { \
      node -e 'const fs=require("fs");const [name,spec]=process.argv.slice(1);const prof="/root/.dsh_wk/profiles/web";const pkgPath=prof+"/package.json";const pkg=JSON.parse(fs.readFileSync(pkgPath,"utf8"));pkg.dependencies=pkg.dependencies||{};pkg.dependencies[name]=spec;fs.writeFileSync(pkgPath,JSON.stringify(pkg,null,2)+"\n");const plPath=prof+"/plugins.json";const pl=fs.existsSync(plPath)?JSON.parse(fs.readFileSync(plPath,"utf8")):[];if(!pl.some((e)=>e.id===name))pl.push({id:name,name:name,disabled:false});fs.writeFileSync(plPath,JSON.stringify(pl,null,2)+"\n");console.log("registered",name,"->",spec);' "$1" "$2"; \
    }; \
    \
    # ---- git 浅取指定 commit：rs add 内部同款手法（GitHub 支持按 40 位 SHA fetch；
    # ---- --depth 1 clone 拿不到任意历史 commit，所以用 init + fetch）
    mkdir -p /tmp/build; \
    \
    # ==================================
    # 4) dsh-git-idea（纯拼接构建，零依赖，node build.mjs + build-package.mjs）
    # ==================================
    mkdir -p /tmp/build/dsh-git-idea; \
    cd /tmp/build/dsh-git-idea; \
    git init -q; \
    git remote add origin https://github.com/aogg/dsh-git-idea.git; \
    fetch_commit . 1138650587efbee869b64d63c454c55e7685385a; \
    git checkout -q --detach FETCH_HEAD; \
    node build.mjs; \
    node build-package.mjs; \
    P=/root/.dsh_wk/profiles/web/node_modules/dsh-git-idea; \
    mkdir -p "$P"; \
    cp -a package.json cordis.patch.yml dist README.md LICENSE docs "$P"/; \
    test -f "$P/dist/client/client.js"; \
    [ "$(wc -c < "$P/dist/client/client.js")" -le 2097152 ]; \
    register_plugin dsh-git-idea github:aogg/dsh-git-idea#1138650587efbee869b64d63c454c55e7685385a; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web list | grep dsh-git-idea; \
    \
    # ==================================
    # 5) DSH-better-sidebar（tsc + tsdown；packageManager 钉 pnpm@11.8.0）
    # ==================================
    mkdir -p /tmp/build/DSH-better-sidebar; \
    cd /tmp/build/DSH-better-sidebar; \
    git init -q; \
    git remote add origin https://github.com/aogg/DSH-better-sidebar.git; \
    fetch_commit . 955f7db27ced2b8e9bbf2707a0045ffa5c1ac041; \
    git checkout -q --detach FETCH_HEAD; \
    # ---- install 后根包的 prepare=tsdown 会自动构建一遍，pnpm run build 再幂等重建
    # ---- （build = 删 lib → tsc 出 lib/types → tsdown 出 lib/*.js）
    pnpm install --frozen-lockfile; \
    pnpm run build; \
    P=/root/.dsh_wk/profiles/web/node_modules/dsh-better-sidebar; \
    mkdir -p "$P/lib"; \
    cp -a package.json cordis.patch.yml locale icon.svg README.md README_EN.md LICENSE "$P"/; \
    # ---- lib 只拷 .js 与 types，排除 .map（sourcemap 合计约 38MB，运行时无用）
    cp -a lib/*.js lib/types "$P/lib/"; \
    test -f "$P/lib/client.js"; \
    [ "$(wc -c < "$P/lib/client.js")" -le 2097152 ]; \
    register_plugin dsh-better-sidebar github:aogg/DSH-better-sidebar#955f7db27ced2b8e9bbf2707a0045ffa5c1ac041; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web list | grep dsh-better-sidebar; \
    \
    # ==================================
    # 6) dsh-genui-a2ui（tsdown --config-loader native；package-lock.json 用 npm ci）
    # ==================================
    mkdir -p /tmp/build/dsh-genui-a2ui; \
    cd /tmp/build/dsh-genui-a2ui; \
    git init -q; \
    git remote add origin https://github.com/aogg/dsh-genui-a2ui.git; \
    fetch_commit . 097b17168dbd5ed7f1603f72c0c23a49ef3ae16e; \
    git checkout -q --detach FETCH_HEAD; \
    npm ci --no-audit --no-fund; \
    npm run build; \
    P=/root/.dsh_wk/profiles/web/node_modules/dsh-genui-a2ui; \
    mkdir -p "$P"; \
    cp -a package.json cordis.patch.yml lib locale assets README.md README.en.md LICENSE THIRD_PARTY_NOTICES.md "$P"/; \
    test -f "$P/lib/client.js"; \
    [ "$(wc -c < "$P/lib/client.js")" -le 2097152 ]; \
    # ---- 补声明 dsh.client.assets：rs 只 serve 入口 + 显式 assets（对照内置
    # ---- dsh-better-sidebar / dsh-sidebar-workbench-suite 的 chunk 声明格式）。
    # ---- 上游 4 个懒 chunk 在 node 版宿主下由整包静态服务兜底，rs 必须逐个声明
    # ---- 才能经 /plugins/external/<stem>/<name> 路由被客户端取到；纯增量，不改代码。
    node -e 'const fs=require("fs");const p="/root/.dsh_wk/profiles/web/node_modules/dsh-genui-a2ui/package.json";const m=JSON.parse(fs.readFileSync(p,"utf8"));m.dsh=m.dsh||{};m.dsh.client=m.dsh.client||{};m.dsh.client.assets={"client.runtime.js":"./lib/client.runtime.js","client.streaming.js":"./lib/client.streaming.js","client.echarts.js":"./lib/client.echarts.js","client.mermaid.js":"./lib/client.mermaid.js"};fs.writeFileSync(p,JSON.stringify(m,null,2)+"\n");console.log("dsh.client.assets declared for dsh-genui-a2ui");'; \
    register_plugin dsh-genui-a2ui github:aogg/dsh-genui-a2ui#097b17168dbd5ed7f1603f72c0c23a49ef3ae16e; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web list | grep dsh-genui-a2ui; \
    \
    # ---- 手工布局收尾校验：plugin list 应已含全部 6 个（3 直装 + 3 手工）；
    # ---- 断言 profile 内不存在事务 journal（存在会让启动端回滚到 last-good）
    cd /; \
    echo "== 手工布局 3 插件完成，plugin list 全量校验 =="; \
    [ "$(DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web list | wc -l)" -ge 6 ]; \
    DSH_HOME=/root/.dsh_wk deepseek-harness-rs plugin --profile web list; \
    test ! -e /root/.dsh_wk/profiles/web/.dsh-plugin-transaction.json; \
    \
    # ---- 清理构建期临时物：node24 与仓库副本只在构建层存在，运行时用基底 apt nodejs
    rm -rf /tmp/build /opt/node-build

# ============================================================
# 第三步：定制完成，把临时目录变成 entrypoint 首启播种用的模板。
# mv 必须最后：基底 entrypoint 的播种判断是「_bak 存在 且 $DSH_HOME 为空」，
# 顺序反了会把中间态当模板。构建期绝不能碰真实 /root/.dsh（VOLUME 挂载点）。
# ============================================================
RUN rm -rf /root/.dsh_bak && mv /root/.dsh_wk /root/.dsh_bak
