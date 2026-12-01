# Mihomo Persistent Pin Builder

这个仓库自动跟随 [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo) 的最新稳定 Release，把 [MetaCubeX/mihomo PR #2627](https://github.com/MetaCubeX/mihomo/pull/2627) 的完整四个源码提交及专用回归测试应用到上游纯净源码，然后按上游完整矩阵构建并发布全部发行文件：

https://github.com/lovitus/mihomo

早期手工合并分支（`persistent-pin-option-*merge`）与自定义 `tsnet`/`tailscale` 组网分支（`pin-*-tailscale`）已停止维护并原位封存，详见 [ARCHIVE.md](ARCHIVE.md)。当前构建器不再删改上游自带的 `type: tailscale` 出站或 `ts://` DNS，保持除 `persistent-pin` 以外的 100% 上游行为。

## 补丁边界

只按固定顺序应用以下五个补丁（基于上游 `v1.19.34` / `0455d0d28c4526937380505153e65a843d8612e8` 导出）：

1. `ca3a4ac8`（`0001-fix-outboundgroup-avoid-selecting-timeout-nodes-when.patch`）— 避免在仍有可用节点时选择测速超时节点
2. `c4359c7f`（`0002-feat-group-add-optional-persistent-pin-mode-for-url-.patch`）— 为 `url-test` 和 `fallback` 增加可选 `persistent-pin`
3. `67a90dd2`（`0003-feat-group-add-auto-unfix-threshold-for-persistent-p.patch`）— 增加 `persistent-pin` 连续失败自动解除阈值
4. `6b84cc05`（`0004-chore-group-enrich-persistent-pin-counter-logs.patch`）— 补充 `persistent-pin` 计数器日志
5. `1e6b8e0c` 测试移植（`0005-test-group-add-persistent-pin-regression-tests.patch`）— 补充 `adapter/outboundgroup`（18 项）与 `hub/route`（2 项）共 20 项回归单元测试

不再单独应用 PR #2615，因为 #2627 的第一个提交已经包含同一修复。五个补丁严格只改动经过审核的 9 个文件（6 个运行时 Go 文件、1 个配置示例 `docs/config.yaml`、2 个测试文件），不删除任何上游文件，也不修改内置 `POST /upgrade` 更新源常量（请通过本仓库 Releases 或外部包管理器升级）。补丁适用性、上游矩阵契约和完整测试由每次工作流强制检查，不能仅凭 `git am` 成功就认为功能通过验证。

可在 `url-test` 或 `fallback` 代理组中使用：

```yaml
persistent-pin: true
pin-unhealthy-log-interval: 10
persistent-pin-auto-unfix-threshold: 10
```

## 自动化流程

工作流每天定时检查一次 `MetaCubeX/mihomo` 最新稳定 Release，也支持手动运行（`workflow_dispatch`）。它会：

1. 解析上游最新稳定版 tag（`vX.Y.Z`），浅克隆该 tag 的精确源码，并补齐 `0455d0d28c4526937380505153e65a843d8612e8` 基线对象以保证未来跨版本 `git am --3way` 三路合并可用。
2. 按顺序应用 `0001..0005` 五个补丁。
3. 运行 Python 契约单测与 `scripts/verify-source.sh`，验证提交标题、精确 9 个改动文件、零删除文件、`gofmt` 格式、关键符号，以及上游 `.github/workflows/build.yml` 的 90 项构建矩阵与工具链版本契约。
4. 并行执行独立 `test` 任务（`./adapter/outboundgroup ./hub/route` 的 `go vet` 与 `-race` 竞态测试，以及全量 `go test ./...` 和 `go test -tags "with_gvisor" ./...`）与 **16 个均衡构建分片**（覆盖上游全部 90 个目标，含 Go 1.23 / Go 1.20 兼容性测试，以及在 GitHub-hosted Linux runner 上真实安装 `.deb`/`.rpm` 并验证 `/usr/bin/mihomo -v` 与 `/usr/bin/mihomo -t` 配置解析行为）。
5. 通过 `scripts/validate-release-assets.sh` 校验上游契约要求的全部 **127 个构建产物**完整、非空、非符号链接且无任何额外文件。
6. 生成 `checksums.txt`（126 条，兼容上游及历史校验格式）、`mihomo-<version>-patched-source.tar.gz`、`SOURCE_PROVENANCE.json` 和 `SHA256SUMS`（130 条），连同 127 个上游同款产物共 **131 个 Release 发行文件**，在 `main` 分支且全部前置任务成功后发布同版号正式 Release。

如果未来上游改动导致补丁冲突、移除 `amd64-compatible` 等矩阵项、升级工具链或任一测试/构建分片失败，工作流会立即失败阻断，不会发布残缺 Release，而是在 `main` 正式运行中创建或更新唯一的自动化故障 Issue（`[automation] mihomo persistent-pin build failed`），并在后续恢复发布后自动关闭。

## 完整构建矩阵与产物契约

全部任务均运行在 GitHub-hosted `ubuntu-24.04` runner 上，100% 复刻上游 `v1.19.34` 的 90 个构建目标（统一启用 `-tags "with_gvisor"`）：

| 平台 / 类别 | 目标数 | 工具链与构建方式 | 产出格式 |
|---|---:|---|---|
| Linux（常规及多架构） | 21 | `MetaCubeX/go` 1.26（含 `amd64` v1/v2/v3/compatible、`386`、`arm64`、`armv5/6/7`、`mips*`、`loong64-abi2`、`riscv64`、`s390x`、`ppc64le`） | 21 `.gz` + 13 `.deb` + 13 `.rpm` + 6 `.pkg.tar.zst` + `toolchain.tar.gz` + `vendor.tar.gz` + `version.txt` |
| Linux（`loong64-abi1`） | 1 | `MetaCubeX/loongarch64-golang` 1.26.0 | 1 `.gz` + 1 `.deb` + 1 `.rpm` |
| macOS（Darwin） | 6 | `MetaCubeX/go` 1.26（`amd64` v1/v2/v3/compatible、`arm64`） | 6 `.gz` |
| Windows | 7 | `MetaCubeX/go` 1.26（`386`、`amd64` v1/v2/v3/compatible、`arm64`） | 7 `.zip` |
| FreeBSD | 7 | `MetaCubeX/go` 1.26（`386`、`amd64` v1/v2/v3/compatible、`arm64`） | 7 `.gz` |
| Android（CGO） | 4 | `MetaCubeX/go` 1.26 + Android NDK `r29-beta1`（`386`、`amd64`、`armv7`、`arm64-v8`） | 4 `.gz` |
| 旧系统兼容矩阵（Go 1.20–1.25） | 44 | `MetaCubeX/go` 1.25 (4) / 1.24 (8) / 1.23 (8, 含测试) / 1.22 (8) / 1.21 (4) / 1.20 (12, 含测试)，覆盖 Darwin/Windows/Linux legacy 变体 | 20 `.gz` + 24 `.zip` |

- **127 个上游同款产物**：59 个 `.gz`、31 个 `.zip`、14 个 `.deb`、14 个 `.rpm`、6 个 `.pkg.tar.zst`（共 124 个 `mihomo-<os>-<output>-<tag>.*` 文件），外加 `toolchain.tar.gz`、`vendor.tar.gz` 和 `version.txt`。
- **4 个构建溯源与校验文件**：`checksums.txt`（126 条）、`mihomo-<version>-patched-source.tar.gz`、`SOURCE_PROVENANCE.json`、`SHA256SUMS`（130 条），合计 **131 个正式 Release 资产**。
- 上游在 `v1.19.34` 的 4 个 `amd64-compatible` 条目旁已标注下版本可能移除；一旦上游变更，`scripts/verify-source.sh` 会自动阻断提醒同步审核矩阵。
- 纯 Go / CLI 与 Linux 包构建无需额外签名私钥或仓库 Secrets，仅使用最小权限的 `GITHUB_TOKEN`。

## 维护说明与 Fork 仓库注意事项

- **候选验证模式（`validation_only=true`）**：手动运行工作流传入 `validation_only=true`，或向 `codex/**` 候选分支推送代码时，工作流会强制启用 `validation_only`：完整执行补丁校验、Go 测试、16 个构建分片、Linux DEB/RPM 真实安装验证及 127/131 产物校验，并上传 `validated-release-candidate` artifact（请求保留 14 天，实际期限以 GitHub 元数据为准），但绝不创建/修改 Release，也不创建/关闭故障 Issue。正式发布仅限 `main` 分支。
- **一次性红→绿核对（`regression_base`）**：在候选验证中可传入旧版基线完整 40 位 commit SHA（或由 `codex/**` 候选分支自动执行 `scripts/verify-red-green.sh`），在同一 hosted 运行中先验证旧基线被门禁拒绝、以及在保持正常编译前提下关闭 `persistent-pin` 关键逻辑会触发真实单测 `--- FAIL:`（RED），再验证完整补丁源码通过 `-race` 测试（GREEN），不增加日常定时发布的运行开销。
- **GitHub Fork 仓库配置要求（`lovitus/mihomo` 为 Public Fork）**：
  1. **`has_issues=true`**：GitHub Fork 默认关闭 Issues（会导致自动化故障 Issue 接口返回 `HTTP 410`）。正式切换到 `main` 前必须执行 `gh api -X PATCH repos/lovitus/mihomo -f has_issues=true` 开启本仓库 Issues。
  2. **定时任务 60 天休眠规则**：`schedule` 仅在默认分支（`main`）生效；且公共 Fork 若连续 **60 天没有新 commit 推送**，GitHub 会自动暂停定时工作流（仅发布 Release 不会刷新 commit 活跃度）。若超过 60 天未更新构建器代码，请检查工作流状态（`gh workflow enable sync-build-release.yml`）或手动触发一次 `workflow_dispatch`。
  3. **同名版本 Tag 拉取提示**：正式 Release 使用与上游一致的 `vX.Y.Z` tag（指向本仓库 `main` 构建器 commit，便于下游客户端按标准路径读取 `version.txt` 与对应资产）。若本地开发环境同时配置了 `origin`（`MetaCubeX/mihomo`）与 `fork`（`lovitus/mihomo`）双远端，拉取 `fork` 时请使用 `git fetch --no-tags fork`，避免构建器 Release tag 与上游源码 tag 在本地冲突。

本地严禁直接执行 `go build`、`go test` 或构建门禁测试；`scripts/validate-release-assets.sh DIST_DIR v1.19.34` 与 `python3 -m unittest discover -s tests -v` 均只在 GitHub Actions workflow 中执行。Linux 包安装检查验证的是 DEB/RPM 安装布局与二进制配置加载契约，不代替真实网络代理业务验收。

`v1.19.34` 候选重构批次已通过 [完整 hosted 验证](https://github.com/lovitus/mihomo/actions/runs/46644964326)，验证源码为 `7c40fbea44c09184639dcd46c9833b0d7c082713`，`validated-release-candidate` artifact（`15487408503`）ZIP SHA-256 为 `9fd2d7484223475bfc8eeb66fcbe85ae932252a1929fc28ad38c2c7013e26463`；之后仅回填文档记录。具体批次进度、红→绿证据与验收边界见 [当前任务记录](task-cursor.md)；历史分支与旧版 Release 封存清单见 [ARCHIVE.md](ARCHIVE.md)。

补丁有意保持为独立 `git format-patch` 序列，而不再手工维护完整 `mihomo` 源码合并分支。这样每次构建都能在 `SOURCE_PROVENANCE.json` 中清楚记录上游 tag、上游源码 commit、构建器 commit、5 个补丁 SHA-256 与最终 patched-source commit。若未来上游合并 PR #2627 或相关代码重构产生冲突，应审核并刷新补丁序列，不能静默跳过其中任何一项。

## License

Builder 脚本、测试和补丁按 [GPL-3.0](LICENSE) 发布；`mihomo` 源码及编译产物继续遵守其上游许可证。
