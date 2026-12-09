# Bifrost Docker 镜像（CLI 模式）

基于 [bifrost-proxy/bifrost](https://github.com/bifrost-proxy/bifrost) 构建的 Docker 镜像，**只跑 CLI 与管理端 Web UI，不含桌面端**。Bifrost 是 Rust 写的高性能代理，支持 HTTP/1.1、HTTP/2、HTTP/3(QUIC)、HTTPS(TLS 抓包)、SOCKS5(TCP/UDP)、WebSocket、gRPC、SSE，自带规则引擎、TLS 拦截、流量记录与 `/_bifrost/` 管理端 Web UI。

> 说明：容器内没有桌面环境，所以"系统代理""桌面端 App"相关能力不可用，这是预期行为；容器对外提供的是标准 HTTP/SOCKS5 代理端口 + 管理端网页。

## adockero/bifrost:cli 镜像标签

- `adockero/bifrost:cli` - CLI 模式镜像，前台运行 `bifrost start`，无桌面端
- `adockero/bifrost:latest` - 与 `cli` 同一个镜像（同一份构建产物）

多架构：`linux/amd64`、`linux/arm64`，`docker pull` 时自动选择当前架构。

### 快速开始

```bash
docker run -d --name bifrost \
  --restart=always \
  -p 9900:9900 \
  -p 1080:1080 \
  -v bifrost-data:/data \
  adockero/bifrost:cli
```

启动后：

- HTTP/HTTPS 代理地址：`http://<ip>:9900`（同一端口同时支持 SOCKS5，浏览器/系统代理填这个即可）
- SOCKS5：默认复用 9900；需要单独端口时加 `-e BIFROST_SOCKS5_PORT=1080`，再把 `-p 1080:1080` 用上，代理地址为 `socks5://<ip>:1080`
- 管理端 Web UI：`http://<ip>:9900/_bifrost/`

设置管理密码（必须，否则管理端只允许容器内 loopback 访问）：

```bash
docker run -d --name bifrost \
  --restart=always \
  -p 9900:9900 \
  -v bifrost-data:/data \
  -e BIFROST_ADMIN_PASSWORD=Bifrost123 \
  adockero/bifrost:cli
```

### 管理端 Web UI

- 地址：`http://<ip>:9900/_bifrost/`
- 默认用户名：`admin`；密码由 `-e BIFROST_ADMIN_PASSWORD=...` 指定（每次容器启动都会按该变量重设密码）
- **密码规则（上游密码策略）**：密码必须至少 6 位且同时包含字母和数字，否则启动时会报错退出（如 `Error: Config error: Password must contain both letters and digits`）。合法示例：`Bifrost123`、`Bifrost123!`；不合法示例：`password`（纯字母，无数字）、`123456`（纯数字）
- 管理端默认只允许 `127.0.0.1`/`localhost` 访问。设置了 `BIFROST_ADMIN_PASSWORD` 后，入口脚本会自动执行 `bifrost admin passwd` + `bifrost admin remote enable`，宿主机/LAN 浏览器才能打开
- 浏览器访问 Web UI 时不要禁用 gzip：管理端要求客户端支持 gzip，否则返回 `426 Upgrade Required`
- 管理端功能：规则编辑、TLS 拦截域名管理、流量查看/搜索/重放、Values、Scripts、Metrics 等

### HTTPS 抓包与 CA 证书

开启 TLS 抓包后，Bifrost 用自己签发的 CA 动态签发目标域名证书，客户端必须信任这个 CA 才能正常发起 HTTPS 请求。

```bash
# 1. 生成 CA 并把证书导出到数据卷（BIFROST_CA_GENERATE=true 时容器启动自动做）
docker exec bifrost ls -l /data/bifrost-ca.crt

# 2. 把 CA 拷到需要抓包的机器上
docker cp bifrost:/data/bifrost-ca.crt ./bifrost-ca.crt
```

然后把 `bifrost-ca.crt` 导入客户端系统/浏览器的"受信任的根证书颁发机构"：

- Windows：双击证书 → 安装到"受信任的根证书颁发机构"
- macOS：钥匙串访问导入后，双击证书设为"始终信任"
- Linux：复制到 `/usr/local/share/ca-certificates/` 后执行 `update-ca-certificates`
- 浏览器：Firefox 使用独立证书库，需要在 设置 → 隐私与安全 → 证书 中单独导入
- iOS/Android：安装描述文件后，iOS 还需在"设置 → 通用 → 关于本机 → 证书信任设置"里打开完全信任；Android 7+ 的 App 默认不信任用户安装的 CA

抓包注意：

- **不要默认全局 `--intercept`**（`-e BIFROST_INTERCEPT=true` 只适合临时排障）。按域名收窄更安全：
  ```bash
  -e BIFROST_INTERCEPT_INCLUDE="*.api.example.com,api.foo.com"
  ```
- 遇到 SSL pinning（证书固定）的 App/客户端，要么用 `-e BIFROST_INTERCEPT_EXCLUDE="*.pinned.example.com"` 排除，要么放弃抓该应用的包
- 容器里的 CA 不会安装进容器自己的系统信任库（容器内无桌面安装流程），也无需安装；抓包是否成功只取决于**客户端**是否信任导出的 `bifrost-ca.crt`

### 环境变量（docker run -e）

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `BIFROST_PORT` | `9900` | HTTP 代理端口，也是管理端 Web UI 端口（`/_bifrost/`） |
| `BIFROST_HOST` | `0.0.0.0` | 监听地址，容器内一般保持 `0.0.0.0` |
| `BIFROST_SOCKS5_PORT` | 空 | 单独监听 SOCKS5 的端口；不设置时 SOCKS5 与 HTTP 共用主端口 |
| `BIFROST_ACCESS_MODE` | 空（= `interactive`） | 访问控制模式：`local_only` / `whitelist` / `interactive` / `allow_all` |
| `BIFROST_ALLOW_LAN` | `true` | 是否放行局域网（私有网段）客户端，Docker 网桥属私有网段，关闭后宿主机可能无法使用代理 |
| `BIFROST_WHITELIST` | 空 | 客户端 IP 白名单，逗号分隔，支持 CIDR，如 `192.168.1.0/24,10.0.0.5` |
| `BIFROST_PROXY_USER` | 空 | 代理认证，格式 `USER:PASS`；逗号分隔可配多个（重复传 `--proxy-user`） |
| `BIFROST_ADMIN_PASSWORD` | 空 | 管理端密码；设置后启动时自动 `admin passwd` 并开启 `admin remote enable`。密码必须至少 6 位且同时包含字母和数字，否则容器启动失败（上游密码策略） |
| `BIFROST_INTERCEPT` | `false` | 是否开启全局 TLS 抓包；建议关掉，用下面的域名白名单收窄 |
| `BIFROST_INTERCEPT_INCLUDE` | 空 | TLS 抓包域名白名单，逗号分隔，支持通配符 `*.example.com` |
| `BIFROST_INTERCEPT_EXCLUDE` | 空 | TLS 抓包排除域名，逗号分隔，优先级高于 include |
| `BIFROST_LOG_LEVEL` | `info` | 日志级别：`trace` / `debug` / `info` / `warn` / `error` |
| `BIFROST_CA_GENERATE` | `true` | 启动前生成 CA 并导出 `/data/bifrost-ca.crt`，供客户端信任 |
| `BIFROST_EXTRA_ARGS` | 空 | 追加原始 CLI 参数，按空格拆分（**不支持含空格的值**），如 `--no-disconnect-on-config-change` |

布尔型变量认 `true`/`false`（大小写不敏感），也接受 `1/0`、`yes/no`、`on`。

### 数据卷（docker run -v）

| 卷路径 | 说明 |
| --- | --- |
| `/data` | 数据目录（`BIFROST_DATA_DIR`）：规则、CA 证书与私钥、流量库、Replay、Scripts、配置、日志。删了容器数据就没了，必须挂卷持久化 |

### 端口（docker run -p）

| 端口 | 说明 |
| --- | --- |
| `9900` | HTTP/HTTPS 代理 + SOCKS5（默认复用）+ 管理端 Web UI（`/_bifrost/`） |
| `1080` | 可选，单独 SOCKS5 端口；只有设置 `-e BIFROST_SOCKS5_PORT=1080` 时才会监听 |

### 常见用法

```bash
# 带代理认证 + 单独 SOCKS5 + 域名白名单抓包
docker run -d --name bifrost \
  --restart=always \
  -p 9900:9900 -p 1080:1080 \
  -v bifrost-data:/data \
  -e BIFROST_ADMIN_PASSWORD=Bifrost123 \
  -e BIFROST_PROXY_USER="user1:pass1,user2:pass2" \
  -e BIFROST_SOCKS5_PORT=1080 \
  -e BIFROST_INTERCEPT_INCLUDE="*.api.example.com" \
  adockero/bifrost:cli

# 只允许白名单客户端
docker run -d --name bifrost \
  --restart=always \
  -p 9900:9900 -v bifrost-data:/data \
  -e BIFROST_ACCESS_MODE=whitelist \
  -e BIFROST_WHITELIST="192.168.1.0/24" \
  adockero/bifrost:cli

# 看日志 / 进容器用完整 CLI
docker logs -f bifrost
docker exec -it bifrost bifrost --version
docker exec -it bifrost bifrost status
docker exec -it bifrost sh
```

入口脚本约定：容器首个参数是 `start`（默认 `CMD`）时走容器化启动；传其它命令则原样执行，例如 `docker run --rm adockero/bifrost:cli bifrost --help`。

### 安全提示

- 默认 `BIFROST_ALLOW_LAN=true`，只放行**私有网段**（`interactive` 模式下 127/8、10/8、172.16/12、192.168/16 等），不是允许公网访问
- 暴露到公网前必须：设 `-e BIFROST_PROXY_USER`（代理认证）+ `-e BIFROST_ACCESS_MODE=whitelist`（或 `local_only`）+ 设 `BIFROST_ADMIN_PASSWORD`
- 不要把 `BIFROST_ACCESS_MODE=allow_all` 直接开到公网：等于开一个无认证的开放代理，会被滥用
- 管理端密码请用强密码；`/data` 里有 CA 私钥和完整流量记录，数据卷不要外泄

### 数据持久化与升级

- 升级 = 拉新镜像后重建容器，`/data` 里规则、证书、流量记录都保留：
  ```bash
  docker pull adockero/bifrost:cli
  docker rm -f bifrost
  docker run -d --name bifrost --restart=always \
    -p 9900:9900 -v bifrost-data:/data \
    -e BIFROST_ADMIN_PASSWORD=Bifrost123 \
    adockero/bifrost:cli
  ```
- CA 首次生成后长期沿用，客户端已信任的证书不用重装；删了 `/data` 里的证书才会重新生成
- 容器内请勿使用 `bifrost upgrade` 自升级（升级后重建容器即丢失），版本由镜像 tag / `BIFROST_VERSION` 决定

### 构建参数

镜像由 [.github/workflows/bifrost.yml](../.github/workflows/bifrost.yml) 用 buildx 构建并推送 `cli` / `latest` 两个 tag。

| 构建参数 | 默认值 | 说明 |
| --- | --- | --- |
| `BIFROST_VERSION` | `v0.0.206` | 固定的上游 release 版本 |
| `BIFROST_ASSET_MIRROR` | 空 | GitHub 下载加速前缀，如 `https://ghfast.top`；拼法是 `${mirror%/}/<完整 github URL>`，留空直连 |

手动构建示例（境内网络慢时走镜像前缀）：

```bash
docker build \
  --build-arg BIFROST_VERSION=v0.0.206 \
  --build-arg BIFROST_ASSET_MIRROR=https://ghfast.top \
  -t adockero/bifrost:cli ./bifrost
```

构建期会按 `TARGETARCH` 选择 `x86_64` / `aarch64` 的 linux-musl 静态二进制，下载后按上游 `bifrost-v<版本>-checksums.txt` 做 sha256 校验，其他架构直接报错退出。

## 相关链接

- [Bifrost GitHub](https://github.com/bifrost-proxy/bifrost)
- [安装与启动文档](https://github.com/bifrost-proxy/bifrost/blob/main/docs/getting-started.md)
- [CLI 命令文档](https://github.com/bifrost-proxy/bifrost/blob/main/docs/cli.md)
