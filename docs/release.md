# 双仓库自动合包发布与维护指南

从 `v3.0.4` 起，`Antigravity Splash` 采用**双仓库解耦 + 单一发布入口自动合包**架构：

- **插件主仓库（`lingpengbao-cell/Antigravity-splash`）**：维护启动器、MCP 服务、管理面板、校验/打包脚本及 GitHub Releases；Git 中仅保留 `pulse-dots`（兜底内置动画）与 `_template`（开发模板）。
- **动画资源仓库（`lingpengbao-cell/Antigravity-splash-anime`，Private）**：维护 `gemini-hello`、`antigravity`、`eva-title-card` 等官方外部动画包。

动画源与兼容版本配置集中维护在 [`tools/animations-source.json`](../tools/animations-source.json)。

---

## 1. GitHub Secret 配置（私有动画仓库必需）

### 1.1 插件主仓库配置 `ANIMATIONS_REPO_TOKEN`（必需）
1. 打开 GitHub **Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token**。
2. **Repository access**：仅选择 `lingpengbao-cell/Antigravity-splash-anime`。
3. **Repository permissions**：`Contents` 设为 **Read-only**。
4. 进入插件主仓库 `lingpengbao-cell/Antigravity-splash` → **Settings → Secrets and variables → Actions → New repository secret**：
   - Name：`ANIMATIONS_REPO_TOKEN`
   - Secret：粘贴上一步生成的 Token。

### 1.2 动画仓库配置 `PLUGIN_REPO_DISPATCH_TOKEN`（启用跨仓库联动时需要）
1. 生成 Fine-grained PAT，**Repository access** 选择 `lingpengbao-cell/Antigravity-splash`，**Repository permissions** 将 `Contents` 设为 **Read and write**。
2. 进入动画仓库 `lingpengbao-cell/Antigravity-splash-anime` → **Settings → Secrets and variables → Actions → New repository secret**：
   - Name：`PLUGIN_REPO_DISPATCH_TOKEN`
   - Secret：粘贴 Token。

---

## 2. 本地开发联调与校验

插件主仓库的 `.gitignore` 已自动忽略除 `pulse-dots/` 与 `_template/` 外的外部动画目录及 `bundle-manifest.json`，同步后 `git status` 保持干净。

### macOS / Linux
```bash
# 自动探测相邻动画仓库（兼容 ../antigravity_splash_anime 与 ../antgravity_splash_anime）并校验合包
./tools/sync-animations.sh

# 指定本地动画仓库路径
./tools/sync-animations.sh --source ../antgravity_splash_anime

# 强制从 GitHub 远程拉取指定分支/标签（私有仓库需导出 ANIMATIONS_REPO_TOKEN）
ANIMATIONS_REPO_TOKEN=github_pat_xxx ./tools/sync-animations.sh --remote --ref main

# 仅执行校验门禁，不拷贝文件
./tools/sync-animations.sh --validate-only

# 清理外部同步动画，恢复纯源码状态（仅保留 pulse-dots 与 _template）
./tools/sync-animations.sh --clean
```

### Windows (PowerShell)
```powershell
# 自动探测相邻动画仓库并校验合包
.\tools\sync-animations.ps1

# 指定路径或清理
.\tools\sync-animations.ps1 -Source ..\antgravity_splash_anime
.\tools\sync-animations.ps1 -Clean
```

---

## 3. 自动化发版流程

### 方式 A：推送正式版本 Tag（主流程）
更新 `VERSION`、`plugin/plugin.json`、`CHANGELOG.md` 等并合并至 `main` 后：
```bash
git tag v3.1.0
git push origin v3.1.0
```
GitHub Actions 会自动：
1. 拉取 `tools/animations-source.json` 锁定的 40 位动画 Commit SHA并运行 `tools/validate-animations.py` 校验门禁；
2. 生成 `bundle-manifest.json` 与内置动画清单表格；
3. 并行构建 macOS Universal 与 Windows 发行包；
4. 生成 `SHA256SUMS.txt` 并发布正式 GitHub Release（Release Notes 自动附带内置动画清单与动画仓库 Commit 链接）。

### 方式 B：手动触发补发 / 仅动画更新发版（`workflow_dispatch`）
1. 打开插件主仓库 **Actions → Build & Release → Run workflow**。
2. 可选填写：
   - `animations_ref`：指定 40 位动画 Commit SHA，留空使用仓库锁定值。
   - `release_tag`：填写版本号（如 `v3.1.0`）即发布 Release；留空则仅构建并上传测试 Artifact。
   - `prerelease`：勾选则标记为 Pre-release。

### 方式 C：动画仓库推送 `anim-v*` 标签联动生成 Draft Release
在动画仓库完成更新并打标推送：
```bash
git tag anim-v1.1.0
git push origin anim-v1.1.0
```
动画仓库的 `notify-plugin.yml` 会向主仓库发送 `repository_dispatch`，自动构建一版 **Draft（草稿）Release**，确认无误后在 GitHub Releases 页面一键发布即可。

---

## 4. 校验门禁规则摘要

合包前 `tools/validate-animations.py` 会强制校验以下规则，任一失败即阻断发布：
- 每个动画包目录均含合法 `manifest.json`，目录名与 `id` 完全一致且满足 `^[a-z0-9][a-z0-9-]{1,40}$`；
- 必需字段完整（`schemaVersion`、`apiVersion`、`id`、`version`、`name`、`modes` 含 `"full"`、`timings`）；
- `entry` 与 `thumbnail` 路径安全、存在且非空；
- 所有动画包（含内置 `pulse-dots`）无重复 `id`；
- `schemaVersion`、`apiVersion` 在支持范围内，且 `minRuntime <= 当前插件 VERSION`；
- 单包体积超过 5MB 输出警告，超过 20MB 阻断合包。
