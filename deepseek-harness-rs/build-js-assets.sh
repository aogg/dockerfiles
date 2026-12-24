#!/usr/bin/env bash
# ============================================================
# build-js-assets.sh —— JS 资产构建链共享脚本（Dockerfile.assets 与
# 主 Dockerfile 的 js 阶段复用同一条链，改一处两个 Dockerfile 同时生效）
#
# 用法: build-js-assets.sh <js仓根目录> <上游repo> <上游ref> <js仓URL> <基底历史ref>
#
# 为什么必须构建（2026-12-24 起）：
#   js 资产仓 08060a0 停止跟踪构建产物——web/dist 与侧栏 vendor 5 文件
#   （lib/editor|markdown|mermaid|docx|pdf.js）均不入库，克隆后没有现成产物。
#   fork web/ 的依赖全部是 workspace:^（官方 monorepo 的 workspace 包），
#   独立检出无法安装依赖（js 仓 docs/installation.md 口径：vite build 需在
#   「带 workspace 源码的上游前端工程」执行），所以把 js 仓 web/ 放进上游
#   monorepo 里借 workspace 解析构建（vite alias 的 ../../packages/ 路径
#   正好指回 monorepo），再把 dist 移回 js 仓。
#
# dist/plugins 的 manifest.json 基底与 13 个上游侧 js 从哪来（重要）：
#   官方 master 的 vite 产物没有 dist/plugins（官方 npm 包与 apps/web/public
#   均已核对无 plugins；vite 注释明说插件「经 client module system 运行期到达」），
#   而 build:runtime-plugins 要求 dist/plugins/manifest.json 预先存在，其中 13 个
#   上游侧 js（typert-registry / api-remotes / ui-theme 等）fork 源码里没有。
#   这份资产是 fork 作者长期入库维护的——08060a0 才从 js 仓移出，但 git 历史
#   里仍然可达（提交 990ac8d715492b935bd705359d85da8e3acc4030，即上一次入库）。
#   所以镜像构建期按 ARGS_DSH_JS_BASE_REF 从 js 仓历史 clone 提取它做基底，
#   随后 fork 35 个插件源从 src 复制覆盖同名文件；js 仓将来再入库 dist 时，
#   更新两个 Dockerfile 里 ARGS_DSH_JS_BASE_REF 的默认值即可，无静态资产。
#
# 链路（顺序敏感，rev 重算必须在最后一个改文件的动作之后）：
#   1. 浅克隆上游 monorepo（deepseek-ai/deepseek-harness，默认 master）
#   2. 用 js 仓 web/ 替换上游 apps/web（fork 前端源码生效，同名 workspace 包唯一）
#   3. pnpm filtered install（只装前端包及其 workspace 依赖链；CI 下 pnpm 默认
#      frozen-lockfile，fork package.json 与上游 lock 有差异，显式关闭；
#      PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 跳过浏览器下载）
#   4. vite build 产出 apps/web/dist → 移回 js 仓 web/dist
#   5. 从 js 仓历史提交浅提取 dist/plugins 基底（manifest.json + 53 个 js）
#   6. vendor 链：vendor-src 内 npm ci（锁文件入库）→
#      python3 tools/build_sidebar_assets.py（esbuild 按 vendor-lock 打包 5 个
#      侧栏 lib/*.js + web/dist/plugins/docx-preview-runtime.js + THIRD_PARTY_NOTICES）
#   7. npm run build:runtime-plugins：fork 35 个运行时插件源码覆盖进
#      dist/plugins、合并 src/runtime-plugin-manifest.json additions、重算 rev
#   8. python3 tools/patch_optional_plugin_boot.py（可选插件启动适配器注入
#      assets/index-*.js 并拷贝 optional-plugin-boot.js；脚本自带压缩产物契约
#      断言，上游漂移会在此报错——届时把上游 ref 钉到已验证的 commit SHA）
#   9. python3 tools/patch_web_bundle.py（ui-conversation 统计样式与任务 dock 补丁，幂等）
#  10. 最终重算 manifest 各 entry.rev（sha256 前 16 位，与 stage_js_bundle.js
#      同算法）——保证 rev 与最终文件内容一致，前端缓存键不漂移
#  11. JS_ROOT 必需项断言（镜像构建期前移 Host 的 validate_root 校验与
#      stage_js_bundle 的 manifest 一致性校验，残缺产物不得进镜像）
# ============================================================
set -euo pipefail

