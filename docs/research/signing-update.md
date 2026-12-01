# macOS 直发签名与更新调研

下一步：按下表准备 v1，并在隔离测试机验证首次安装、更新和签名迁移。调研日期：2026-11-29。

| 决策 | 建议 | 依据与限制 |
|---|---|---|
| v1 签名 | 优先 ad-hoc 签名 | 不需管理证书私钥；两种签名均不能使 Apple 识别开发者。实际构建和运行需验证。来源：[Apple TN2206](https://developer.apple.com/library/archive/technotes/tn2206/_index.html)。 |
| v1 分发 | GitHub Releases 上传 ZIP 或 DMG，官网链接并提供放行说明 | 官方支持附二进制资产；下载 app 可能被 Gatekeeper 拦截。来源：[GitHub Releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases)、[Apple 安全打开](https://support.apple.com/en-us/102445)。 |
| v1 更新 | 采用 Sparkle 2 + Ed25519，HTTPS 托管稳定 appcast 和 Release 资产 | Sparkle 建议签名更新包，Developer ID 为推荐而非其文档列出的前提；自签场景和迁移尚需端到端验证。来源：[Sparkle 安装与安全](https://sparkle-project.org/documentation/)、[发布更新](https://sparkle-project.org/documentation/publishing/)。 |
| 迁移 | 保留 bundle ID、持续递增版本号、保留 Ed25519 密钥和 feed，改为 Developer ID 签名并公证 | 有望通过现有更新链升级；从 ad-hoc 首次迁移的自动升级与系统权限延续未实测。来源：[Sparkle 文档](https://sparkle-project.org/documentation/)。 |

## 签名和 Gatekeeper

- **官方契约**：Apple 区分 ad-hoc 签名与使用证书身份的代码签名。`codesign --sign - App.app` 使用 ad-hoc 签名，不证明开发者身份；自签证书使用本地私钥和自行签发的证书，可表达证书身份，但不是 Apple 签发的 Developer ID，不能因此获得 Gatekeeper 对已识别开发者的信任。签名保护代码完整性，不等于 Apple 审核。来源：[Apple TN2206](https://developer.apple.com/library/archive/technotes/tn2206/_index.html)。
- **官方契约**：下载的非 Apple 识别开发者或未公证 app 可能被 Gatekeeper 拦截；显示何种提示取决于系统和文件状态。确认来源可信且文件未被篡改后，先尝试打开，再到「系统设置 → 隐私与安全性 → 仍要打开」，在弹窗中确认。此例外可供之后打开；受管理设备可能有不同限制。来源：[Apple 安全打开](https://support.apple.com/en-us/102445)。
- **本机手册事实，未实测 Gatekeeper 结果**：`xattr -cr /Applications/YourApp.app` 递归清除所有扩展属性，包括可能存在的隔离属性，同时也清除其他元数据；不能验证软件安全性。优先使用系统设置的逐 app 覆盖。`xattr -dr com.apple.quarantine /Applications/YourApp.app` 只删除该属性，但是否成功及效果依系统、权限和设备管理而异。来源：本机 `man xattr`，`-c` 清除所有属性，`-d` 删除指定属性，`-r` 递归。

## Sparkle 更新和托管

- **官方契约**：生成 Ed25519 密钥 `generate_keys`，将公钥放入 app 的 `SUPublicEDKey`；安全备份私钥。用 `generate_appcast` 生成签名更新，或用 `sign_update` 手动生成归档的 `sparkle:edSignature` 和 `length`。Ed25519 验证更新包完整性和签发者，不能代替 Apple Developer ID 信任或公证。来源：[Sparkle 安装与安全](https://sparkle-project.org/documentation/)、[Sparkle 发布更新](https://sparkle-project.org/documentation/publishing/)。
- **官方契约**：Sparkle 推荐 Developer ID 与公证，并建议更新归档签 EdDSA。文档没有把 Developer ID 写为所有普通 app 更新的必需条件；这不等于已实测 ad-hoc 所有配置可用。启用 Hardened Runtime 的 Library Validation 时，ad-hoc 签名可能导致 Sparkle 无法加载，须按文档处理并验证。来源：[Sparkle 安装与安全](https://sparkle-project.org/documentation/)。
- **官方契约**：设置 `SUFeedURL` 指向稳定 HTTPS feed；appcast 的 enclosure 指向 GitHub Release 版本资产。每次构建后上传归档，再发布更新后的 appcast；不要把固定的版本 Release URL 当成会自动变化的 feed。签名 feed 可选，启用 `SURequireSignedFeed` 还需 `SUVerifyUpdateBeforeExtraction`。来源：[Sparkle 发布更新](https://sparkle-project.org/documentation/publishing/)、[Sparkle 安全设置](https://sparkle-project.org/documentation/customization/)、[GitHub Releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases)。
- **官方契约**：Sparkle 支持 ZIP、DMG 等归档；只读挂载或 app translocation 会妨碍更新，默认可能不提示。安装页应引导用户将 app 拷入 Applications 再启动。来源：[Sparkle 安装与安全](https://sparkle-project.org/documentation/)。

## 从自签迁移到 Developer ID

- **官方契约**：Apple Developer ID 分发需要相应签名身份；公证检查并提供可附加的票据。应按 Apple 流程重新签名 app 及嵌套组件、启用所需 Hardened Runtime、提交公证并 staple，然后重新制作并签署更新归档。来源：[Apple 公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)、[Sparkle 安装与安全](https://sparkle-project.org/documentation/)。
- **官方契约**：Sparkle 文档关于一次轮换 Apple 证书或 EdDSA 密钥之一的保证，前提是现有 app 已采用 Developer ID 签名且包含 EdDSA 公钥；不能将其直接套用于 ad-hoc 首次切换。来源：[Sparkle 密钥轮换](https://sparkle-project.org/documentation/)。
- **未证实**：保持原公钥和原 feed 后，从 ad-hoc 到 Developer ID 的 Sparkle 更新能否直接完成、是否再次要求用户放行、隐私权限是否保留。应在不同受支持 macOS 版本、隔离下载和实际用户权限下测试；若失败，提供新版本手动下载安装路径。私钥丢失时，文档提供的 Developer ID 密钥恢复路径不能假定适用于 ad-hoc 旧版。来源：[Sparkle 密钥轮换](https://sparkle-project.org/documentation/)。

## 验证缺口

以上是文档调研，未在其他 Mac 实际安装、运行 Sparkle 更新、切换签名或测量成本。Apple 公证页面直接抓取返回 HTTP 404；文中公证操作需在实施时再次核对 Apple 当前文档。`xattr` 绕过行为不是 Apple 在上述支持页面承诺的放行流程。
