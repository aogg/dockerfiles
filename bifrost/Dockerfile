# Bifrost Docker 镜像（CLI 模式，无桌面端）
# 上游：https://github.com/bifrost-proxy/bifrost （Rust 高性能 HTTP/HTTPS/SOCKS5/HTTP3 代理 + 管理端 Web UI）
# 端口：9900 HTTP 代理 + 管理端 Web UI（/_bifrost/） | 1080 可选 SOCKS5
# 数据：/data（规则、证书、流量库、日志）
FROM alpine:3.21

# BIFROST_VERSION：固定的上游 release 版本（release 提供 linux-musl 静态二进制，与 alpine 匹配）
ARG BIFROST_VERSION=v0.0.206
# BIFROST_ASSET_MIRROR：可选 GitHub 下载加速前缀（如 https://ghfast.top），留空直连；
# 镜像只改下载链路，tar 包仍按上游官方 checksums.txt 的 sha256 严格校验
ARG BIFROST_ASSET_MIRROR=""
# TARGETARCH 由 buildx 自动注入（amd64 / arm64）
ARG TARGETARCH

# 运行期依赖：HTTPS 校验（ca-certificates）、时区（tzdata）；
# 构建期下载/校验用 busybox 自带的 wget / tar / sha256sum
RUN apk add --no-cache ca-certificates tzdata

# ////////////////  下载并安装 bifrost 二进制  start  ////////////////////////////////////////////////
# 1. 按 TARGETARCH 映射上游 asset 架构名，其他架构显式报错退出
# 2. 下载 musl tar.gz 与同版本 checksums.txt，用官方 sha256 校验后解包
# 3. install 到 /usr/local/bin，并执行 bifrost --version 做构建期自检
RUN set -eux; \
    case "${TARGETARCH:-amd64}" in \
        amd64) musl_arch="x86_64" ;; \
        arm64) musl_arch="aarch64" ;; \
        *) echo "unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    asset="bifrost-${BIFROST_VERSION}-${musl_arch}-unknown-linux-musl.tar.gz"; \
    release_url="https://github.com/bifrost-proxy/bifrost/releases/download/${BIFROST_VERSION}"; \
    if [ -n "${BIFROST_ASSET_MIRROR}" ]; then mirror="${BIFROST_ASSET_MIRROR%/}/"; else mirror=""; fi; \
    cd /tmp; \
    wget -q -O "${asset}" "${mirror}${release_url}/${asset}"; \
    wget -q -O checksums.txt "${mirror}${release_url}/bifrost-${BIFROST_VERSION}-checksums.txt"; \
    expected="$(awk -v a="${asset}" '$2 == a { print $1 }' checksums.txt)"; \
    actual="$(sha256sum "${asset}" | awk '{ print $1 }')"; \
    [ -n "${expected}" ] || { echo "no checksum entry for ${asset}" >&2; exit 1; }; \
    [ "${expected}" = "${actual}" ] || { echo "sha256 mismatch for ${asset}" >&2; exit 1; }; \
    tar -xzf "${asset}"; \
    install -m 0755 "bifrost-${BIFROST_VERSION}-${musl_arch}-unknown-linux-musl/bifrost" /usr/local/bin/bifrost; \
    rm -rf /tmp/bifrost-* /tmp/checksums.txt; \
    bifrost --version
# ////////////////  下载并安装 bifrost 二进制  end ////////////////////////////////////////////////

# 数据目录：规则/证书/流量库/日志都写在这里，挂卷持久化
ENV BIFROST_DATA_DIR=/data
RUN mkdir -p /data

WORKDIR /data
VOLUME ["/data"]

# 9900：HTTP 代理 + 管理端 Web UI（/_bifrost/） | 1080：可选 SOCKS5（设置 BIFROST_SOCKS5_PORT=1080）
EXPOSE 9900 1080

# 入口脚本把 BIFROST_* 环境变量翻译成 bifrost start 参数后 exec 前台运行（PID 1，SIGTERM 优雅退出）
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod 0755 /usr/local/bin/docker-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["start"]
STOPSIGNAL SIGTERM