JS_DIR="${1:?用法: build-js-assets.sh <js仓根目录> <上游repo> <上游ref> <js仓URL> <基底历史ref>}"
UP_REPO="${2:?缺少上游 repo}"
UP_REF="${3:?缺少上游 ref}"
JS_REPO="${4:?缺少 js 仓 URL}"
BASE_REF="${5:?缺少基底历史 ref}"

WORK="$(mktemp -d /tmp/dsh-js-build.XXXXXX)"
trap 'rm -rf "${WORK}"' EXIT

echo "[js-build] 1/11 浅克隆上游 monorepo：${UP_REPO} @ ${UP_REF}"
git config --global http.version HTTP/1.1
git init "${WORK}/upstream"
git -C "${WORK}/upstream" remote add origin "${UP_REPO}"
ok=0
for i in 1 2 3 4 5 6; do
    if GIT_TERMINAL_PROMPT=0 git -C "${WORK}/upstream" fetch --depth 1 origin "${UP_REF}"; then ok=1; break; fi
    echo "fetch 上游第 ${i} 次失败，10 秒后重试"
    sleep 10
done
[ "${ok}" = 1 ]
git -C "${WORK}/upstream" checkout --detach FETCH_HEAD
UP_SHA="$(git -C "${WORK}/upstream" rev-parse HEAD)"
echo "[js-build] 上游 checkout：${UP_SHA}"

echo "[js-build] 2/11 用 js 仓 web/ 替换上游 apps/web"
[ -d "${JS_DIR}/web" ]
rm -rf "${WORK}/upstream/apps/web"
cp -a "${JS_DIR}/web" "${WORK}/upstream/apps/web"

echo "[js-build] 3/11 pnpm filtered install（只装前端包及其 workspace 依赖链）"
corepack enable
# 上游根 package.json 的 packageManager 当前钉 pnpm@11.28.5；corepack 会按该字段
# 自动启用同版本，这里显式 prepare 预下载、把版本漂移挡在 install 之前。
corepack prepare pnpm@11.28.5 --activate
# PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD：web 的 devDependencies 含 playwright，
# 其 postinstall 会下载整套浏览器（数百 MB），构建前端用不到，必须跳过。
export PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1
cd "${WORK}/upstream"
# --ignore-scripts：跳过根 postinstall（install-lefthook.mjs 在 filtered install 下
# 缺 lefthook 包会失败）与全部依赖构建脚本——vite alias 把 workspace 包解析到
# TS 源码直接编译，前端构建不依赖任何 install 脚本产物；esbuild/rollup 的平台
# 二进制走 optionalDependencies 分发，不依赖脚本。
pnpm install --filter "@deepseek-ai/dsh-web-frontend..." --no-frozen-lockfile --ignore-scripts

echo "[js-build] 4/11 vite build（fork 前端源码，产 web/dist）"
pnpm --filter "@deepseek-ai/dsh-web-frontend" run build
rm -rf "${JS_DIR}/web/dist"
cp -a "${WORK}/upstream/apps/web/dist" "${JS_DIR}/web/dist"

echo "[js-build] 5/11 从 js 仓历史提取 dist/plugins 基底（${BASE_REF}）"
# 浅 fetch 历史提交（GitHub 支持按可达 SHA 拉取），archive 出当年的
# web/dist/plugins 整目录——manifest.json 47 条 entry + 13 个上游侧 js 都在里面
BASE_WORK="${WORK}/base"
git init "${BASE_WORK}" >/dev/null
git -C "${BASE_WORK}" remote add origin "${JS_REPO}"
ok=0
for i in 1 2 3 4 5 6; do
    if GIT_TERMINAL_PROMPT=0 git -C "${BASE_WORK}" fetch --depth 1 origin "${BASE_REF}"; then ok=1; break; fi
    echo "fetch 基底历史第 ${i} 次失败，10 秒后重试"
    sleep 10
