#!/usr/bin/env bash
set -e

echo "=============================================="
echo " DeepSeek Harness Rust 启动"
echo "=============================================="

# ============================================================
# 启动前清理凭据写锁 lock(锁)
# 背景：rs 版 credentials-local 是 node 版 dsh-atomic-write 的同形移植，
#       同样用 wx(独占创建标志) 建 <文件>.lock、内容为一行进程号 pid(进程号)。
#       创建后、写进程号前被打断会留下 0 字节锁；空锁读不出进程号，
#       抢占判定永远失败，凭据组件等满超时后抛错，服务起不来。
# 为什么直接删、不判进程号：容器每次启动，进程号都从 1 重新开始，
#       锁里记的旧进程号在新的一轮里没有意义；而且入口脚本执行到这里时
#       服务还没启动，本容器内不可能有正在写凭据的进程。
#       所以判据只有一条：文件存在就删。
# ============================================================
CRED_LOCK="${DSH_HOME:-/root/.dsh}/.credentials.yaml.lock"
if [ -f "$CRED_LOCK" ]; then
  echo "[dsh-rs-lock-clean] 发现上次运行残留的凭据写锁，删除: $CRED_LOCK"
  rm -f "$CRED_LOCK"
else
  echo "[dsh-rs-lock-clean] 未发现凭据锁文件，跳过"
fi

# ============================================================
# 模板播种：镜像构建期把定制好的 DSH_HOME 整体放在 ${DSH_HOME}_bak
# （见 my/Dockerfile 的收尾 mv），容器首次启动、$DSH_HOME 为空或不存在时，
# 把模板拷回 $DSH_HOME，让 profiles/web、已装插件、凭据目录结构就位。
# 原装镜像没有 _bak 目录，自动跳过；$DSH_HOME 已有数据（VOLUME 已挂载）时不覆盖。
# ============================================================
DSH_REAL="${DSH_HOME:-/root/.dsh}"
if [ -d "${DSH_REAL}_bak" ] && { [ ! -d "$DSH_REAL" ] || [ -z "$(ls -A "$DSH_REAL" 2>/dev/null)" ]; }; then
  echo "[dsh-rs-seed] 首次启动，从模板 ${DSH_REAL}_bak 播种 $DSH_REAL"
  mkdir -p "$DSH_REAL"
  cp -a "${DSH_REAL}_bak/." "$DSH_REAL/"
  ls -al "$DSH_REAL/profiles/web" 2>/dev/null || true
else
  echo "[dsh-rs-seed] 无需播种（无模板或 $DSH_REAL 已有数据）"
fi

# ============================================================
# pnpm 11 新包发布年龄门禁：给 web profile 的 pnpm-workspace.yaml 预置 minimumReleaseAge: 0
# 背景：dsh 插件安装（dsh plugin / 设置→插件 / 插件市场）全部走 pnpm add；pnpm 11 默认
#       minimumReleaseAge 非 0（新发布版本按"年龄"拦截，会静默装旧版），而 dsh 的 profile
#       模板只写 packages/nodeLinker/autoInstallPeers。官方 node 版镜像是预置该 key 绕过的，
#       这里在启动前补上（不动用户已有配置的其他内容）：
#         - 文件不存在：按 dsh 官方模板预建并带 minimumReleaseAge: 0
#           （dsh 首次初始化发现文件已存在会跳过、不会覆盖）
#         - 文件已存在但缺该 key：在文件末尾追加
# ============================================================
PNPM_WS="$DSH_REAL/profiles/web/pnpm-workspace.yaml"
if [ ! -f "$PNPM_WS" ]; then
  mkdir -p "$DSH_REAL/profiles/web"
  printf '%s\n' 'packages:' '  - .' '' 'nodeLinker: hoisted' 'autoInstallPeers: false' 'minimumReleaseAge: 0' > "$PNPM_WS"
  echo "[dsh-rs-pnpm] 预置 $PNPM_WS（含 minimumReleaseAge: 0）"
elif ! grep -qE '^[[:space:]]*minimumReleaseAge[[:space:]]*:' "$PNPM_WS"; then
  printf '\nminimumReleaseAge: 0\n' >> "$PNPM_WS"
  echo "[dsh-rs-pnpm] 已在 $PNPM_WS 追加 minimumReleaseAge: 0"
else
  echo "[dsh-rs-pnpm] $PNPM_WS 已配置 minimumReleaseAge，跳过"
fi

# ============================================================
# 执行初始化脚本目录：$DSH_HOME/docker-entrypoint-init-sh/*.sh
# 目录不存在时跳过；脚本按文件名顺序执行；任一脚本失败即终止启动（受 set -e 影响）
# ============================================================
if [ -d "$DSH_REAL/docker-entrypoint-init-sh" ]; then
  shopt -s nullglob
  for f in "$DSH_REAL"/docker-entrypoint-init-sh/*.sh; do
    echo "执行初始化脚本: $f"
    bash "$f"
  done
else
  echo "未发现初始化脚本目录: $DSH_REAL/docker-entrypoint-init-sh，跳过"
fi

echo "启动 web 服务"
# rs 的 web 子命令现已支持：
#   --host（仅接受 127.0.0.1 / 0.0.0.0，0.0.0.0 官方允许，只打 WARNING）、
#   --port（0-65535）、--trusted-host（可信主机名）、
#   --js-dir / --js-url / --js-sha256（JS 资产来源，另有 DSH_JS_DIR / DSH_JS_URL /
#   DSH_JS_SHA256 环境变量）。其中 --host 0.0.0.0 时远端 Host 仍全部放行
#   （WebTrustPolicy::for_bind(AllInterfaces) 会 allow_remote_host=true），
#   容器场景无需额外传 --trusted-host。默认 0.0.0.0 对容器外暴露；
#   要收紧到本机可用 docker run -e DSH_HOST=127.0.0.1 覆盖。
# "$@" 透传 docker run 末尾的额外参数（可透传上面的合法 web 参数）。
exec deepseek-harness-rs web --host "${DSH_HOST:-0.0.0.0}" --port "${DSH_PORT:-3080}" "$@"
