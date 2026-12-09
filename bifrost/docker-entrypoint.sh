#!/bin/sh
# Bifrost CLI 容器入口脚本：把 BIFROST_* 环境变量翻译成 bifrost start 参数
# 首个参数不是 start 时（如 --version、status、sh）直接透传，便于在容器里做诊断
set -eu

# ////////////////  工具函数  start  ////////////////////////////////////////////////
# 布尔环境变量判定：true/1/yes/on 为真（大小写不敏感），其余为假
is_true() {
    case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
        1|true|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}
# ////////////////  工具函数  end ////////////////////////////////////////////////

# ////////////////  参数分流  start  ////////////////////////////////////////////////
# 透传模式：docker run ... bifrost --version / bifrost status / sh 等
if [ "$#" -gt 0 ] && [ "$1" != "start" ]; then
    exec "$@"
fi
# ////////////////  参数分流  end ////////////////////////////////////////////////

# ////////////////  准备数据目录  start  ////////////////////////////////////////////////
# 数据目录：规则、证书、流量库、日志都在这里（对应 -v /data）
DATA_DIR="${BIFROST_DATA_DIR:-/data}"
mkdir -p "${DATA_DIR}"
# ////////////////  准备数据目录  end ////////////////////////////////////////////////

# ////////////////  CA 证书  start  ////////////////////////////////////////////////
# 容器内没有系统证书安装界面，只生成 CA 并把 crt 导出到数据目录，供客户端自行信任。
# 已存在 CA 时 ca generate 会失败，这里按"已存在"处理，不阻断启动。
if is_true "${BIFROST_CA_GENERATE:-true}"; then
    if bifrost ca generate >/dev/null 2>&1; then
        echo "[entrypoint] CA 已生成(ca generated) data_dir=${DATA_DIR}"
    else
        echo "[entrypoint] 跳过CA生成(ca generate failed, 可能已存在) data_dir=${DATA_DIR}" >&2
    fi
    # 导出 CA 证书（客户端导入用），导出失败不阻断启动
    if bifrost ca export -o "${DATA_DIR}/bifrost-ca.crt" >/dev/null 2>&1; then
        echo "[entrypoint] CA 已导出(ca exported) path=${DATA_DIR}/bifrost-ca.crt"
    else
        echo "[entrypoint] CA 导出失败(ca export failed) data_dir=${DATA_DIR}" >&2
    fi
fi
# ////////////////  CA 证书  end ////////////////////////////////////////////////

# ////////////////  管理端远程访问  start  ////////////////////////////////////////////////
# 管理端默认只允许 127.0.0.1/localhost 访问，容器里必须开远程访问 + 密码，
# 宿主机/LAN 浏览器才能打开 http://<ip>:<port>/_bifrost/。
# 这两条都是写数据目录的本地命令，不依赖 daemon，启动前执行即可。
if [ -n "${BIFROST_ADMIN_PASSWORD:-}" ]; then
    printf '%s\n' "${BIFROST_ADMIN_PASSWORD}" | bifrost admin passwd --password-stdin
    bifrost admin remote enable
    echo "[entrypoint] 管理端远程访问已开启(admin remote enabled) username=admin"
fi
# ////////////////  管理端远程访问  end ////////////////////////////////////////////////

# ////////////////  组装启动参数  start  ////////////////////////////////////////////////
# 全局参数：代理监听地址/端口 + 日志输出到 console（docker logs 可见，文件日志仍保留在 /data/logs）
set -- -H "${BIFROST_HOST:-0.0.0.0}" -p "${BIFROST_PORT:-9900}" \
    --log-output console --log-level "${BIFROST_LOG_LEVEL:-info}"

# 可选独立 SOCKS5 端口（不设置则 SOCKS5 复用主端口）
if [ -n "${BIFROST_SOCKS5_PORT:-}" ]; then
    set -- "$@" --socks5-port "${BIFROST_SOCKS5_PORT}"
fi

# start 子命令：
#   -y                 自动确认交互（如"已在运行是否重启"），避免非交互环境阻塞
#   --no-system-proxy  容器内没有桌面/系统代理，不需要改写系统网络设置
#   --skip-cert-check  容器里没有桌面的证书安装环境，启动时的 CA 系统信任库安装检查必然失败
#                      （实测会以 "Failed to execute copy command" 退出）；CA 已在上面用
#                      ca generate 生成并导出到 /data，供客户端自行信任，不影响 TLS 抓包
set -- "$@" start -y --no-system-proxy --skip-cert-check

# 局域网访问：默认开启。interactive 模式下 --allow-lan 放行私有网段，
# Docker 网桥（172.x）属于私有网段，宿主机才能用上代理
if is_true "${BIFROST_ALLOW_LAN:-true}"; then
    set -- "$@" --allow-lan
fi

# 访问控制模式：local_only / whitelist / interactive / allow_all
if [ -n "${BIFROST_ACCESS_MODE:-}" ]; then
    set -- "$@" --access-mode "${BIFROST_ACCESS_MODE}"
fi

# 客户端 IP 白名单（逗号分隔，支持 CIDR）
if [ -n "${BIFROST_WHITELIST:-}" ]; then
    set -- "$@" --whitelist "${BIFROST_WHITELIST}"
fi

# 代理认证：支持逗号分隔的多个 USER:PASS，逐个传 --proxy-user
if [ -n "${BIFROST_PROXY_USER:-}" ]; then
    OLD_IFS="${IFS}"
    IFS=","
    set -f
    for proxy_user in ${BIFROST_PROXY_USER}; do
        if [ -n "${proxy_user}" ]; then
            set -- "$@" --proxy-user "${proxy_user}"
        fi
    done
    set +f
    IFS="${OLD_IFS}"
fi

# HTTPS 抓包：默认关闭全局 intercept，按域名收窄更安全
if is_true "${BIFROST_INTERCEPT:-false}"; then
    set -- "$@" --intercept
fi
if [ -n "${BIFROST_INTERCEPT_INCLUDE:-}" ]; then
    set -- "$@" --intercept-include "${BIFROST_INTERCEPT_INCLUDE}"
fi
if [ -n "${BIFROST_INTERCEPT_EXCLUDE:-}" ]; then
    set -- "$@" --intercept-exclude "${BIFROST_INTERCEPT_EXCLUDE}"
fi

# 额外参数：按空格拆分追加（值内不能含空格，如 BIFROST_EXTRA_ARGS="--no-disconnect-on-config-change"）
if [ -n "${BIFROST_EXTRA_ARGS:-}" ]; then
    OLD_IFS="${IFS}"
    IFS=" "
    set -f
    for extra_arg in ${BIFROST_EXTRA_ARGS}; do
        set -- "$@" "${extra_arg}"
    done
    set +f
    IFS="${OLD_IFS}"
fi
# ////////////////  组装启动参数  end ////////////////////////////////////////////////

# 最终 exec：PID 1 是 bifrost 进程本身，日志走 stdout，SIGTERM 可优雅退出
echo "[entrypoint] 启动(exec): bifrost $*"
exec bifrost "$@"
