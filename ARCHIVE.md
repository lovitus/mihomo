# 历史分支、Tag 与 Release 归档说明（ARCHIVE）

本文件记录 `lovitus/mihomo` 从“手工合并上游源码分支 + 自定义 `tsnet`（Tailscale）分支”迁移为“纯上游自动打补丁构建器（`main`）”时的完整存量盘点、受保护引用清单与切换核对步骤。

## 1. 维护策略变更声明

1. **停止手工源码合并维护**：不再按版本创建或手工合并 `persistent-pin-option-{VER}merge` 源码分支；所有新版本均由 `main` 分支的自动化构建器基于上游 [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo) 稳定版 tag 自动应用 `patches/0001..0005.patch` 构建并发布。
2. **冻结并归档自定义 `tsnet` / `tailscale` 分支**：本仓库早期维护的 `component/tsnet`（基于官方 `tailscale.com` 的内置 SOCKS5 mesh 组网扩展，对应 `pin-*-tailscale` 分支及 `*-tsnet` 系列 Release，最后版本为 `v2026.06.02-persistent-pin.33-tsnet`）自即日起**永久冻结归档，不再跟进上游更新或功能维护**。
3. **恢复上游原生 `type: tailscale` 出站**：旧手工合并分支 `persistent-pin-option-1.19.26merge` 曾为兼容 `pin-1.19.26merge-tailscale` 的 Go 依赖而删去了上游自带的 `adapter/outbound/tailscale*.go` 与 `dns/tailscale.go`（提交 `b8fca54f`、`39e77903`）。迁移到自动补丁构建器后，上游自带的 `type: tailscale` 出站代理与 `ts://` DNS 保持 100% 原样保留。
4. **早期实验策略与遗留工作流归档**：
   - `codex/special-pin-release`（提交 `3c94485f`，无开关强制锁定手动选择节点且测速永不解除）已于 2026-03-13 被显式配置项 `persistent-pin: true` + `persistent-pin-auto-unfix-threshold`（即上游 PR #2627 方案）正式取代。
   - 从上游 fork 继承的 `.github/workflows/trigger-cmfa-update.yml`（尝试使用未配置的 `MAINTAINER_APPID` 向上游 `MetaCubeX/ClashMetaForAndroid` 发送事件）已在 `main` 构建器中移除。

---

## 2. 远端全量 15 个分支盘点与保护级别

以下为 `lovitus/mihomo` 现存全部 15 个远端分支的精确状态。其中 **7 个受保护分支**承载上游未合并 PR 或外部仓库构建依赖，**严禁删除或强制覆盖（force-push）**：

