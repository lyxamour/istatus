# 发布 SOP（v1）

读者下一步：按下文顺序执行一次发布。决策依据见 research 报告（`.worktrees/research/signing-update/docs/research/signing-update.md`，v1 选 ad-hoc 签名 + Sparkle Ed25519 + GitHub Releases 托管）。

## 自动更新接线（已恢复，2026-11-29）

Sparkle 已通过 SPM 接入（`project.yml` packages + istatus dependencies，`from: 2.0.0`），改动由 `xcodegen generate` 同步进 `istatus.xcodeproj`。应用侧：

- 自动检查：`App/Sources/istatus/SparkleUpdater.swift::AppUpdater` 持有 `SPUStandardUpdaterController(startingUpdater: true)`，`main.swift::AppDelegate` 启动时初始化 → 周期性自动检查。
- 手动检查：popover 底部「检查更新」按钮（`main.swift::PopoverRoot`），仅 updater 可用时显示。
- feed：`SUFeedURL` 指向 `https://github.com/lyxamour/istatus/releases/latest/download/appcast.xml`，由 `Scripts/build-release.sh` 打包期 PlistBuddy 兜底写入 Info.plist。

## 本地构建与正式发布的密钥区分

| | 本地构建 | 正式发布（CI） |
|---|---|---|
| `SPARKLE_PUBLIC_ED_KEY` | 不设 | 仓库 secret，注入 Info.plist |
| updater | 不启动（无公钥 → nil），无检查入口 | 启动，自动 + 手动检查 |
| 产物 | istatus.app / .zip / .dmg | 同左 + appcast.xml（Ed25519 签名） |

本地：`Scripts/build-release.sh build/release`。正式发布要求两个 secret，任一缺失 workflow 即失败，不发未签名 feed：

- `SPARKLE_SIGNING_KEY`：`generate_keys -x` 导出的私钥 PEM（也存密码管理器备份；只进 GitHub secret，绝不入库）
- `SPARKLE_PUBLIC_ED_KEY`：对应公钥（一行 base64）

## 前置（一次性）

1. **生成 Sparkle Ed25519 密钥**（密钥不入库）。从 Sparkle 发行包 `bin/generate_keys` 运行：
   ```sh
   bin/generate_keys        # 私钥进本机钥匙串，打印公钥
   bin/generate_keys -x priv.pem   # 导出私钥，填 GitHub secret SPARKLE_SIGNING_KEY
   ```
2. 公钥填仓库 secret `SPARKLE_PUBLIC_ED_KEY`（CI 构建时注入 Info.plist 并重签 ad-hoc）。
3. CI 签名用的 `sign_update` / `generate_appcast` 取自 Sparkle 发行包 `Sparkle-for-Swift-Package-Manager.zip`（workflow 内下载固定版本 2.8.0，私钥经 `SPARKLE_PRIVATE_KEY_FILE` 环境变量传入）。

## 每次发布

1. **改版本号**：`project.yml` 改 `MARKETING_VERSION` 并递增 `CURRENT_PROJECT_VERSION`（Sparkle 按 `sparkle:version` 即 build 号比较新旧），`xcodegen generate`。
2. **打 tag 并推送**：`git tag vX.Y.Z && git push origin vX.Y.Z`。
3. **CI 全自动**（`.github/workflows/release.yml`）：xcodegen → `Scripts/build-release.sh`（构建 + 注入公钥 + ad-hoc 签名 + zip + dmg）→ `Scripts/make-appcast.sh` 填 `Scripts/appcast.xml` 模板（版本/build/日期/`sign_update` 签名）→ 上传 `istatus.app.zip`、`istatus.dmg`、`appcast.xml` 到 Release。
4. **核对 Release 页**：三个资产齐全、appcast.xml 内 `<sparkle:version>` 等于本次 build 号、签名非占位符。

## 私有仓库限制（当前 isPrivate=true，2026-11-29 `gh repo view` 核实）

- feed `releases/latest/download/appcast.xml` 与 Release 资产下载 URL 对未认证请求返回 404；Sparkle 默认不带 GitHub 凭据请求 feed，**私有仓库下客户端自动检查与下载不可用**（未端到端实测，依据 Sparkle 默认 `SUFeedURL` 请求无认证 + GitHub 私有资产需认证这一契约；手动绕法如 updater 自定义 fetcher 不在 v1 范围）。
- 本仓库转为 public 前，自动更新链路无法对外生效；转 public 后无需改代码或 workflow，URL 即可达。
- 本次任务不改仓库可见性、不上传任何密钥。

## 用户侧说明（官网/README 需写）

- 首次安装遇 Gatekeeper 拦截：右键打开，或「系统设置 → 隐私与安全性 → 仍要打开」。优先系统设置，不建议 `xattr -cr`。
- 更新由 Sparkle 自动提示，也可在 popover 底部手动「检查更新」；Ed25519 验签失败会拒绝安装。

## 迁移到 Developer ID（后期）

保留 bundle ID、递增版本号、保留 Ed25519 密钥与 appcast；改 Developer ID 签名并公证（`notarytool`），更新链可平滑升级（未端到端实测，见 research 报告）。
