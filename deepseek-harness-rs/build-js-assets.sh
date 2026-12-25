#!/usr/bin/env bash
# ============================================================
# build-js-assets.sh —— JS 资产构建链共享脚本（Dockerfile.assets 与
# 主 Dockerfile 的 js 阶段复用同一条链，改一处两个 Dockerfile 同时生效）
#
# 用法: build-js-assets.sh <js仓根目录>
#
# 为什么必须构建（2026-12-24 起）：
#   js 资产仓 08060a0 停止跟踪构建产物——dist/web（当时是 web/dist）与侧栏
#   vendor 5 文件（lib/editor|markdown|mermaid|docx|pdf.js）均不入库，克隆后
#   没有现成产物。
#
# 构建模型（js 仓 cd29245「vendor deepseek-harness 源码并由其构建前端，产物
# 统一收进 dist/」起，2026-12-25 同步）：
#   官方 deepseek-harness 前端依赖包的源码已随 js 仓入库到
#   vendor/deepseek-harness/（packages/client/* + vendor/* 内核包 +
#   prebuilt/plugins/ 预编译基线插件），web/vite.config.ts 的别名直接指向
#   该目录。因此不再需要浅克隆上游 monorepo 借 workspace 构建，也不再需要
#   dockerfiles 仓的 runtime-plugins-base 基底目录（基线插件改由
#   vendor/deepseek-harness/prebuilt/plugins 提供）——整个构建链在 js 仓
#   检出目录内用 npm 独立完成，产物统一落在 js 仓 dist/web/。
#
# 链路（顺序敏感，rev 重算必须在最后一个改文件的动作之后）：
#   1. npm ci（根 package.json 启用了 workspaces: ["web"]，一条命令装齐
#      前端 vite/react/shiki 等依赖；CYPRESS_INSTALL_BINARY=0 跳过根
#      devDependencies 里 cypress 的浏览器二进制下载）
#   2. npm run build（= npm run build --workspace web → web/scripts/build.mjs）：
#        [1/4] vite build：用 vendor/deepseek-harness 官方包源码编译前端壳 → dist/web
#        [2/4] 铺预编译基线插件：vendor/deepseek-harness/prebuilt/plugins/* → dist/web/plugins
#        [3/4] build-runtime-plugins：web/src/runtime-plugins/*.js 覆盖进
#              dist/web/plugins、合并 src/runtime-plugin-manifest.json additions、重算 rev
#        [4/4] patch_optional_plugin_boot.py：可选插件启动适配器注入
#              assets/index-*.js（脚本自带压缩产物契约断言）
#   3. 侧栏 vendor 链：plugins/dsh-sidebar-workbench-suite/vendor-src 内
#      npm ci（锁文件入库）→ python3 tools/build_sidebar_assets.py（esbuild
#      按锁定依赖树打包 5 个侧栏 lib/*.js + dist/web/plugins/docx-preview-runtime.js
#      + THIRD_PARTY_NOTICES）
#   4. 最终重算 manifest 各 entry.rev（sha256 前 16 位，与 js 仓
#      stage_js_bundle.py 同算法）——第 3 步重新生成了 docx-preview-runtime.js，
#      第 2 步 [3/4] 算的 rev 已过期，统一按最终内容重算
#   5. JS_ROOT 必需项断言（dist/web/index.html、manifest.json、
#      optional-plugin-boot 一致性、index-*.js 唯一且含启动入口标记、
#      manifest 逐 entry 存在且 rev 一致、runtime-js 4 件、每个插件
#      package.json + lib/client.js），残缺产物不得进镜像
# ============================================================
set -euo pipefail

JS_DIR="${1:?用法: build-js-assets.sh <js仓根目录>}"

echo "[js-build] 1/5 npm ci（root workspaces，含 web 前端依赖；跳过 cypress 二进制下载）"
cd "${JS_DIR}"
export CYPRESS_INSTALL_BINARY=0
npm ci --no-audit --no-fund

echo "[js-build] 2/5 npm run build（vite build → prebuilt 基线插件 → runtime-plugins 覆盖 → optional-plugin-boot 补丁）"
npm run build

echo "[js-build] 3/5 侧栏 vendor 链：vendor-src npm ci + build_sidebar_assets.py"
cd "${JS_DIR}/plugins/dsh-sidebar-workbench-suite/vendor-src"
npm ci --no-audit --no-fund --ignore-scripts
cd "${JS_DIR}"
python3 tools/build_sidebar_assets.py \
    --node-modules plugins/dsh-sidebar-workbench-suite/vendor-src/node_modules

echo "[js-build] 4/5 最终重算 manifest 各 entry.rev（rev=sha256 前 16 位）"
python3 - "${JS_DIR}" <<'PYEOF'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
manifest_path = root / "dist/web/plugins/manifest.json"
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
for entry in manifest.get("entries", []):
    rel = entry["url"].lstrip("/")
    target = root / "dist/web" / rel
    if not target.is_file():
        raise SystemExit(f"manifest bundle is missing: {entry['url']}")
    entry["rev"] = hashlib.sha256(target.read_bytes()).hexdigest()[:16]
manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
print(f"manifest.rev 重算完成（{len(manifest.get('entries', []))} entries）")
PYEOF

echo "[js-build] 5/5 JS_ROOT 必需项断言"
cd "${JS_DIR}"
test -f dist/web/index.html
test -f dist/web/plugins/manifest.json
test -f dist/web/assets/optional-plugin-boot.js
cmp dist/web/assets/optional-plugin-boot.js web/src/optional-plugin-boot.js
shopt -s nullglob
shells=(dist/web/assets/index-*.js)
shopt -u nullglob
if [ ${#shells[@]} -ne 1 ]; then
    echo "断言失败：dist/web/assets/index-*.js 应恰好一个（实际 ${#shells[@]}）" >&2
    exit 1
fi
grep -q "__dshBootPluginEntries" "${shells[0]}"
test -f dist/web/plugins/docx-preview-runtime.js
for f in editor markdown mermaid docx pdf; do
    test -f "plugins/dsh-sidebar-workbench-suite/lib/${f}.js"
done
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
manifest = json.loads((root / "dist/web/plugins/manifest.json").read_text(encoding="utf-8"))
for entry in manifest.get("entries", []):
    bundle = root / "dist/web" / entry["url"].lstrip("/")
    actual = hashlib.sha256(bundle.read_bytes()).hexdigest()[:16]
    if entry.get("rev") != actual:
        raise SystemExit(f"manifest revision is stale for {entry['url']}: {entry.get('rev')} != {actual}")
print(f"manifest 一致性校验通过（{len(manifest.get('entries', []))} entries）")
PYEOF
echo "[js-build] 完成：dist/web + plugins（${found} 个内置插件包）+ runtime-js 就绪"