done
[ "${ok}" = 1 ]
mkdir -p "${JS_DIR}/web/dist/plugins"
git -C "${BASE_WORK}" archive FETCH_HEAD web/dist/plugins | tar -x -C "${BASE_WORK}"
cp -a "${BASE_WORK}/web/dist/plugins/." "${JS_DIR}/web/dist/plugins/"
rm -rf "${BASE_WORK}"

echo "[js-build] 6/11 vendor 链：侧栏 5 个 lib + docx-preview-runtime"
cd "${JS_DIR}/plugins/dsh-sidebar-workbench-suite/vendor-src"
npm ci --no-audit --no-fund --ignore-scripts
cd "${JS_DIR}"
python3 tools/build_sidebar_assets.py \
    --node-modules plugins/dsh-sidebar-workbench-suite/vendor-src/node_modules

echo "[js-build] 7/11 同步 fork 35 个运行时插件源码 + 合并 additions + 重算 rev"
cd "${JS_DIR}"
npm run build:runtime-plugins

echo "[js-build] 8/11 patch：可选插件启动适配器（自带上游产物契约断言）"
python3 tools/patch_optional_plugin_boot.py

echo "[js-build] 9/11 patch：ui-conversation 统计样式与任务 dock（幂等）"
python3 tools/patch_web_bundle.py

echo "[js-build] 10/11 最终重算 manifest 各 entry.rev（rev=sha256 前 16 位）"
# patch 动过 ui-conversation.js、vendor 动过 docx-preview-runtime.js，
# build:runtime-plugins 时的 rev 已过期；统一按最终内容重算一遍，
# 算法与 js 仓 tools/stage_js_bundle.py 完全一致。
python3 - "${JS_DIR}" <<'PYEOF'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
manifest_path = root / "web/dist/plugins/manifest.json"
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
for entry in manifest.get("entries", []):
    rel = entry["url"].lstrip("/")
    target = root / "web/dist" / rel
    if not target.is_file():
        raise SystemExit(f"manifest bundle is missing: {entry['url']}")
    entry["rev"] = hashlib.sha256(target.read_bytes()).hexdigest()[:16]
manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
print(f"manifest.rev 重算完成（{len(manifest.get('entries', []))} entries）")
PYEOF

echo "[js-build] 11/11 JS_ROOT 必需项断言"
cd "${JS_DIR}"
test -f web/dist/index.html
test -f web/dist/plugins/manifest.json
test -f web/dist/assets/optional-plugin-boot.js
cmp web/dist/assets/optional-plugin-boot.js web/src/optional-plugin-boot.js
shopt -s nullglob
shells=(web/dist/assets/index-*.js)
shopt -u nullglob
if [ ${#shells[@]} -ne 1 ]; then
    echo "断言失败：assets/index-*.js 应恰好一个（实际 ${#shells[@]}）" >&2
    exit 1
fi
grep -q "__dshBootPluginEntries" "${shells[0]}"
test -f web/dist/plugins/docx-preview-runtime.js
for f in runner.cjs computer-js.cjs acorn.cjs browser-video.js; do
    test -f "runtime-js/${f}"
done
found=0
for pkg in plugins/*/; do
    [ -d "${pkg}" ] || continue
    test -f "${pkg}package.json"
    test -f "${pkg}lib/client.js"
    found=$((found + 1))
done
[ "${found}" -ge 1 ]
# manifest 一致性（前移 js 仓 stage_js_bundle.py 的校验）：每个 entry 的 bundle
# 存在且 rev 与实际内容一致——残缺/过期产物在这里直接失败，不进镜像
python3 - "${JS_DIR}" <<'PYEOF'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
manifest = json.loads((root / "web/dist/plugins/manifest.json").read_text(encoding="utf-8"))
for entry in manifest.get("entries", []):
    bundle = root / "web/dist" / entry["url"].lstrip("/")
    actual = hashlib.sha256(bundle.read_bytes()).hexdigest()[:16]
    if entry.get("rev") != actual:
        raise SystemExit(f"manifest revision is stale for {entry['url']}: {entry.get('rev')} != {actual}")
print(f"manifest 一致性校验通过（{len(manifest.get('entries', []))} entries）")
PYEOF
echo "[js-build] 完成：web/dist + plugins（${found} 个内置插件包）+ runtime-js 就绪，上游 ${UP_SHA}"
