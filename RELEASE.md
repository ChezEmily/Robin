# 知更 · Robin 1.0.0 (1) 发行手册 / Release checklist

**1.0.0（构建 1）采用源码分发。** 本版只提供应用源码，另有可选的圣诞皮肤和独立皮肤源码。应用由用户的 Mac 本地编译和临时签名，无需付费开发者会员。本阶段不提供预编译应用，不向 Apple 提交公证。

Version 1.0.0 (build 1) ships as source only, with an optional skin and separate skin source. There is no prebuilt or notarized app in this release. See the [English guide](Docs/Guide.en.md).

| 核对项 | 1.0.0 (1) |
| --- | --- |
| 普通版源码 | `Robin-1.0.0-Source.zip` |
| 可选皮肤及源码 | `Christmas.robinskin` 与 `Robin-Christmas-1.0.0-Source.zip` |
| 本机构建结果 | `Build/Robin Desktop.app`。访达中文显示「知更」，英文显示 Robin Desktop |
| 本机数据 | `~/Library/Application Support/RobinDesktop/` |
| 本机构建标识与偏好域 | `local.chezemily.robin` |

## 代码与版权

- **Copyright © 2026 Chez Emily**。本项目为个人独立创作，使用了 AI 辅助。核对源码与应用均带有完整的 [LICENSE](LICENSE)、[NOTICE.md](NOTICE.md) 和 [BRAND.md](BRAND.md)。独立皮肤源码包含许可全文及单独的中英文版权说明。
- 项目采用 [GPL-3.0-only](https://spdx.org/licenses/GPL-3.0-only.html)。代码、文档及自有图稿的授权范围见版权声明。生成的图稿和随包无文字版米耶图稿均在声明中明确列入。单凭生成工具采用 GPL 无法决定每一项输出的授权方式。
- 允许商用和收费分发。保留许可全文、版权、许可和无担保声明。分发修改版时按 GPL 标明改动及日期，按同一许可分发受许可约束的整个修改作品。按实际交付形式遵守对应源码要求。参阅 [GNU GPL 第 1、2、4、5、6、7、10 节](https://opensource.org/license/gpl-3-0)。
- 公开前按目标市场复核名称、图形及实际用途。如实说明来源和维护者，不冒充官方或暗示背书。版权许可与商标使用独立，不附加禁止商用、强制更名或其他限制 GPL 权利的条件。

## 随包素材与系统服务

| 项目 | 实际来源和处理 |
| --- | --- |
| 应用图标、菜单栏模板 | [Brand.swift](Tools/ReleaseArt/Brand.swift) 和 [Drawing.swift](Tools/ReleaseArt/Drawing.swift) 绘制，内含 ICNS 编码和尺寸检查 |
| 工作室署名与标志 | Chez Emily 提供的[无文字版米耶标志](Resources/chez-emily-product.png)，保留原图及来源记录。核对源文件和应用内副本一致。应用及菜单栏使用知更鸟 |
| 可选的九枚圣诞贴纸 | 独立源码包中的 `Skins/Christmas/Stickers.swift` 生成 15 张透明图层。普通版不含皮肤包及贴纸生成器，导入规则见[皮肤包说明](Docs/Skins.md) |
| 展示图 | [Showcase.swift](Tests/Showcase.swift) 与 [DesktopTests.swift](Tests/DesktopTests.swift) 用模拟数据分别渲染中英文窗口。普通版源码包含 24 张文档插图，应用包不带截图 |
| 周历背景 | [Backgrounds.swift](Tools/ReleaseArt/Backgrounds.swift) 为 12 个选项绘制离线风景。无外部照片或纹理输入 |
| 声音 | 默认无声。可选本机文件，偏好记录位置，不打包个人文件。自动测试临时合成信号，不接入音乐服务 |
| 字体、界面符号 | 通过 macOS 系统 API 显示，未提取或附送字体和符号文件。涉及系统符号的宣传材料需另行复核 [Apple SF Symbols](https://developer.apple.com/sf-symbols/) 的使用条件 |
| 节假日、农历 | [ChineseDates.swift](Sources/ChineseDates.swift) 内置官方通知中的放假与调休日期及出处注释。清明按[太阳位置近似公式](https://aa.usno.navy.mil/faq/sun_approx)在本机计算，农历使用系统日历。不附原文或 PDF，后续年份单独校订 |
| 日历与会议 | 通过 EventKit 接入系统已有账户，默认关闭。会议识别在本地运行，测试仅解析虚构链接，不请求会议服务。用户自行打开链接或使用已连接账户时受各服务条款约束 |

## 打包和验证

1. 检查 [文件清单](Tools/PublicFiles.txt)。在项目根目录运行 `python3 Tools/package.py --check`。可用环境变量 `ROBIN_PRIVATE_MARKERS` 逐行补充本机专用的筛查词，不要将私有值写入仓库。自动检查不替代人工核查。审查每个文件和历史记录，尤其是测试样本、邮件、会议链接、截图、定位数据及签名配置。
2. 运行 `./Tools/check-release.sh`。脚本将源码包解压到新的临时目录，从该目录重新导出并比对，再在路径含空格的目录通过双击助手进行预检和独立构建，核对应用资源和本地签名，启动两次并运行模拟回归。会短暂显示测试窗口。不会向系统请求日历授权。
3. 从 `Build/Release/` 选取 `Robin-1.0.0-Source.zip` 和 `Robin-1.0.0-Source.zip.sha256`。核对解压后的 `Start Here.html` 能离线阅读，`Build Robin.command` 有执行权限，构建出的应用包含 26 个预期文件，其中包括三份许可、版权和品牌文件。普通版无需另下皮肤。不要混入本地验证用的应用或其 ZIP。
4. 只有准备可选圣诞包时才需要单独的皮肤源码。完整工作目录中执行下方命令。普通版源码解压目录不包括 `Skins/`。从皮肤源码包解压出的 `Robin-Christmas/` 目录可独立执行第一条命令。各自的校验文件位于 `Build/Release/`。
5. 公开前核对版本号、署名、品牌、隐私和下载说明。同步提供皮肤与该版本的完整对应源码及校验值。用实际交付目录中的每个校验文件核对相应产物，避免把其他构建的文件一起打包。真实账户操作需单独授权。

```bash
./Skins/Christmas/build.sh "$PWD/Build/Release/Christmas.robinskin"
python3 Tools/package.py --skin-source
(cd Build/Release && shasum -a 256 Christmas.robinskin > Christmas.robinskin.sha256)
(cd Build/Release && shasum -a 256 -c Robin-1.0.0-Source.zip.sha256 Christmas.robinskin.sha256 Robin-Christmas-1.0.0-Source.zip.sha256)
```

## 模拟演示

独立回归使用自动生成的九枚花朵贴纸。保留窗口截图时，在普通版源码目录运行 `ROBIN_KEEP_TEST_OUTPUT=1 ROBIN_SHOWCASE=1 ./verify.sh -j 4`。需要圣诞示例时，另设 `ROBIN_TEST_SKIN_FILE` 为已构建的圣诞包绝对路径。检查首行打印的临时目录中 `showcase-zh` 和 `showcase-en` 下的图片。每种语言收录三天便签、七天便签、快速录入、周历、全部事项、分栏、连接前、保存位置、外观、普通外观、可选皮肤与关于窗口共 12 张图。逐张检查文字和裁切后更新。修改指南和发布说明时，同时更新源码根目录的离线 HTML，核对插图、移动端布局、语言切换和链接。请勿将整个临时目录纳入源码包。

## 将来分发预编译应用时再启用 · Future direct distribution

**源码版跳过本节。** 将来若提供面向 Apple 芯片的应用 ZIP，可用 [distribute.py](Tools/distribute.py) 在独立目录构建。演练、预检、签名、提交和验票分别运行。脚本不会创建仓库或发布下载。按 GPL 第 6(d) 节提供在线下载时，请在同一下载位置以同等方式提供该二进制的完整对应源码，不另收费。随附构建脚本、图稿生成程序、修改所用的源文件及变更说明。核对对应版本，避免仅链接到持续变动的开发分支。

### 1. 先做本机演练

```bash
python3 -B Tools/test_distribution.py
python3 -B Tools/distribute.py rehearse
python3 -B Tools/distribute.py preflight
```

第一条用模拟响应核对发布流程。第二条从审查清单复制源码、打包、编译、设置双语显示名及演练标识，进行本地签名、归档、解压和隔离启动两次。测试仅使用模拟数据。演练标识 `org.example.robin.rehearsal`、版本 `0.0.0`、临时签名都不能用于发布。最后一条检查命令行工具和系统钥匙串中有效的 Developer ID Application 身份数量。返回非零时按提示处理。它不验证 Apple 账户或公证凭据。

### 2. 决定主体、品牌和正式参数

- 确认发行主体、可公开的签名身份、著作权署名与授权范围，以及目标市场中的名称和图形使用方案。若更名，应同步修改程序、双语显示名、脚本中的包名和提示、图标、文档和配图，重跑上述测试。
- 由发行方选择长期使用的独立 Bundle ID、版本与构建号。正式签名流程使用 `Robin Desktop.app`，数据位于 `~/Library/Application Support/<Bundle ID>/`，偏好按该 Bundle ID 隔离。不会自动搬移源码版的数据。应先说明如何备份与迁移，核对双语文档中的存储位置和测试范围。
- 由持有人在本机配置 [Developer ID Application 证书及配对私钥](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)。先对应用签名，再制作 ZIP。证书中的发行主体可被查看。不要向仓库、对话或构建脚本提供私钥、验证码或密码。
- 在 Mac 终端运行 `xcrun notarytool store-credentials`，按本机交互提示创建钥匙串配置，或使用发行团队已准备好的配置。Apple 账户方式需要 Team ID 和应用专用密码。相关账号操作和验证会连接 Apple。详见 [Apple 公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow/)。

### 3. 正式签名和 Apple 公证

以下是不同操作的命令模板。用发行方核准的值替代大写占位符。签名会向 Apple 请求安全时间戳。只有 `submit` 会把刚生成的应用 ZIP 提交给 Apple 公证服务，执行前确认上传范围。应用包保留许可、版权和品牌说明，不含源码、操作指南、日历记录或皮肤包。

```bash
python3 -B Tools/distribute.py sign --team TEAM_ID --bundle BUNDLE_ID --version X.Y.Z --build BUILD_NUMBER
```

如同团队有多个身份，可用 `--identity` 在本机指定证书指纹。保存输出的 `signed-…` 目录名作为 RUN。签名阶段会检查 [Hardened Runtime、时间戳及签名类型](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)、应用标识、团队和[日历权限](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.calendars)，并解压测试。确认核对完成后，单独执行以下命令。

```bash
python3 -B Tools/distribute.py submit RUN --profile PROFILE_NAME --send-to-apple
```

提交编号只保存在本地。查询同一份申请并完成验票时，执行下方命令。仍在处理中可稍后重跑此命令，避免重复上传。

```bash
python3 -B Tools/distribute.py finish RUN --profile PROFILE_NAME
```

- 提交过程如果中断，在本机用 `xcrun notarytool history --keychain-profile PROFILE_NAME` 核实是否已提交。找到对应编号后，给 `finish` 追加 `--recover-id SUBMISSION_UUID`。如无对应记录，确认原因后重新生成签名任务。
- 核对 Apple 日志中的 Accepted 状态、申请编号及原 ZIP 的 SHA-256。任何异常或警告均需处理。票据附在应用上，再重新压缩，解压复核签名、票据、系统分发检查及模拟启动。
- 只有全部步骤成功才会在 `Build/Distribution/RUN/Ready/` 生成应用 ZIP、对应源码 ZIP 和 SHA256SUMS。不要分发上一级目录的提交包、日志、回执或演练包。正式交付前还应在另一台干净 Mac 上，以实际下载方式测试保留隔离标记的首次打开、断网打开、权限提示和升级路径，避免使用个人日历。