| 分支名称 | 当前 Commit SHA | 最后提交日期 | 历史用途 / 基线 | 保护状态与处置策略 |
|---|---|---|---|---|
| `codex/persistent-pin-upstream-pr` | `6b84cc05621547293f28bc751b518f763dc6a2da` | 2026-03-17 | `persistent-pin` 四提交干净序列（基于 `dd4eb63c`） | **受保护（严禁删除/覆盖）**：承载上游打开中的 [MetaCubeX/mihomo#2627](https://github.com/MetaCubeX/mihomo/pull/2627) |
| `codex/revive-timeout-selection` | `7498386e3e2172f9b3bd353b6e582770248992ce` | 2026-03-13 | 测速超时节点规避单提交（基于 `0317d9f7`） | **受保护（严禁删除/覆盖）**：承载上游打开中的 [MetaCubeX/mihomo#2615](https://github.com/MetaCubeX/mihomo/pull/2615) |
| `pin-1.19.26merge-tailscale` | `0a87b94845ef908c15f8495871e4cd8e33116328` | 2026-06-02 | 基于 `v1.19.26` 的 `persistent-pin` + `tsnet` 最终归档分支（对应 `.33-tsnet`） | **受保护（原位冻结，严禁删除）**：下游仓库 `lovitus/nginx-togo` 的 CI 与 `scripts/build-tsnet-proxy.sh` 依赖该分支 `ls-remote` 及克隆构建 `libtsnet_exec.so` |
| `codex/persistent-pin-option` | `a0611406bfb4760f3b64d12b3d94a8f8b8fe36b6` | 2026-03-13 | 初代 `persistent-pin` 功能与 tag 发布分支（对应 `.1`–`.3`） | **受保护（原位冻结，严禁删除）**：`lovitus/ClashMetaForAndroid` 子模块/更新脚本引用，且作为初代 `persistent-pin` 历史分支保留 |
| `persistent-pin-option-1.19.24merge` | `78defbdbd9ce993335fde9acf45d8d2647041e68` | 2026-04-20 | 手工移植 `v1.19.24` 分支（含 20 项回归测试，对应 `.4`–`.5`） | **受保护（原位冻结，严禁删除）**：`lovitus/ClashMetaForAndroid` 自定义构建工作流对该分支执行 fail-closed `git ls-remote` 校验 |
| `pin-1.19.24merge-tailscale` | `57b5ee5883c823e67fe50be37963ebfad61ff6af` | 2026-05-29 | 基于 `v1.19.24` 的 `tsnet` 分支（对应 `.6-tsnet`–`.31-tsnet`，内部 PR #1） | **受保护（原位冻结，严禁删除）**：`lovitus/ClashMetaForAndroid` 自定义构建工作流对该分支执行 fail-closed `git ls-remote` 校验 |
| `persistent-pin-option-1.19.26merge` | `3f1ada3fb813ef99e76f8d0594b1fd5f977e3b8c` | 2026-06-02 | 最后一代手工合并 `v1.19.26` 分支（对应 `v2026.06.02-persistent-pin.6`） | **受保护（原位冻结保留）**：按项目决策保留 `persistent-pin-option` 手工合并终态快照备查 |
| `main` | `de4751a5e512836e971c41827e816232a949f2fb` | 2026-11-25 | 默认分支（切换前为 `Prerelease-Alpha` + 早期组选择提交 + `verify-smux` 工作流） | **主干切换**：切换前打上不可变标签 `archive/legacy-main-20261125`，随后合入纯自动补丁构建器作为新默认分支 |
| `Alpha` | `081a81074f36267b49de71e1f6020f544c6f1771` | 2026-04-24 | 合并内部 PR #1 后的早期 `tsnet` 同步分支（基于 `v1.19.24`） | 历史归档：原位冻结（可按需打 `archive/Alpha` 标签） |
| `Meta` | `382a594911c2e463dc36165c31ecf89666b17411` | 2026-03-04 | 早期组选择修复分支（与 `codex/fix-group-selection` 同源同 SHA） | 历史归档：原位冻结 |
| `codex/fix-group-selection` | `382a594911c2e463dc36165c31ecf89666b17411` | 2026-03-04 | `v2026.03.04-fork.1` / `fork.2` 对应的早期节点选择修复分支 | 历史归档：原位冻结 |
| `codex/special-pin-release` | `5d4b5b2f6f3c97e60eb2fbb237f718ff495af7af` | 2026-03-13 | `v2026.03.12-pinfix.1` / `pinfix.2` 无开关硬锁定实验分支 | 历史归档：已被可选 `persistent-pin` 取代，原位冻结 |
| `codex/upstream-group-selection-fixes` | `3f50851d2699543b60bbd55e9dc18d7084d90585` | 2026-03-04 | 已关闭未合并的上游 PR [MetaCubeX/mihomo#2597](https://github.com/MetaCubeX/mihomo/pull/2597)（已被 #2615 替代） | 历史归档：原位冻结 |
| `fix/parse-proxy-close-on-smux-error` | `2b213e31dd18207e45af5ff99053d5293ead6c93` | 2026-11-25 | 已合并的上游 PR [MetaCubeX/mihomo#3517](https://github.com/MetaCubeX/mihomo/pull/3517) 分支 | 历史归档：上游已合入，原位冻结 |
| `verify/smux` | `ea7efc560fb4bdf6c52e422c7f8625e143e6551a` | 2026-11-25 | 上游 PR #3517 的一次性 CI 验证分支 | 历史归档：原位冻结 |

---

## 3. 历史 Tag（37 个）与 GitHub Releases（21 个）原位保留清单

切换前远端已有的 **37 个 Tag** 与 **21 个 GitHub Releases** 全部原位保留，不删除、不改写任何历史下载链接与二进制资产：

- **非 `tsnet` 历史正式 Release（8 个）**：
  - `v2026.03.04-fork.1`（`b411f478dc`，125 assets）、`v2026.03.04-fork.2`（`0cc2cabb27`，125 assets）
  - `v2026.03.12-pinfix.2`（`b93dc39c6d`，121 assets；注：`v2026.03.12-pinfix.1` 仅为 tag `3c94485f4e`）
  - `v2026.03.13-persistent-pin.2`（`a9838966fa`，125 assets）、`v2026.03.13-persistent-pin.3`（`1101ff88f2`，125 assets；注：`.1` 仅为 tag `021ca2af35`）
  - `v2026.04.20-persistent-pin.4`（`1e6b8e0c25`，0 assets，已被 `.5` 替代）、`v2026.04.20-persistent-pin.5`（`313230d95d`，128 assets）
  - `v2026.06.02-persistent-pin.6`（`3f1ada3fb8`，128 assets，手工合并时代最后一个纯 `persistent-pin` 版本）
- **已冻结 `tsnet` 历史正式 Release（13 个）**：
  - `v2026.04.24-persistent-pin.16-tsnet` 至 `v2026.04.30-persistent-pin.22-tsnet`（共 7 个，各 112 assets）
  - `v2026.05.15-persistent-pin.24-tsnet` 至 `v2026.05.20-persistent-pin.27-tsnet`（共 4 个，各 112 assets）
  - `v2026.05.29-persistent-pin.31-tsnet`（`57b5ee5883`，81 assets）、`v2026.06.02-persistent-pin.33-tsnet`（`dea2f1a78b`，81 assets，`tsnet` 归档终版）
- **其余无 Release 的历史 Tag（14 个）**：
  - `Prerelease-Alpha`（`081a81074f`），以及 13 个中间过程 `-tsnet` tag（`.6`、`.7`、`.8`、`.9`、`.10`、`.13`、`.14`、`.15`、`.23`、`.28`、`.29`、`.30`、`.32`）。
- **新构建器版本命名过渡**：
  - 自新构建器合入 `main` 起，正式 Release tag 直接对齐上游稳定版语义化版本号 `vX.Y.Z`（首版对应 `v1.19.34`），历史 `v2026.*` 版本保持静态归档。

---

## 4. 候选验收通过后的正式切换步骤（Post-Acceptance Cutover Checklist）

候选分支 `codex/reboot-persistent-pin-builder` 在未合并状态下完成完整 hosted 验证并获得确认后，按以下非破坏性顺序完成正式切换：

1. **保存旧 `main` 归档标签**：
   ```bash
   git tag archive/legacy-main-20261125 de4751a5e512836e971c41827e816232a949f2fb
   git push fork archive/legacy-main-20261125
   ```
2. **开启 Fork 仓库 Issues（供自动化故障报告使用）**：
   ```bash
   gh api -X PATCH repos/lovitus/mihomo -f has_issues=true
   gh api repos/lovitus/mihomo --jq '{default_branch, has_issues}'
   ```
   确认返回 `"default_branch": "main", "has_issues": true`。
3. **合入构建器 PR 至 `lovitus/mihomo:main`**：
   - 将本仓库 PR（`codex/reboot-persistent-pin-builder` -> `lovitus/mihomo:main`，严禁指向 `MetaCubeX/mihomo`）正常合并到 `main`，不执行任何分支删除操作，确保上方 7 个受保护分支与 21 个历史 Release 零变动。
4. **确认工作流激活并执行首次正式发布**：
   - 检查 `gh api repos/lovitus/mihomo/actions/workflows` 确认 `sync-build-release.yml` 为 `active`。
   - 在 `main` 上触发一次正式运行（`validation_only=false`），核验生成的 `v1.19.34`（或当时最新上游稳定版）Release 含完整 131 个非空资产、`SHA256SUMS` 与 GitHub 资产摘要一致、`latest` 指针已更新。
