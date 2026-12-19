# Splash iPhone 跨会话交接

## 2026-12-19 · 0.1.0 (7) 已分发至 Splash Owner 内测组

机主批准直接发布并切换网关和主机。构建基于 `dev/junzerg` 的 `f8c41c1` 及本次未提交改动，含项目内最近五条与 More / Less、会话菜单 Memos、已断开会话的归档与本地副本清理。只在归档命令中指定构建号 7，没有改变桌面版号。归档与输入校验记录在本机 `target/ios-internal.WdaWjv`。构建 7 已占用，勿重传。

- 新加坡时间 18:16:05–18:20:39。归档、本地导出、上传分别采样 40、15、56 次，均锁屏。核对签名、生产推送、版本和 Internal Only 后使用同一归档上传成功。Apple 处理为 VALID。机主确认未用非豁免加密后，已提交该回答并分配给 Splash Owner，二次回查确认 iOS 0.1.0 (7)、IN_BETA_TESTING。构建 6 保留可用。未发外部测试或公开商店。
- 按机主要求删除本机旧 Developer 私钥及配套 profile，旧密钥在 Apple 后台的撤销由机主负责。此后使用[云签名配置](iphone-app-plan.md#app-store-connect)。旧实验记录只描述当时状态。无需解锁桌面或修改钥匙串即可完成本次签名上传。没有测试睡眠、重启后首次登录或断电状态。
- 已备份并更新云端 OIDC 网关三个模块和移动 Memos 路由。备份在云端 `/opt/p10/ios7-WdaWjv/backup`。配置校验通过。重启网关后原会话失效，需重新登录。三条主机路径的未登录项目读取和笔记请求均返回 401。未使用个人笔记做验证。
- NUC 与 Go Rich 2 已完成备份、重启和检查。两台的发布目录均为 `~/.cache/splash-ios7-WdaWjv`，回退文件保存在其中的 `rollback-ios7-WdaWjv-*`。两台通过隔离 HTTP 测试，线上服务 active，鉴权、local_archive、Memos 主脚本与样式哈希已验证。
- Mac 正式程序已通过隔离 HTTP 测试。18:32 回查 `~/.local/share/splash-rollouts/ios7-WdaWjv/rollout.log` 已记录 Verified mac 和 DEPLOYED mac。接电、合盖、锁屏时复查线上服务，登录保护、local_archive 和 Memos 资源哈希通过。临时升级任务成功后被 launchd 重复启动，旧文件哈希保护阻止了再次安装。已移除该临时任务，正式服务和 frpc 仍在运行。机主已收到 TestFlight 通知并确认可下载。
- 模拟器测试结果见下文「远程试用三项原生功能」。机主真机仍待验收。TestFlight 更新后重新登录，先在合成项目试展开和搜索，再试 Memos 的保存、引用到草稿，以及断开会话后的归档。测试清理只选择可丢弃的 Splash 副本。

## 2026-12-14 · Projects、图片和 Agent team · 已验收，TestFlight 内测中

已在含 `279c972` 和 `74498b6` 的 `dev/junzerg` 上接续。此前的 Web 对照图见[置顶](../screenshots/sidebar-project-pins.png)、[排序](../screenshots/sidebar-project-sort.png)、[图片](../screenshots/workspace-image-preview.jpg)和[团队](../screenshots/agent-team.jpg)。

### Projects

当前主机的项目列表可长按或右滑置顶与取消置顶。分段选择器只影响未置顶的项目。服务端 `overview.latest` 是未归档会话最大的 `updated_at`，没有活动时为空。相同时间沿用服务端名称顺序。置顶按操作先后排列，忽略失效 ID，不改变项目内的会话次序。

移动 API 的 `preferences` 与 `set_preference` 和 Web 共用主机 settings。排序键 `sidebar_project_sort` 只接受 `recent` 与 `name`，`sidebar_pinned_projects` 是字符串数组的 JSON 文本。iPhone 前台项目列表随概览刷新，每 6 秒重读，Web 需重新加载偏好。切换主机不复制偏好。旧主机缺键时默认最近活动、无置顶，缺少时间时保留原序。需更新主机服务才能保存新偏好。多端同时修改同一个键以最后一次写入为准。

### 会话内图片

原生 Markdown 解析后按图片标记读取当前会话的 `file`，不把主机路径当作手机本地路径。支持 PNG、JPEG、GIF、WebP，流式回复结束后再请求缩略图。预览按主机、会话和路径隔离。点击进入原有文件查看器，可切换实际尺寸或下载。读取失败、超限或解码失败保留可点的文件名或替代文字。缩略图长边上限 1024 像素，查看器沿用 3072 像素解码上限。

### Codex 实时活动

移动会话首次返回完整快照，后续用 `replace_from` 拼接增量，重置时从完整记录重建。没有独立的旧消息翻页接口。输入区上方展示最新轮次，保留原工具条目。按 `agentThreadId` 聚合，启动成功仅表示已启动，交互只记历史，独立完成或失败事件才确认子任务结果。截断的 JSON 不参与汇总。断线或轮次结束时未确认的成员为 Unknown。恢复后重新按快照判断。Watching 是当前页面观察时长，结束态使用服务端 `duration_ms`，不推断子任务耗时。

### 验证与截图

使用 iOS 26.2 后台 iPhone 17 Pro 模拟器和隔离的合成会话。两次 `just ios-test` 各通过 5 项，未提供 Tinyauth 可执行文件，系统登录各跳过 1 项。没有使用真机或生产会话。

- `SPLASH_IOS_RUNTIME=26.2 SPLASH_IOS_TEAM=1 just ios-test`，本地结果 `run-elVlQH`。验证[最近活动](../screenshots/ios/ios-project-recent.png)、[名称](../screenshots/ios/ios-project-order.png)、[置顶](../screenshots/ios/ios-project-pinned.png)及取消置顶、[图片和失效链接](../screenshots/ios/ios-chat-image.png)、[打开原图](../screenshots/ios/ios-chat-original.png)。复用 Web 的 Codex 录制事件，延长工具运行间隔，验证[运行中](../screenshots/ios/ios-team-start.png)、[成员交互](../screenshots/ios/ios-team-live.png)、[断线](../screenshots/ios/ios-team-offline.png)、[完成回看](../screenshots/ios/ios-team-complete.png)及[下一轮单 Agent](../screenshots/ios/ios-agent-single.png)。键盘展开时，较早的聊天内容可向上滚动查看。代理只中断手机连接，服务继续运行。重连清空游标，立即请求快照，避免静默轮次等待 12 秒长轮询。
- `SPLASH_IOS_RUNTIME=26.2 SPLASH_IOS_ISOLATION=1 just ios-test`，本地结果 `run-MU1O4U`。验证双主机置顶和草稿隔离及切回恢复。
- `just check`、`just frontend`、前端 38 项、隔离 HTTP、移动 API（含不同项目同路径图片和非法偏好）、Web 项目分组 4 项均通过。全量 `just e2e` 首轮 405 通过、15 跳过，桌面历史重连与审阅刷新 2 项超时，单线程重跑两项通过。新增 Web 测试验证跨端读写、重载与移除置顶项目。未跑其他平台原生 CI。

### 2026-12-14 发布记录

发布代码为 `dev/junzerg` 的 `01550fc`。Splash Workbench **0.1.0 (5)** 使用归档参数覆盖工程默认构建号，上传仅限内部测试。按 Apple 系统加密实现完成问卷，手动加入 Splash Owner。App Store Connect 已显示「正在测试」，未核实真机安装，未对外分发。

- Web 和移动 API 已更新 NUC、Go Rich 2。两端通过隔离 HTTP 测试及切换后的资源、鉴权和项目活动字段检查。MacBook 上的当前会话仍在使用旧服务，已安排空闲后备份并切换，失败回滚。下次先检查发布机本地 `target/rollout-01550fc/mac-stage` 所指目录的 `rollout.log` 末尾是否有 `Verified mac`，超时或失败时继续检查，勿中断活动会话。
- Splash Mini 0.2.5 (202612141248) 通用 DMG 已更新至受保护的下载页。使用 Apple Development 签名，未公证。已验证磁盘映像、网关文件校验值、匿名访问限制。打包应用的截图权限受限，跳过截屏重跑后 WKWebView 与会话恢复检查通过。未验证登录后的浏览器下载。
- Cargo、Elyra 和锁文件均为 0.2.5。远端保留 v0.1.0 和 v0.2.0 至 v0.2.5 标签，上游 v0.2.2 仅有标签。授权查询 Junzerg/splash 未见 Release、草稿、预发布或 Actions 运行。缺少 Developer ID Application、Installer 和发布流水线签名及公证配置。未创建新标签，未发布跨平台 GitHub 安装包。

<a id="freeze"></a>
## 从这里继续 · 2026-12-13 内测已发布

<a id="internal-4"></a>
### Hosts 显示未保存的主机 · 0.1.0 (4)

构建 3 的三主机预设仅出现在 Connect，用户从 Projects 打开 Hosts 时需要先点 Add host。构建 4 在已保存主机下方直接列出尚未保存的预设。已通过网关保存 MacBook 时，点 NUC 或 Go Rich 2 直接进入对应登录表单。用 Custom gateway 保存的相同网关 URL 也会去重。直连记录仍按独立连接处理。无需更新服务器。

[Hosts 截图](../screenshots/ios/ios-host-presets.png)来自隔离的 iPhone 模拟器，已保存的是直连测试服务。双主机 XCTest 验证两个候选入口、选择结果、令牌输入状态、添加主机与草稿隔离。5 项通过，未配置 Tinyauth，浏览器登录用例跳过。另以合成数据检查仅保存 MacBook、自定义网关去重、全部保存和直连四种筛选结果。通过 `just check`、11 项 Web 回归。未在机主设备上验证本构建。

<a id="internal-3"></a>
### 三主机登录 · 0.1.0 (3)

机主授权更新 Go Rich 2、云端移动网关和机主内测包。iPhone 现在可直接选择 **MacBook**、**NUC** 或 **Go Rich 2**。对应路径分别为 `/hosts/mac`、`/hosts/nuc` 和 `/hosts/go-rich-2`。添加主机优先选中尚未保存的预设，全部保存后显示 Custom gateway。切换时清空刚输入的令牌，已保存的网关凭据按 URL 隔离。每台主机仍使用自己的令牌。升级前通过 Custom gateway 保存的地址可以继续使用。

Go Rich 2 的两个项目接口升级前均返回 404。复用已验收的 NUC Linux x86_64 程序，核对哈希、隔离 HTTP 测试和 SQLite 备份后切换。两个路径的授权请求均返回 200，含 14 项能力，未授权均返回 401。云端仍使用同源 Tinyauth，三台主机共 33 条精确移动路由。NUC 和 Go Rich 2 的公网授权入口同域跳转，未登录读写被拒绝。没有通过公网访问旧 Mac，没有上线 OIDC。远端回滚位置保存在发布机的 `target/ios-testflight-0.1.0-3/部署记录.md`。

[选择主机截图](../screenshots/ios/ios-gateway-connect.png)来自后台 iPhone 模拟器。首次测试沿用了其他用例的登录状态。修正测试入口后，预设切换、地址栏隐藏、令牌清空、添加主机、同会话 ID 的草稿隔离和断线恢复均通过。两次后台原生专项各通过 5 项，未配置 Tinyauth 的浏览器登录用例各跳过 1 项。另通过 `just check`、15 项 Web 回归和 4 项网关测试。生产账号三端完整登录和各 Agent 实际执行未在本轮重测，此前独立 QA 的 USB 证据不能直接算作构建 3 真机验收。

<a id="internal-2"></a>
### TestFlight 0.1.0 (2) 与服务端部署

机主在[纯 USB 验收](iphone-acceptance.md#device-20261213)后授权内测分发、服务端部署和推送。冻结源码为 `21a5ed8`，验收记录为 `87fa335`，两者的 iOS、Rust、Web 和移动网关源码一致。后续 `6acb3d1` 的 OIDC 变更未随本轮上线。以下是交付时的状态。

- **iPhone** · Splash Workbench 构建 2 为 Internal Only，状态 Testing，仅限 Splash Owner 一名测试员。机主已看到邀请，未确认安装及从正式 App 完成两台主机登录。未对外测试或公开上架。
- **NUC** · 选择 Custom gateway，填入 `https://splash.junzerg.cn/hosts/nuc`。更新用户级服务前已备份二进制与 SQLite，原令牌保持不变。服务、frpc、两种本机路径及 14 项移动能力已核对。隔离 HTTP 测试和 34 项前端测试通过。
- **旧 MacBook** · 选择 MacBook 预设。按机主提供的本机报告，部署源匹配 `87fa335`，运行文件与磁盘 inode 一致，launchctl 和 frpc 正常。状态接口与两种项目路径授权返回 200，未授权返回 401，移动能力 14/14。运行文件 SHA256 为 `201b25157261ac0703a5b2fb47e507bd0d6d41334b98ee2462063fba91ba9cdb`。原临时产物已清理，无法再次独立比对。遵照机主要求，升级后没有经公网访问旧 Mac。
- **云网关** · 保留同源 Tinyauth，每台主机各有 11 条原生认证路由。NGINX 配置及网关测试通过。NUC 公网授权入口同域跳转，未登录的读取与写入请求均返回 401。网关重启后原移动会话可能需要重新登录。
- **待验证** · 正式包有 production 推送权限，NUC 未配置 APNs 发送凭据，本次未实投。签名归档和回滚位置记录保存在发布机本地 `target/ios-testflight-87fa335/`，执行全量构建清理前先保留归档。不要在仓库保存凭据。

跨设备接续时，先确认主机、项目目录、分支和原会话。两台主机各自持有工作区、令牌和会话。跨主机通过 Git 传递已提交的变更，未提交文件不会自动同步。并行修改同一仓库时，为各任务分配独立分支和工作目录。网络中断后先确认投递状态，再决定是否重试。

### 原冻结阶段范围

验收阶段按机主当时的[冻结与交付指令](iphone-acceptance.md#freeze)执行，覆盖早期要求持续对齐 Web 的文字。保持现有成果，不重启、不扩项、不大改。附件重试、工具输出和 GitHub 关联已完成后台验证。本轮结果见[新机真机验收](iphone-acceptance.md#device-20261213)。已实现功能的安全、数据丢失、崩溃及重要回归仍须处理。保留并行改动，隔离测试，不部署、不发布、不上传。此前 USB 或 APNs 成绩不得替代新版实测。

|本轮非阻塞项|范围与理由|
|---|---|
|桌面交互|保留手机单手导航，无需逐一复刻桌面布局、标签、管理快捷键或桌面通知样式|
|高级诊断和平台|RPC 只显示安全元数据，不打开私有推理。Windows 主机路径、Shell 与完整跨平台打包不计入本轮 Mac 和 NUC 验收|
|GitHub 与开发工具|保留保存视图、工作流、作业、日志、终端与资源管理。大规模分页、限流组合、真实账号发 Issue、真实 CLI 升级不作为本轮门槛|
|提供方差异|按主机会话能力显示选项。真实账号全模型、全部额度、审批模式和不可用动作排列不逐一写入，不以 CLI 探测推断支持|
|外部条件|生产 APNs、生产环境配置、TestFlight、发布均未授权。相机与新系统权限只能在设备上按授权边界检查。后续 Alpha-Climber 试用不启动|

如需重新验收，须重新核对有线隧道、证书和签名。使用独立 QA 与 Runner，不覆盖正式 App。先读本文最新阶段及[推送说明](iphone-push.md)。旧脚本中的历史目录、IP、令牌和进程号不得直接复用。

### 2026-12-13 新机验收

以 `dev/junzerg` 上 `2ecede5` 为起点，已验证包含冻结提交 `21a5ed8`。按机主最新指示改为纯 USB。设备控制走有线 XCTest，QA 的固定证书 HTTPS 走 USB 专用转发，两端只监听回环地址。Mac 到 NUC 走 SSH。六组真实会话的读写、历史、工具、重连、配置和 Git 均已核验。详细结果及截图见[验收矩阵](iphone-acceptance.md#device-20261213)。独立 QA 没有推送授权，不能计入 APNs 实投。

解锁后复用原签名包，会话管理、完整对话和问答审批全部通过。两组主机和九组隔离场景的 16 张真机截图已与 USB 测试附件核对。本轮 QA、Runner、13 台临时模拟器、临时服务、转发、测试目录与密钥已清理。正式 Splash 0.1.0（构建 1）的安装 URL 与版本均未改变。未部署或发布。

新 Mac 使用 Xcode 27.2 和 Node 24。Mac 首次使用 codex-acp 时下载超时，预先在临时 npm 缓存安装仓库指定的版本后恢复。NUC 在独立目录用冻结源代码和前端产物构建 headless server，使用单独的 CARGO_HOME 和临时解包的 libssl-dev，未更换日常服务。重跑时每组 fixture 都要使用独立地址或全新的应用容器。同一地址和会话 ID 会恢复此前草稿，清空偏好设置不会清除磁盘草稿。

纯 USB 的临时工程使用独立 QA 包名、签名和证书，不进入发行工程。在 QA 内为回环 HTTPS 客户端和来自 USB 的连接各建本机监听器，按主机槽位配对双向 TCP 流。Mac 上的 libusbmuxd 2.1.1 使用 `iproxy -l` 选择已确认的有线设备，源地址仅限回环。Mac 的测试桥接器从本机预建 USB 连接，将对应流交给证书固定的 HTTPS 服务，NUC 端只使用 SSH 本地转发。禁止把局域网访问或只有控制面走线的运行记为纯 USB 成绩。

减少钥匙串授权次数的做法是先用 `CODE_SIGNING_ALLOWED=NO` 确认测试工程编译，再对 QA 和 Runner 做一次签名构建。保持工程和证书不变，通过 `xcodebuild test-without-building` 及每次运行的测试环境参数切换场景。未修改钥匙串权限。临时工程、证书和设备参数不入库，后续需重新生成。仓库中的原生测试修正了系统照片菜单标识缺失、切换主机后项目点击坐标无效和 Goal 保存按钮尚不可点的问题。

### 旧机冻结后验收记录

- 机主已更新本线程 Goal。冻结检查以 [71 项基线](iphone-web-baseline.txt)为准，新增 Web 命令不再扩项。
- 后台 iPhone 17 Pro 的 command1 用 68.231 秒通过工具输出测试。展开 320 行结果，分别复制输出和命令记录，用模拟器剪贴板对照全文。
- run-GUdEWh 在后台通过 GitHub 全流程，主用例 172.224 秒，另有三个 Diff 用例通过。隔离 Web 客户端抢先修改保存的视图，手机拒绝过期删除，刷新可见最新名称。用本地 gh 替身发布测试 Issue，从 PR 浏览主机目录并添加 Garden Demo，确认解除手动关联后仍有 Calculator Demo，选择 Claude Code 后核对未发送草稿。未访问真实 GitHub 仓库。桌面与 Web 的 GitHub 专项 31 通过，1 跳过。
- run-6RcTnU 在后台通过图片恢复，主用例 79.405 秒。先拒绝发送，再丢失确认并重试，核对服务重启前后单条投递和另一客户端的两项审批结果。下载先返回 HTML，重试核对同一会话和附件，预览合成 JPEG，下拉退出系统预览后核对分享按钮可点并返回。未对外分享。图片内容是此前模拟器的文件页截图。专项运行跳过独立网关用例，此前 run-o1OV7b 包含网关。
- 独立 QA 和 Runner 已完成 arm64 构建与签名预检。仅在回环地址验证了固定证书的 HTTPS、历史、连续两次发送、流式输出与停止，临时密钥已清理。NUC 的三个隔离项目文件均在。以上均不计入本轮 USB 成绩。

本轮后台收尾时，日志记录的 67 个临时模拟器 UUID 均已从设备列表消失，未启动 Simulator.app，验收端口无监听。README 的 178 张 iPhone 图均有文件。独立无推送 QA 与 Runner 按最新测试代码再次签名通过。00:33 仍未检测到有线 iPhone 15 Pro，本轮 USB 待验，未安装应用。

以下路径仅作旧机历史记录，换机后不可复用。旧流程先检查 target/iphone-next/qa/route.py 的实时结果，重新生成专用证书并构建，verify.py before 通过后才能进入验收。当前六组会话使用 target/iphone-parity/q 指向的隔离目录和对应 live-usb.sh，先核对脚本、临时主机路径与端口。此目录取代下文旧矩阵目录。检查两端重连、配置、历史、工具及 Diff，再运行独立 fixture。完成后检查两端临时进程、测试令牌、隧道、证书和 QA 应用清理，核对正式版版本。禁止使用旧设备标识或旧隧道地址。

## 此前版本记录

MacBook 已上线原生项目、会话、对话和文字发送接口。项目到原生对话、实时回复和文字发送通过隔离自动测试，TestFlight 内测包也已通过签名校验。机主已完成真机验收，TestFlight 内部分发已完成。 [整体设计](iphone-app-plan.md) · [仓库指令](../AGENTS.md)

- 阶段 0 已落地。旧网页壳退出 iOS 工程，SwiftUI 启动骨架、签名配置、共享 scheme、资产和后台测试流程可复用。
- 阶段 0 实测通过 `just ios-test`、`just frontend`、`just check` 和 `e2e` 目录下的 `npm run check`。原生启动测试确认没有 WebView，结果在 `target/ios-test-results/run-FkCAgJ/Splash.xcresult`。临时模拟器已回收，本阶段使用的是后台模拟器。
- 旧版真机测试已经证明从手机到公网网关再到 MacBook 工作台可达。桌面网关的 MacBook 标签使用 macOS。
- 直连使用现有 `POST /login` 和只读 `GET /__mobile/v1/projects`。Tinyauth 路径通过系统浏览器交换主机限定的网关凭据，再用主机 token 授权读取相同的项目接口。项目行用系统导航进入会话列表，调用 `GET /__mobile/v1/sessions?project=…`，网关对应入口为 `/auth/sessions`。每个响应仅包含该项目未归档的会话摘要。
- 此前的直连切片在基于 `bda01de` 的隔离副本中验证，避免本地并行开发中的附件迁移和绑定影响测试。覆盖错误 token、正确 token 重试、原生项目显示、API 来源限制和主机子路径。通过 `just ios-test`、`just frontend`、`just check`、前端单测、HTTP 冒烟测试，以及 11 项 Web 登录和重连端到端测试。iPhone 17 Pro 后台模拟器已回收。结果见 `target/ios-test-results/mobile-projects-verified/Splash.xcresult` 和 README 的新截图。
- iPhone 入口已确认采用项目 → 会话 → 对话。无底部导航、默认项目、全局输入框、置顶或归档功能。颜色沿用 Splash Web 的明暗主题。
- 既有工作区可能包含其他未提交改动。开始时看 `git status --short`，保持当前任务范围。

## 阶段 1 · 网关认证

- [iOS 认证客户端](../ios/Splash/GatewayServer.swift) 校验回调 state，通过一次性证明换取限时凭据。Keychain 按规范化的 HTTPS 主机地址保存凭据。项目刷新遇到过期时返回连接页，重新打开 Tinyauth 系统认证。
- [网关协议和运行配置](../deploy/cloud-junzerg/mobile-auth.md) 记录交换、到期和撤销。认证服务放在网关的 loopback 端口，按配置查找 Host，依旧由各 Splash Server 校验各自的 token。
- 隔离环境使用实际 Tinyauth v5.2.0 和 Splash Server。HTTPS 协议验证从 `/login` 得到 Tinyauth 会话，经一次性交接读取了真实 fixture 项目 `Gateway Calculator`，撤销后返回 401。生产 Nginx 示例只更新了配置文件。本地 XCTest 使用 Node HTTPS 测试代理。
- iPhone 17 Pro 的 iOS 26.5 验证了直连和密码网关登录。iOS 26.2 后台模拟器通过直连错误 token 重试，以及网关密码加 TOTP 登录、项目读取、Keychain 重启恢复和 15 秒到期后的再次 TOTP 登录。最终结果见 `target/ios-test-results/run-W25byO/Splash.xcresult`，实拍见 [README 截图](../README.md#screenshots)。本任务创建的后台模拟器均已删除，`xcrun simctl list devices booted` 已核对为空。
- `just frontend`、`just check`、前端 33 项单测、HTTP 冒烟测试及网关协议测试均通过。针对隔离 Splash Server 的 15 项 Web 登录、连接及重连测试通过。全量 `just e2e` 为 339 通过、13 跳过、3 失败，失败集中在桌面和 Web 的终端布局恢复及 Review 文件树。用同一 Web 二进制和不含该认证改动的测试代码复测，终端布局失败可重现，Review 文件树失败会在桌面或 Web 间出现。
- 会话联调从只读 `list_sessions` 开始。随后验证会话快照、事件游标和断网恢复时的主机与会话状态。NUC 和 Go Rich 的移动路由待各主机部署后再启用。

## 2026-12-11 · 真机调试

- 已用现有 Apple Development 签名从当前工作区构建 Debug 版，通过 USB 配对的 iPhone 15 Pro 安装并启动。已通过 `devicectl` 确认 Splash 在手机上运行。
- 机主批准部署到真实环境后，已关闭局域网测试网关。在公网 Nginx 添加 MacBook 专用的四条移动认证路由，启用 loopback 上的 `splash-mobile-auth.service`。公网已验证 Tinyauth 登录跳转保留交换参数，未登录的项目请求返回 401。Nginx 原配置保存在 `/opt/splash-mobile-auth/nginx-before.conf`。
- 以线上现有 MacBook 构建的源码和前端资产为基线，仅加入移动只读项目接口。候选通过隔离 HTTP 冒烟测试和网关协议测试，部署重启后在本机使用既有授权读取项目，返回 HTTP 200 和两个项目。旧二进制备份为 `~/.local/bin/splash-server.rollback-native.tk1_ygvd`。
- 已把显示预设主机的 Debug 版安装到配对的 iPhone 15 Pro。机主选择 **MacBook** 并完成 Tinyauth 登录，App 返回项目列表。连接页通过 **Connect directly** 打开直连地址。
- iOS 26.2 的两项原生测试验证了预设选择、无地址输入、不可用主机、直连回归和过期重登。结果见 `target/ios-test-results/run-Yk4eoR/Splash.xcresult`，临时模拟器已删除。连接页和过期页截图已更新。

## 2026-12-11 · 会话续期与主机 token

- 新版已安装并启动到配对的 iPhone 15 Pro。已验证的主机 token 按主机保存在 Keychain，原生会话到期或切换主机后仍可使用。连接页提供清除操作，主机拒绝 token 时自动清除。
- 隔离原生测试通过直连和 TOTP 登录、会话到期、进程重启后免输 token 重登以及手动清除。结果见 `target/ios-test-results/run-9P2fRn/Splash.xcresult`，后台设备已回收。网关协议测试和单独运行的 15 项 Web 登录与重连测试通过。`just ios-test` 和 `just e2e` 的前置 Web 构建遇到并行改动中的 `ContextRing.svelte` 错误，`just check` 遇到并行 Rust 格式错误，因此原生测试使用已验证的独立 Splash Server 二进制直接运行。
- 机主明确批准后，已上线原生会话的 30 天滚动闲置期。项目读取成功时顺延，上游 Tinyauth 到期时仍需重新登录。只重启了原生认证服务，现有 iPhone 网关会话因此失效一次。已验证公网未登录项目请求返回 401、登录跳转保留交换参数，以及网页入口可达。线上 `mobile-auth.mjs` 的 SHA-256 为 `b55197b8fd5b2fafa6e65bdb177c0376e3625246c98323cc46b6ce3b1456f3fc`。上一版本脚本备份为 `/opt/splash-mobile-auth/mobile-auth.before-renewal.nhHlee.mjs`。
- 机主在 iPhone 15 Pro 完成公网登录后，核对真机 **Projects** 页面和 **MacBook** 主机标签。屏幕上的两个项目均与 MacBook 授权接口一致。Tinyauth 密码和 TOTP 请求均返回 200。续期逻辑通过隔离时钟测试，真机画面仅临时用于核对。

## Codex 会话参考

已从实体 iPhone 观察会话默认态、右上菜单、活动展开态和中文键盘打开后的输入区。展开耗时行后，进度消息和工具分组在原会话按顺序出现，工具分组还能打开明细。菜单保留在同项目新建、重命名、复制 ID、更改和文件入口，去掉置顶与归档。编辑时输入区展开，发送按钮在键盘上方，前一条回复末尾仍可见。本次未发送任务，运行中输入区、队列与权限仍需用 Splash fixture 验证。仅记录操作和状态，临时参考截图已清理。

## 阶段 2 · 项目内的只读会话列表

- 项目行显示展开箭头，点击后通过 SwiftUI 系统导航进入该项目的会话列表。返回时沿用原项目列表。会话行显示标题、代理和运行状态，对话内容将在会话快照阶段接上。
- iOS 26.2 后台模拟器的隔离直连测试通过，覆盖打开项目和仅显示本项目未归档会话。结果见 `target/ios-test-results/run-OC15h7/Splash.xcresult`。临时模拟器已删除，`xcrun simctl list devices booted` 已核对为空。返回并切换项目曾通过，后续运行对系统返回按钮或第二个项目的点击不稳定。真机仍需核对返回、切换项目和长列表滚动位置。见 [项目入口](../screenshots/ios/ios-direct-projects.png) 和 [会话列表](../screenshots/ios/ios-project-sessions.png)。
- `just check`、前端构建与单测、HTTP 冒烟、网关协议测试和 11 项 Web 连接与重连测试通过。本阶段未运行原生 TOTP 路径测试，公网网关和实体 iPhone 均待更新后验收。

## 2026-12-12 · 原生对话、实时更新与发送

- SwiftUI 会话页支持历史消息、折叠活动、工具输入输出、运行状态、输入框和发送。连接中断时保留已加载的历史和草稿，恢复后继续同步。未确认送达的消息保留草稿，先刷新历史，重发需要明确操作。权限和问题卡本阶段显示状态，处理动作、新建和重命名仍在设计待办。
- `GET /__mobile/v1/conversation` 按会话长轮询，使用服务端实例和已确认的历史前缀校验续接。重启或旧历史变化时返回全量快照。`POST /__mobile/v1/prompt` 使用同一会话的 Agent，运行忙碌时使用现有排队逻辑。直连和网关都使用现有授权边界。
- `just check`、前端构建和单测、HTTP 冒烟、网关协议测试、完整 `just e2e` 已通过，桌面与 Web 共 376 通过、13 跳过。开发版和 Release 候选服务均通过移动 API 的重启全量对齐、发送入账一次和流式回复验证。可用 `node --experimental-strip-types e2e/scripts/test-ios.ts --api-only` 单独重跑移动 API 检查。
- iOS 26.2 原生直连测试通过，覆盖选择项目和会话、加载历史、活动展开、输入和收到新的合成回复。最新结果见 `target/ios-test-results/run-S9Msfl/Splash.xcresult`，包含调整后的状态文字、对比度和输入提示。本阶段尝试的原生 Tinyauth 运行卡在模拟器启动，网关协议用独立测试通过。所有后台测试设备已回收。见 [README 截图](../README.md#screenshots)。
- `SPLASH_IOS_ADAPTIVE=1` 额外验证 iOS 26.2 的深色模式、辅助功能中等字号和长项目名。会话状态保持可见，输入框可见。结果见 `target/ios-test-results/run-Ew138Y/Splash.xcresult` 和 [深色大字号截图](../screenshots/ios/ios-conversation-dark-large-text.png)。临时模拟器已回收。
- 使用隔离 HTTPS 入口、真实 Tinyauth v5.2.0 和实际 Splash Server 跑通密码加 TOTP、原生凭据交换、项目内会话读取、发送入账一次和回复长轮询。脚本与日志分别在 `target/iphone-gateway-validation/live.mts` 和 `/tmp/splash-iphone-goal-live-gateway.log`，测试服务已关闭。
- iPhone 15 Pro 曾安装独立的 Splash QA，连接带固定证书的隔离 MacBook 服务。机主报告看到了回复并能返回两层，隔离服务未记录来自手机的新消息。原生模拟器和隔离服务测试已独立确认新消息发送，新版公网真机仍需复核。隔离服务已关闭，Splash QA 已卸载，正式 Splash 已确认仍在。
- iOS Release 归档 `target/ios-testflight.HwxL46/Splash-reviewed.xcarchive` 已通过签名校验，版本 `0.1.0 (1)`。机主登录 Xcode 后，成功导出 `export-reviewed/Splash.ipa`，确认为 TestFlight Internal Only、分发签名且不可调试。`UploadOptions.plist` 已用于上传该归档。
- 经机主批准，MacBook 空闲时更新 Splash Server 和公网原生网关。首轮网关在监听前触发健康检查，两端已自动回退。第二轮等待端口后切换成功。授权 MacBook 会话列表返回 200，公网登录返回 200，新会话、对话和发送路由拒绝未登录请求（401）。回滚备份见 MacBook 的 `~/.local/bin/splash-server.before-iphone.lNtxrU` 及网关的 `/opt/splash-mobile-auth/rollout.jqqXiR`。
- 已从 `Splash-reviewed.xcarchive` 安装并启动正式验收版，保留旧版 Splash 的应用数据。机主解锁并重新插线后，重启 Mac 当前用户的 CoreDeviceService 恢复了卡住的连接。公网验收使用 `splash-online-activity.rxQfsL` 中的 `Synthetic online activity check`，本地 `target/ios-testflight.HwxL46/verify-public-acceptance.py` 只核对这条测试会话的验收标记、回复和完成状态。
- USB 真机 XCTest 从正式 Splash 打开指定的公网测试会话，发送了一个合成算术提示。MacBook 记录了恰好一条该提示、Agent 回复和完成事件。结果见 `target/ios-testflight.HwxL46/physical-xctest.8PVcKA/PublicAcceptance.xcresult`。真机 XCTest Runner 已卸载，设备上只保留正式 Splash。
- `SPLASH_IOS_RECONNECT=1` 的后台 iOS 测试在键盘打开后停止隔离服务，验证历史和草稿可见、发送禁用。重启服务后原草稿仍在，发送恢复且收到新回复。结果见 `target/ios-test-results/run-kaLJsk/Splash.xcresult` 和 [断线截图](../screenshots/ios/ios-conversation-reconnecting.png)。
- `SPLASH_IOS_LONG_PROJECTS=1` 的后台 iOS 测试在包含 22 个合成项目的列表中滚动、打开项目并返回，核对所选项目仍在原来位置。结果见 `target/ios-test-results/run-J29kLf/Splash.xcresult`。两项测试的后台模拟器都已删除。
- 隔离 iOS 26.2 原生网关测试通过 TOTP、过期重登与凭据恢复，见 `target/ios-test-results/run-sPStaf/Splash.xcresult`。同轮直连测试出现键盘聚焦不稳定，改为 XCTest 确认键盘出现后再输入。复跑的直连发送和回复已通过，见 `target/ios-test-results/run-v4Pogf/Splash.xcresult`。测试模拟器已回收。

## 2026-12-12 · 阶段 4 内部分发完成

- 机主手动发送后收到 7，返回再打开会话确认消息与回复仍在，随后批准上传。再次核对 `xcrun simctl list devices booted`，无运行中的模拟器。
- App Store Connect 中 Splash 已被占用，登记为 Splash Workbench（6846335851），手机仍显示 Splash。使用上述归档执行 `xcodebuild -exportArchive` 成功。该构建仅使用 Apple 系统加密，在加密问卷选择“不属于上述的任意一种算法”。
- TestFlight 显示 iOS `0.1.0 (1)` 内部构建正在测试。Splash Owner 组仅有账户持有人一人，状态为已邀请，尚未确认安装。未开启自动分发，后续版本验收后手动添加。未分发给外部测试员，未提交公开上架。

## 2026-12-12 · 对话体验第一版

- 继续使用项目 → 会话 → 对话。SwiftUI 的 [ReplyMarkdown](../ios/Splash/ReplyMarkdown.swift) 处理标题、列表、引用、行内格式和围栏代码，提供常用语法轻量着色与代码、原回复复制。着色仅用于展示，超大代码块回退为纯文本。
- [ConversationView](../ios/Splash/ConversationView.swift) 按回合收起进度、计划和工具，摘要显示服务端总耗时和工具数，工具可二次展开查看输入输出。保留最后一条回答和独立请求卡，过滤内部思考和未知事件。iOS 18 以上按滚动阶段跟随，iOS 17 的手势回退未实测。输入框最多六行。运行中有草稿时仍可排队。
- 修改 [移动 HTTP 接口](../src/server.rs) 和 [网关](../deploy/cloud-junzerg/mobile-auth.mjs)，新增可选能力 can_cancel 与 POST cancel，复用 Sessions::cancel 暂停队列。未变更 Elyra 命令或共享绑定。旧服务不显示停止。上线需同步服务、移动网关及 Nginx 路由，本轮没有部署。
- 已通过 just frontend、just check、前端 33 项单测、网关协议测试、HTTP 冒烟、e2e 类型与测试标识检查。just e2e 首轮 369 通过、13 跳过、7 失败，随后在 e2e 目录执行 npx playwright test --last-failed --workers=1 全部 7 项通过。日志在 target/phone-round/。移动隔离 API 验证重启、发送、流式事件、闲置拒绝停止、恰好一次取消和 cancelled 结束。
- 后台 iPhone 17 Pro / iOS 26.2 的 XCTest 见 target/ios-test-results/ 下的 run-LOWdbL（主流程）、run-SUKjfj（深色大字）、run-ypLnFn（隔离服务断线、草稿和重连）。这些运行复用同一台临时模拟器，测试间卸载重装，结束后已关机删除。真实截图见 [README](../README.md#screenshots)。本轮没有重跑 Tinyauth 原生登录和中文输入法。
- 最终 SPLASH_IOS_RUNTIME=26.2 just ios-test 在全新后台设备通过，结果 target/ios-test-results/run-oL1Po1/Splash.xcresult。验证了复制反馈、工具详情、键盘上方两行草稿、流式跟随、上翻后可见行位置、跳转与停止状态。核对 simctl，无运行或遗留的本轮设备。

### USB 真机验收已通过

- iPhone 15 Pro，iOS 27.2.1。devicectl 核对 USB 连接并安装独立签名 Splash QA，xcodebuild test-without-building 执行 ConnectTests.testConnectAndLoadProjects，1 项通过、0 失败，57.349 秒。结果在 target/phone-round/run.iF951b/Device.xcresult，同目录 proxy.log 记录两次发送、一次取消，均为 204。见 [真机截图](../README.md#screenshots)。
- 局域网直连未到达 Mac，成功路径为 USB 调试隧道上的隔离 HTTPS 服务。QA 专用副本固定临时证书并预填测试地址及凭据。正式工程不含这些配置。复测时需重新获取当前隧道地址、生成有效测试证书并重建 QA。对话和 Markdown 源文件已与工作区逐字节比对一致。
- 验证项目和会话导航、代码复制反馈、活动与工具展开、两行输入增长、发送和回复、流式跟随、上翻期间可见行位置、回到底部及主动停止。修复了复制反馈已出现后测试再次等待导致的误报。真机显示中文九宫格，XCTest 输入合成英文，未验证拼音候选。未验收公网或真机手输登录。
- 已卸载独立 QA 和 Runner，devicectl 确认正式 Splash 0.1.0 (1) 保留。隔离服务关闭，模拟器为空。本轮无线上部署、无 TestFlight 上传，下一步等待机主体验反馈。

## 每次交接更新

保留当前阶段和下一项工作。交回前更新以下内容，要能让下一个会话直接操作：

- **本次改动**及关键文件。记录重要的设计或协议决定。
- **实测证据**。列出运行命令、结果、截图或测试结果位置。注明模拟器清理情况及真机验证范围。
- **待办与阻塞**。写明下一会话的入口、需要的凭据或用户参与，以及通过条件。

## 2026-12-12 · 日常开发基线

已核对未提交的对话第一版、Rust Sessions、Web 绑定和网关转发范围，见[验收矩阵](iphone-acceptance.md)。本机 just 位于 /tmp/splash-just-1.40.0，开工时无启动的模拟器。先接入项目与会话命令，再验证写入、审阅和通知。上一版 USB 证据不覆盖本轮。

### A / D · 首次接入

src/server/mobile.rs 以枚举限定 action 请求，复用同一个 Hub；网关固定转发 action。Operations.swift、Review.swift 接入项目概览、新建/历史、搜索、文件和 Git。隔离 API 测试通过项目、Agent、文件与路径越界用例。首轮 run-Xppxee 的新建按钮被系统保存密码弹窗遮挡，已回收设备。针对令牌调整自动填充并复测中。尚未完成全部验收。

### B / C · 草稿、附件和投递

Drafts.swift 用文件保护保存按主机和会话区分的草稿及附件。deliver 接口使用 SQLite 预留请求 ID 与内容摘要，成功后确认，服务端中途退出的请求保留未知状态。修正 SQLite 整数解码后，隔离测试通过重复提交、修改内容冲突、中文多行和附件排队、移动、编辑、过期编辑令牌、撤回、暂停及重启后重试。Decisions.swift 接入问题、审批与配置，尚待补齐设备验证。iOS 26.2 run-x6bqXY 的直连 XCTest 通过新建面板、文件预览、对话、流式阅读和停止，模拟器已删除。此轮测试早于多主机及通知修改。

### A / E · 主机恢复与通知

- 直连与网关按规范化地址独立存入设备专用 Keychain，Hosts 支持切换和移除。run-YCSnmi 中 Tinyauth TOTP、Keychain 重启、后台过期、重登和移除通过（84.585 秒）。此前 run-kimLrG 发现移除当前主机时 SwiftUI 侧滑列表崩溃，改用滚动视图和独立确认。此轮直连被系统密码提示阻塞，已补测试处理并复跑。设备已删除。
- [APNs 配置](iphone-push.md) 记录环境和签名。Node ES256 签名、载荷最小化和网关范围测试通过。独立 QA 针对通配描述文件构建时 Xcode 明确报告缺少 Push Notifications、aps-environment。仅移除隔离 QA 副本中的 entitlement 后 build-for-testing 成功，正式工程保留。未修改 Apple 后台或线上服务。未验证真实 APNs。
- target/iphone-next/qa/prepare.py 生成独立签名和 HTTPS fixture 副本，用 127.0.0.1 预检固定临时证书、两次发送、流式和取消通过。USB 时需重新查隧道地址、生成临时证书与重建。不能把本机预检记为真机结果。
- just check、just frontend、前端 33 项、HTTP 冒烟通过。just e2e --workers=3 共 377 通过、13 跳过、1 失败，进入 e2e 执行 npx playwright test --last-failed --workers=1 后该桌面 GitHub Actions 用例通过。新增 --api-only 场景验证添加项目、Git Diff、新建、问答、跨会话审批拒绝、重复处理、历史预览与恢复。

### B / C / D · 后台 XCTest 扩展验收

2026-12-12 在 iOS 26.2 的临时 iPhone 上跑通深色和辅助字号、服务停启期间离线提示及多行草稿保留、问答单多选、允许和拒绝两次请求、查找并预览恢复历史。run-iHQgyN 为决策和恢复的通过记录。历史 fixture 需要真实存在的 src 子目录，测试按需创建。长会话增加 400 轮，共 1,205 个条目，验证初始末尾、上翻及回到底部。首次相册选择在系统控件上失败，后续验证见下文。测试中的真实渲染见 README。

隔离 API 回读三种配置并验证转向成功和结果未知重试均只调用一次 Agent。推送测试收集模拟提供者的 5 条事件，核对主机、项目、会话、待处理类型和完成次数。真实 Apple 投递仍须签名、授权和服务端密钥。并行工作正在修改 ACP Goal、Web 和绑定，勿在 iPhone 工作中还原它们。

### A / B / E · 项目、输入与通知回归

- run-uBFiJo 直连完整路径通过，含流式上翻保持阅读位置、管理队列、停止、请求和历史恢复。run-juumau 新增项目并在会话长按菜单重命名后搜索通过。run-f4v76w 长列表返回位置通过。系统的密码保存确认需要在滚动之前处理。
- run-5VjMXi 使用 simctl push 冷启动，发现异步通知回调在 UIKit 更新状态快照时触发主线程断言。改为显式 completion handler，在 MainActor 更新路由和结束回调。重复验证时请使用独立设备，不向个人设备发测试通知。
- 配置 fixture 增加模型、推理强度、权限模式和公开计划；API 验证通过。Mac 本地服务端 HTTP、前端 33 项、网关及 APNs 两项、just check、just frontend 再次通过。QA 预检改为原子替换独立二进制文件，避免在同一 inode 上覆盖签名程序。

- run-WBqEbX 通过相册选择、附件和多行草稿重启恢复、移除、切换系统键盘、拼音逐键输入及选词。输入法首次引导需要先关闭。
- run-vQcgW6 修复后通过授权、终止应用、系统注入通知、点击横幅、冷启动及目标会话断言。该批设备已删除，确认未遗留已启动的模拟器。此结果不等于实际 APNs 投递。
- 独立 QA 使用开发签名，固定临时 HTTPS 证书，核验主 App 与 Runner 的两个独立 ID。127.0.0.1 的完整 QA 预检通过队列、Git、两次发送、停止、提问、两次审批、恢复历史。真机验证需重新取得 USB 地址并重签构建。

### F · 集成验证

`SPLASH_IOS_RUNTIME=26.2 SPLASH_IOS_TINYAUTH=/tmp/splash-tinyauth-native just ios-test` 在 run-CeYXey 通过全部两个 XCTest，直连 160.028 秒，网关 84.721 秒，零跳过。验证独立 Git 变更清单、计划展开、队列操作、TOTP、Keychain、后台过期重新认证、两台主机项目共存、移除网关后再次打开原直连。24 张 XCTest 附件已逐张检查，更新 README 的 iPhone 图库。所有本轮临时模拟器均已删除，Simulator.app 未运行。最后一次 API 和 e2e 类型检查通过。真机和真实 APNs 结果另计。

### USB 接入前的记录

16:13 新加坡时间，devicectl 连续检查未发现 iPhone 15 Pro 的有线调试隧道。未安装 QA，未触碰正式 App。预检临时服务已关闭，临时私钥和证书已清理。本轮真机结果仍待验收，不能沿用上轮通过记录。

机主连接解锁后，使用本机忽略目录 `target/iphone-next/qa` 的 route.py 重新确认有线隧道，prepare.py 以当前 Mac 隧道地址和 `--no-push` 重新签发临时证书。用 build.sh 重建、verify.py before 校验 QA 身份和正式版基线，再以设备标识运行 usb.sh。即使失败也需执行 verify.py after 并复核设备应用及服务。检查 Device.xcresult、更新图库，再清理临时证书、设备标识和地址。禁止复制设备信息或密钥到仓库。

### 补充验收 · 失败恢复、隔离和推送

- 在独立回环代理中首次拒绝投递，随后让真实服务接受写入再丢弃成功响应。run-jgmxUG 的 XCTest 验证草稿保留、另一客户端处理两次审批、手机恢复可操作状态并按原请求 ID 重试。服务端最终仅一条对应用户消息。
- run-Vuv6Y8 使用两套独立 World、数据库及令牌。两个会话都叫 fixture-calculator。跨主机令牌被拒绝，手机在两个项目之间来回切换后各自保留草稿。
- npm run check 已纳入 APNs 签名和本地 HTTP/2 传输测试。真实 worker 向回环服务器发送三类事件，首条返回 410 后继续后续两条。未联系 Apple。核查本机安装的正式 Bundle ID 描述文件和匹配的通配描述文件，两者均无 aps-environment。未改开发者账户。
- run-ZwgxI0 使用系统选择的照片重复投递恢复测试。run-s9B7UL 再次执行 `SPLASH_IOS_RUNTIME=26.2 SPLASH_IOS_RECOVERY_MEDIA=1 just ios-test`，XCTest 主用例 63.739 秒通过，未设置 Tinyauth，网关用例跳过。服务端重启前后分别读取会话，确认相同投递仅一条用户消息、一张 Photo-1.jpg、两项处理结果。npm run check 五项通过。两台临时模拟器均已删除并复核。已把拒绝和未确认两种状态加入 README 图库。
- 16:25 再次检查 USB 状态，设备仍无可用有线隧道。此时尚无本轮真机结果。

### 2026-12-12 USB 真机验收

- iPhone 15 Pro，iOS 27.2.1。用 devicectl 重新核对 USB 隧道，对临时证书做校验。独立开发签名的 Splash QA 和 Runner 用 xcodebuild 驱动，连接固定证书的临时 HTTPS 服务。仅 QA 副本对隧道禁用系统代理、预填隔离令牌并去掉推送 entitlement。合成 Calculator Demo、隔离数据目录和录制的 fixture Agent，未接入个人会话。
- 初次连接受代理影响，覆盖安装还会保留上一次的草稿。随后每轮先清理 QA。XCTest 有多次系统横幅干扰和一次自动锁屏。调整了页面切换等待、按行标识进入会话，以及键盘和工具栏可用性检查。仅重试进入页面，不重发提交。
- 独立历史恢复测试通过，43.240 秒。查找、预览、恢复后检查输入框和服务端会话读取，人工检查恢复后的四条历史消息。证据保存在本机 target/iphone-next/qa/run.00bbin/Device.xcresult。README 的真机图来自多轮 XCTest，仅裁去系统状态栏及边缘。
- 16:58 新加坡时间，最终连贯的 USB 直连 XCTest 通过，165.101 秒，结果包 target/iphone-next/qa/run.RNBTKM/Device.xcresult。项目 → 会话 → 代码与工具 → 文件、Diff 和独立变更列表 → 多行发送、流式接收 → 追加、查看、移除队列项 → 停止（手机停止标记及服务端 cancel 204）→ 新建会话回答单选及多选 → 再次新建并查看计划、允许一次、拒绝 → 查找、预览和恢复历史。最终 QA 脚本对文件菜单和返回导航额外等待，略过了开头重复的新建预览，该面板已在独立恢复测试中覆盖。
- 结束时 devicectl 复核 QA 和 Runner 均不存在，正式 App 版本与验收前相同，为 0.1.0（1）。隔离服务退出，4797 无监听，临时令牌、私钥、证书、设备标识文件和隧道地址文件已清除。Simulator.app 未运行。README 共 52 张 iOS 图，其中 17 张来自本轮真机。
- 真实 APNs 仍缺启用 Push 的签名描述文件和提供者密钥。系统相机未拍摄。其他场景按验收矩阵区分后台和 USB 覆盖。本次没有上传、发布、部署或改动线上服务。

### 2026-12-12 真机参考后的交互迭代

- 在本机 splash 项目用手机新建独立只读会话，本机核对 8 轮完成。用真机观察输入、运行、排队、工具和文件审阅。图册仅本地保存，不归入 Splash 产品截图。
- 首轮实现对话内排队与居中跳转。run-xRajmi 已显示待发气泡，流式更新期间系统菜单的编辑按钮未通过 XCTest，已改为由消息 ID 绑定的弹出面板。模拟器已删除。
- 第二轮加入可展开的输入栏、服务端设置、连续工具分组与文件审阅分段。隔离 API 用例和 e2e 类型检查通过。迭代期间 USB 验收记录仅适用于前版。
- run-pU6MjY 实测目录展开、切换已修改和所有文件、保留展开、过滤、文件内容和 Diff，通过后再次点会话菜单里的变更，XCTest 提示不可点。临时设备已删除。调整为核验变更页分段选中，避免把菜单存在当成已打开。
- 审阅差异加入行号，先去除首尾公共行，大范围变更超过比较上限时改为分别显示前后版本。Swift 独立校验 1089 组输入、4001 行文件、中文及末尾换行；新增 ReviewDiffTests。just check、前端 34 项、网关 3 项、服务端 HTTP 通过。隔离回环 HTTPS 预检 run.ZkMpKt 通过，临时密钥已删除。
- run-gh3lpV 卡在 CoreSimulator 的 host_support_mig_launch_app，未进入 XCTest。已中止本次本地测试并验证设备删除。just e2e --workers=3 共 401 项，384 通过，13 跳过，4 项桌面失败。退出本次模拟器后用 npx playwright test --last-failed --workers=1 重跑，4 项全通过。
- run-O4CMxZ 直连 250.993 秒通过，ReviewDiffTests 两项通过，网关未启用。覆盖分段切换、过滤、行号 Diff、连续工具组、跟进消息弹出操作与编辑令牌、取消编辑、移除和停止、配置回读 High、问答与审批、历史恢复。22 张截图已检查，图库更新，真机旧版标注。run-AqITVA 输入专项 75.848 秒通过，检查照片、重启后的附件草稿、中文拼音“你好”。两台临时设备均已删除。
- run-HQy2FS 辅助字号测试被系统密码保存提示挡住。已在会话列表再次检查、等待“暂不”可点后关闭。run-N87UYE 长历史 400 轮、1,206 条通过，已更新截图。run-tosw09 带照片的拒绝及未确认投递恢复通过，另一客户端先处理允许和拒绝。服务重启前后均只有一条用户消息和一张 Photo-1.jpg，截图中的 Continue 是模拟器键盘初次使用提示。这三台临时设备已删除。回复渲染增加 Markdown 表格，保留不完整行原文，超出屏幕可横滑。
- run-IVwFbK 重测辅助字号与深色通过，63.369 秒。最终 `SPLASH_IOS_RUNTIME=26.2 SPLASH_IOS_TINYAUTH=/tmp/splash-tinyauth-native just ios-test` 在 run-rW2iNC 通过 4 项，零跳过。直连 200.505 秒，Tinyauth 登录与凭据过期恢复 85.012 秒，另有两项 Diff 测试。逐张核对 28 张附件。项目页截图有系统弹窗，图库沿用未遮挡的项目图。README 共 56 张 iOS 图，17 张为交互细化前真机图。此次 10 台临时设备均已复核删除，Simulator.app 关闭。
- 18:08 核对 devicectl，iPhone 有线调试隧道不可用。已在 target/iphone-next/qa/accept-refined.sh 准备独立验收及退出清理流程，等待有线设备。证书只在重新获取当前隧道后生成。
- 18:09 再次用最终代码在隔离回环服务 run.PthKMh 核对 HTTPS 证书及消息、队列、审阅、决策和历史流程。独立 Splash QA 与 Runner 已成功构建，两个签名及 bundle ID 验证通过。回环临时服务关闭，密钥和证书删除。此时尚未发现手机 USB 隧道，未安装本轮 QA。

## 2026-12-12 18:15 交互细化后 USB 回归

- 重新确认 USB 隧道、HTTPS 证书、独立签名和标识。refined1 在 iPhone 15 Pro、iOS 27.2.1 完成 testConnectAndLoadProjects，197.360 秒，xcresult 1 通过、0 失败、0 跳过，停止请求 204。仅 QA 副本预填隔离连接参数并绕过系统代理，使用合成数据与录制响应。详见[真机操作记录](iphone-acceptance.md)。
- 已卸载 QA 和 Runner，核实正式 App 版本未变。临时服务、密钥、证书和连接参数均已清理，4797 无监听。无已启动模拟器，Simulator.app 关闭。
- 已检查本轮 20 张 XCTest 附件。README 中 60 张 iOS 图均可定位，21 张真机图中仅恢复后的会话沿用前轮。输入设置图裁到面板，排除系统横幅。
- 新增 scripts/check_ios_push.py，脚本测试 4 项通过。本轮无推送 QA 签名缺少 aps-environment，描述文件未启用推送，当前环境缺少五项 SPLASH_APNS 配置。需 QA 专用显式 App ID、推送开发描述文件和安全保管的提供者配置，再执行[推送验收](iphone-push.md)。未上传、部署或发布。

## 2026-12-12 18:27 通知冷启动与前台跨主机

- 在原有授权与冷启动测试中保留首次通知的主机路由。用两台隔离服务创建相同会话 ID、不同标题和草稿。停留在第二台的会话时，点按第一台的系统横幅，断言标题及草稿均属于第一台。
- run-2niBuA 遇到延迟的系统密码提示，run-gieJ8N 的主机按钮命中坐标为 (-1, -1)。调整测试的弹窗处理和点击坐标后，SPLASH_IOS_RUNTIME=26.2 SPLASH_IOS_PUSH=1 SPLASH_IOS_ISOLATION=1 just ios-test 在 run-2oCpkc 通过。直连 110.597 秒，另两项 Diff 通过，网关专项未启用。三台临时模拟器均已复核删除，Simulator.app 未启动。README 增加两张注入通知后的运行图，62 张 iOS 图链接均已核对。
- 此处使用 simctl push。本机五份描述文件均不匹配 QA 的显式开发推送签名。当前环境仍缺少提供者配置。Apple 网络投递及实机令牌轮换、退订尚未验证。

## 2026-12-12 Apple 沙盒配置

- 已在原签名团队为独立的 `no.helgesverre.splash.ios.acceptance` 注册显式 App ID 并启用 Push Notifications。专用 APNs 密钥仅授权这一个主题和 Sandbox 环境。密钥及五项提供者配置保存在仓库外的用户私有目录，仅在启动隔离验收服务时加载。正式 App ID 和生产服务未修改。
- Xcode 自动签名已为 Splash QA 取得开发推送描述文件。真机 build-for-testing 和 scripts/check_ios_push.py 均通过。Apple 沙盒端点 TLS 协商 h2 成功。之前工作区的调试二进制缺少移动通知接口，已从当前源码重建服务端及 fake-acp 并单独留存验收副本。
- 回环 run.D1mygJ 已通过真实 HTTPS 注册、任务完成、提问、审批和退订检查。此处截取提供者输入，仅记录事件类型，未联系 Apple 投递。真机专用脚本为本机 target/iphone-next/qa/accept-apns.sh，参数为未使用的 apns 加序号。运行前重新核对有线隧道、解锁状态和签名。此脚本使用独立 QA 副本，不在主工程加入任何测试凭据。

## 2026-12-12 18:46 Apple 沙盒真机通过

- apns1 的 Device.xcresult 显示 XCTest 1 通过、0 失败、0 跳过，100.003 秒。真机授权后两个偏好均登记。XCTest 关闭应用后点开完成横幅，再从前台分别点开提问和审批横幅。三个目标页面均已核验，关闭订阅后隔离库中设备记录为零。详见[验收矩阵](iphone-acceptance.md)。
- 已卸载独立 QA 和 Runner，正式应用版本未变。服务已关闭，4797 无监听，临时 HTTPS 密钥、证书、连接参数和登录令牌已移除。未修改正式签名或线上服务。保留专用沙盒密钥和私有环境配置，勿放入仓库。
- README 已加入四张本轮真机截图。跨主机通知用模拟器验证，Apple 设备令牌轮换未实测。未发布或上传。

## 2026-12-12 Mac 与 NUC 六组真实 Agent

- 在两台主机上分别以独立端口、SPLASH_DATA_DIR、合成 Git 项目启动本轮 Rust 服务端。NUC 使用 SSH 本地转发，无需更改线上服务。NUC 默认 Cargo git 缓存不可写，临时目录复用已有只读下载缓存和 OpenSSL 开发库，使用 cargo build --offline --locked --no-default-features --bin splash-server。未安装系统软件。
- 六次会话创建和第一轮随机值读取走移动 API。第二轮编写 result.py 由 iOS 26.2 后台 XCTest 操作，Mac 105.746 秒、NUC 101.066 秒。核对实际工具执行、六份文件和 Git 变更。会话列表增加 Agent 显示名称和全名搜索，输入设置和决策卡标明 Agent。针对真实 Antigravity 单处替换请求，严格匹配 Path、Target 和 Replacement 字符串，展示前后片段并保留原文。其他输入继续按原样展示。修复后的复测 Mac 125.623 秒、NUC 123.023 秒，包含 Mac 单次授权和两端三组 Diff。见[实录](iphone-acceptance.md#live-matrix)。
- 供复测的 XCTest 使用 TEST_RUNNER_SPLASH_IOS_MATRIX（Mac 或 NUC）、TEST_RUNNER_SPLASH_IOS_MATRIX_AGENTS（Codex,Antigravity,Claude）和每个项目对应的 TEST_RUNNER_SPLASH_IOS_EXPECT_ 加名称，默认只读。仅对本机回环的合成项目明确设 TEST_RUNNER_SPLASH_IOS_MATRIX_WRITE=1 时发修改请求，TEST_RUNNER_SPLASH_IOS_MATRIX_REVIEW=1 时验证结果。TEST_RUNNER_SPLASH_IOS_MATRIX_APPROVE_PATH 必须是已核实的合成路径，只有三个特定字段及旧值、新值都匹配时才在 Antigravity 用例允许一次。常规 just ios-test 不连真实 Agent。
- 真实队列追加测试覆盖同一 UUID 重发、上移、编辑、撤回和停止。NUC Codex 在撤回前合并派发了两条消息，原先服务端仍返回成功。已在队列锁内按 ID 查找并移除，若已派发或被另一端移除则返回 404。对话级错误提示可在行移除后显示。重建 Mac 和 NUC 后均实测 Codex 真正派发一次且再次撤回被拒，停止后暂停、编辑排序和撤回验证通过。移动 API 回归亦通过。
- 后台矩阵模拟器已删除。两端临时服务及 SSH 转发关闭。为后续 USB 验收保留隔离数据和独立二进制。Mac 目录由本机 target/ios-six/m 指向，NUC 为 /tmp/splash-ios-qa.qoZQ0Hg2。NUC 临时构建缓存已清理。重启前确认两个目录属于本轮测试，检查 49831 和 49832 未被占用。Mac 用 bash target/ios-six/host 传入 Mac 临时目录、Mac、49831，NUC 使用其目录里的 host 脚本传入目录、NUC、49832，仅通过 SSH 回环转发。target/ios-six/bridge.mjs 将 49841 和 49842 分别转发到两个隔离服务，回环 HTTPS 预检已成功读取全部六个项目。USB 仍须现查隧道，生成新证书和独立 QA 构建；不得复用临时凭据或修改正式应用。尚未对本轮六组执行 USB。

### 队列修复后的回归

- run-euW3JZ 常规 iOS 直连、Tinyauth 和两项 Diff 共 4 项通过。加入撤回失败提示后，SPLASH_IOS_RUNTIME=26.2 SPLASH_IOS_TINYAUTH=/tmp/splash-tinyauth-native SPLASH_IOS_QUEUE_RACE=1 just ios-test 在 run-TAGsUi 再次通过 4 项，无跳过。直连 208.506 秒、网关 84.118 秒。代理让另一客户端先撤回，再转发原请求，队列行消失后仍能读到失败提示。已核对矩阵设备和两次回归设备均被删除，Simulator.app 未启动。
- just check、just frontend、移动 API、前端 Node 34 项以及服务端 HTTP 检查通过。just e2e --workers=2 共 414 项，400 通过，13 跳过，桌面无命令 Agent 的斜杠菜单测试在等待应用根节点时超时。单独重跑通过。撤回修复后重新构建并运行桌面和 Web 队列与附件专项，18 项全过。
- [验收矩阵](iphone-acceptance.md#live-matrix)链接六组项目、对话、输入配置、Diff 和真实审批。README 补充六组设置、审批及并发撤回等缩略图。此次没有连接或操作用户 iPhone，没有发布、部署或上传。USB 六组仍待机主回来后另行验收。

## 2026-12-12 六组真实 Agent 扩展复验

- 见[验收表和实录](iphone-acceptance.md#live-matrix)。在两个隔离服务各用新的 data-more 存储。通过 XCTest 在 iPhone 17 Pro 后台模拟器创建六个会话，选择 Agent、发送首条请求并确认列表上的 Agent。新增环境开关 TEST_RUNNER_SPLASH_IOS_MATRIX_NEW=1，仅配合回环矩阵和已核实的合成项目使用。此开关会创建真实会话并发送一条只读请求。常规 ios-test 不启用它。
- Mac 三组 XCTest 用时 101.451 秒，NUC 三组 108.898 秒。README 和验收表补了六张原生新建页，截图均经过检查。移动 API 核对读取的随机码、推理选项切换与还原、文本附件、重复发送、转向与转向回复，以及导入上轮合成历史后继续使用。按旧 QA 库记录的 Agent 会话 ID 和项目路径双重匹配后才预览，未用个人历史。
- 两端 Antigravity 都把带空格的已选目录报告为含 %20 的路径，导致原本存在的会话无法恢复。发现和刷新时仅将与当前项目精确匹配的编码形式还原为项目路径，保留已存在的字面路径。补充有空格、中文、其他目录和同名编码目录的单测。双端恢复、续聊实测通过。
- Mac Antigravity 重启后缺一条已显示的普通提问，SQLite 索引跳过了 9。不能从现存记录确认当时写失败的具体原因。通过测试库触发器拒绝用户消息写入，复现普通文本仍被接纳的问题。现在普通和排队文本沿用附件的提交路径，提交失败不会交给 Agent。自动化验证第一次失败、库中无消息、撤销故障后重试只写一条。移动 API 也核对重启后两轮用户原文。新版本在两端六个恢复的历史会话各续聊并转向一次，服务重启后重放原请求，核对完整消息类型顺序及两条用户原文各一次。未修改之前的缺行样本。
- just check 130 项通过，just frontend、前端 Node 34 项、服务端 HTTP 和移动 API 专项通过。just e2e --workers=2 共 414 项，400 通过、13 跳过、Web GitHub Actions 加载中间态一次超时。最终服务端改动后桌面和 Web 串行专项 29 通过，GitHub 已通过，另有 Web 附件一次在等待应用根节点超时。两项各串行重跑三次，6/6 通过。没有将两次首次超时计为首轮通过。

### 下一次 USB 一次连接验收

- 后台只预编译了独立 QA 的通用 iOS arm64 目标。已校验 QA 与 Runner 的签名及标识，回环证书下测试 fixture 的 HTTPS 初始历史、发送两次、流式和停止。原六个项目经两个 HTTPS 端口读取和核对成功。未操作用户手机。
- 机主回来并确认接好 USB 后，用 target/iphone-next/qa/route.py 重新获取有线隧道。按照前一节重启两端 host，用原 data 保持每个项目一个会话，避免把 data-more 的多条会话带入单会话复验。临时 NUC token 从其隔离 data/server.token 复制到 target/ios-six/nuc.token，设置 umask 077。先跑 target/ios-six/smoke 核对。不能复用预编译时的回环 pin。
- 令 q=target/iphone-next/qa，d=target/ios-six。依次运行 python3 "$q/prepare.py" "$(cat "$q/tunnel")" --no-push、python3 "$d/prepare-matrix.py" "$(cat "$q/tunnel")"、bash "$q/build.sh" 和 python3 "$q/verify.py" before。真机 QA 拷贝只接受这次隧道的两个 HTTPS 地址，限制矩阵为只读复验，不启用真实修改或审批。仓库中的矩阵 XCTest 仍仅允许 localhost。
- bash "$d/usb-review" 对 Mac、NUC 分别检查三组原会话、Agent、工具、配置和 Diff。每台主机结束卸载独立 QA 再换主机。在同一连接内接着运行 bash "$q/usb.sh" "$(cat "$q/target-id")" 覆盖隔离 fixture 的输入、发送、停止、审批、问答和文件等流程。导出截图、检查结果和异常后以 python3 "$q/finish.py" 移除 QA、Runner 和临时证书并确认正式 App 版本不变。中断同样要清理。核对两端进程可执行路径再回收临时服务、SSH 转发与 token。本轮脚本仅做构建与预检，尚无 USB 六组结果。不要部署或上传。

### 本轮后台回归收尾

首次 run-XZcYxL 的直连测试在从 Changed 返回 All files 时失败。XCTest 日志给出的点击位置为 (-1, -1)。改为等待变更行出现，再按屏幕中分段控件的实际位置切换，仍断言展开的子文件可见。最终 run-WK3hap 使用 SPLASH_IOS_RUNTIME=26.2、SPLASH_IOS_TINYAUTH=/tmp/splash-tinyauth-native 和 SPLASH_IOS_QUEUE_RACE=1 运行 just ios-test。直连 210.276 秒、网关 83.469 秒和两项 Diff 共 4/4 通过，无跳过。核实本轮三个模拟器均已删除，Simulator.app 未启动。两台临时服务、SSH 转发与 HTTPS 桥已关闭，临时密钥和本地 token 副本已清理，NUC 临时编译缓存已删除。保留两端隔离目录和二进制供 USB 复测。未部署、未发布、未上传。

## 2026-12-12 扩大到 Web 全量功能

沿用同一线程与已有成果。按[新增对照表](iphone-acceptance.md#web-parity)继续。原六组验证不代表 Web 功能全量通过。当前移动对话快照尚未带出 goal 和 goal_actions，移动 Action 也没有目标控制或升级操作。先从 Goal 和 Plan 的数据同步、按能力控制及回归开始。验收前重新比对 Web 最新变更，继续遵守隔离测试、一次 USB 验收和不发布约束。

### 2026-12-12 Web 对齐第一批

- Goal、实时计划和账户用量已接入原生会话。后台 iOS 26.2 的 SPLASH_IOS_GOAL=1 通过，检查[目标摘要](../screenshots/ios/ios-goal-active.png)、[详情](../screenshots/ios/ios-goal-details.png)和[编辑](../screenshots/ios/ios-goal-edit.png)。重拍避开了首次键盘引导，纠正了测试输入的插入位置。API 还验证过时编辑、缺少暂停能力和错误参数。
- Hosts → Agents 支持检查、探测、启动参数、单项和批量升级、已连接会话及空闲断开。SPLASH_IOS_AGENTS=1 最终 run-pZAzoW 通过，已核对[升级后版本](../screenshots/ios/ios-agent-updated.png)。首次密码弹窗影响测试，已处理并重拍。升级失败重试、忙碌拒绝和过期版本另有 API 测试。所有版本与额度为隔离测试数据，未更新本人 CLI。
- 工作区原件与会话附件走受限 GET 下载。API 覆盖跨会话、路径越界和歧义参数。主机目录浏览与项目移除复用服务端能力，API 已验证错误路径、路径不匹配、移除后磁盘文件仍在。移动接口有新增，尚未部署。六组真实 Agent 的旧测试不能覆盖本批新增能力。

### Web 对齐第二批 · 项目与历史

后台 iOS 26.2 直连与 Tinyauth 主流程 run-Wn4rkh 均通过，分别耗时 212.694 与 83.804 秒，覆盖文件下载、队列冲突、审批和网关过期恢复。SPLASH_IOS_LIBRARY=1 的 run-OSS86v 验证浏览、添加、移除、重命名、按标题和正文搜索以及跳转；搜索限制为当前项目，排除归档、thought 和 think 类型工具。SPLASH_IOS_LIFECYCLE=1 的直连测试用时 93.146 秒，完成恢复、刷新和生成审阅分叉草稿。API 另验父会话不受子会话两种删除影响、过期原生 ID 被拒和仍连接时禁止移除。

两轮桌面和 Web 全套分别 399 通过 13 跳过 2 失败、400 通过 13 跳过 1 失败。三次均在应用加载前等 app 元素 10 秒超时，两条 Web 重连用例单独通过且在第二轮通过，桌面 refusal 用例另行连续 3 次通过。不能记为两次完整绿灯。补测工作区附加目录触发多个 fake-acp 进程向相同审计文件并发分段写 JSON，改为先序列化整行再追加并等新会话就绪。移动 API 复跑通过，已验证 session/new 真实参数。

### Web 对齐第三批 · 待办、资源和工作区

- SPLASH_IOS_ATTENTION=1，run-USlRq9 通过。预检发送会把同一会话的失败提醒改为审阅，已用单独失败会话。调整按钮布局及触控定位后，确认[待办分组](../screenshots/ios/ios-attention.png)、忽略和跳到[对应的变更](../screenshots/ios/ios-attention-changes.png)。此前一个并发测试因 Xcode 构建数据库锁而退出，改为串行。
- SPLASH_IOS_AGENTS=1 SPLASH_IOS_RESOURCES=1，run-2KyWek 通过。检查隔离升级、技能、命令详情和 MCP。首次定位使用独立变量名失败，系统实际将字段名和值合为一个标签。修正后重拍。接口拒绝读取不在文档范围内的配置文件，测试验证响应中不含合成环境变量值。
- SPLASH_IOS_FOLDERS=1，run-krdrWT 通过。新会话提交多个工作区路径的入口与 Git 分支、变更列表。测试另用服务端检查 ACP 收到附加路径及错误路径被拒。未连接真实 GitHub 拉取请求。
- 最新代码基线 d2c9576 加工作区。新增 `node e2e/scripts/check-iphone-parity.mjs` 对照绑定与[验收矩阵](iphone-acceptance.md#web-parity)。70 个绑定都有记录，状态不同。后续仍须检查 UI 行为与未接入的命令。测试数据均在临时工作区，未部署，未触发 USB。

### Web 对齐第四批 · 设置与回归

SPLASH_IOS_PREFERENCES=1，run-PFGdiq，直连 58.201 秒。用户在[初始设置](../screenshots/ios/ios-preferences.png)切换[深色并增大一级字号](../screenshots/ios/ios-preferences-dark.png)，改变隔离主机的 Git 默认值，返回创建会话时验证[已选新建工作树](../screenshots/ios/ios-new-session-defaults.png)。测试为自动化操作。未选默认项目，非 Git 项目沿用原地运行。API 验证主机设置只允许指定键和值，标准 UI 测试在合成主机上显式选择原地运行。

2026-12-12 工作区 d2c9576。just check 的 130 项、just frontend、app 的 34 项 Node 测试、HTTP 的启动鉴权和子路径测试、e2e 类型和测试 ID 检查、5 项辅助及网关测试、移动 API 全套通过。绑定追踪检查已接入 test-ios.ts。桌面和 Web 两次整套的超时记录保留在上方。后续增加的资源、设置与目录由专项验证覆盖，未在最新改动后重新跑完整桌面和 Web 全套。最后一次 SwiftUI 调整还增加了断开连接时关闭项目添加与待办弹层，需在下一轮连同跨主机回归。

下阶段优先处理 ReviewPanel 和 TranscriptFind 的操作、消息与工具细节、工作区动态刷新，再处理终端、诊断、GitHub 与设置剩余差异。最新代码仍需真实主机组合验证，集中 USB 之前先检查所有差异。未发布、未部署或上传 TestFlight。

### 对话审阅与反馈

iOS 26.2 后台直连 SPLASH_IOS_REVIEW=1，run-AR2xLz 通过。[本轮审阅](../screenshots/ios/ios-turn-review.png)检查逐文件 Diff、最新回复、[工具失败输出](../screenshots/ios/ios-review-errors.png)及确认。隔离代理第一次[拒绝反馈](../screenshots/ios/ios-review-rejected.png)，第二次丢弃成功响应，随后由用户界面的[检查投递](../screenshots/ios/ios-review-unknown.png)以原请求 ID 恢复。测试在服务重启前后都只找到一条反馈。该轮合成项目只有一个修改文件，多文件前后切换需补测。

### 工作区实时刷新

SPLASH_IOS_WATCH=1，run-QRhL73 直连 225.477 秒通过，含前台[打开的文件](../screenshots/ios/ios-live-file.png)、[变更](../screenshots/ios/ios-live-diff.png)、[主机还原后的变更](../screenshots/ios/ios-live-restored.png)，随后跑完整个对话、排队、审批和历史流程。API 使用两个独立订阅 ID，注销一个后另一个继续收到更新。首次取消后立即断开 Agent 的接口测试遇到合法的忙碌拒绝，现先等待目录报告所有连接空闲。重启后的监听与诊断请求会先初始化会话索引。

d2c9576 工作区，just e2e --workers=2 --retries=1 共 414 项，398 首轮通过、3 重试通过、13 跳过。Web goal.spec.ts 的 11、69 行及 history.spec.ts 的 97 行另起单 worker 禁用重试复测，3 项均通过。此轮 Web 全套启动于添加移动诊断前。未改生产服务。

### 对话内查找

SPLASH_IOS_LONG_HISTORY=1 SPLASH_IOS_FIND=1，run-5FdhTQ 直连 77.017 秒通过。从[第一处](../screenshots/ios/ios-find-first.png)向前跳到 400，再回到 1，检索[跨粗体的第 217 条](../screenshots/ios/ios-find-inline.png)，自动展开[工具命令](../screenshots/ios/ios-find-tool.png)，退出后检查草稿。复测曾遇到键盘展开时菜单命中点在屏幕外，已等待按钮可点击再按位置操作。

### 终端与诊断

SPLASH_IOS_TERMINAL=1 SPLASH_IOS_RPC=1，run-ests0L，直连 118.267 秒通过。在隔离 Bash 中[输入命令](../screenshots/ios/ios-shell.png)、[重新连接读取输出](../screenshots/ios/ios-shell-reattached.png)、[确认并结束进程](../screenshots/ios/ios-shell-end.png)，然后发送合成提示并在[诊断](../screenshots/ios/ios-protocol.png)中关闭跟随，按方法[筛选并展开](../screenshots/ios/ios-protocol-filter.png)。带键盘的截图选自前一次同一页面的运行，最终运行中系统键盘教学遮住键区。API 验证实际 PTY 尺寸、隔离、旧连接拒绝。诊断的载荷过滤和未知字段有 Rust 单元测试，接口测试验证跨会话游标与重启清空。

SwiftTerm 固定在 1.11.2 的提交 b1262db5，保留 SwiftPM 锁文件和许可。1.16.0 要求本机缺少的 Metal 编译组件。模拟器测试只构建活动架构，避免测试时 SwiftPM 只输出 arm64 模块而主目标同时寻找 x86_64。终端稳定光标和空闲轮询修正前，XCTest 等候空闲超过一分钟，已中止并回收那台临时模拟器。设备须使用新依赖重新编译独立 QA。未验证 Windows 终端、全屏终端程序、复杂输入法或跨网络高速输入。

### GitHub 和会话库的接口验证

隔离脚本同时启用 e2e/fakes/gh 和本地 bareRemote，用测试 PR 7 的 Git 引用验证工作树。移动 API 全套通过，覆盖仓库、检索、四类 feed、讨论、项目关联与解除、离线创建测试 Issue、偏好冲突拒绝、Actions 工作流、运行、作业、日志和失效日志。未使用真实 GitHub 凭据或发送真实请求。后续加入 host_info 与跨项目会话库，接口全套再次通过。跨项目搜索使用单独的移动端可见性过滤，不能直接返回 Web 端未过滤的全文索引。

### GitHub、关于和跨项目检索

iOS 26.2，SPLASH_IOS_GITHUB=1，run-KVsXNa 通过。检查了[仓库范围](../screenshots/ios/ios-github-filters.png)、[失败作业](../screenshots/ios/ios-github-jobs.png)、日志纯文本和过滤。[预览](../screenshots/ios/ios-github-compose.png)后取消，再次打开保留草稿，确认只提交到本地 gh 测试替身。查看[PR 讨论](../screenshots/ios/ios-github-pr.png)，选择 Claude Code，进入 PR 工作树，验证输入框有链接且没有自动发送。未验证真实 GitHub 登录、网络限流及多端保存视图合并。

SPLASH_IOS_PREFERENCES=1 SPLASH_IOS_HOST_LIBRARY=1，run-pliKuk 通过，81.337 秒。检查主机信息及 SwiftTerm 许可入口、深色与字号 +1、跨项目选择和检索正文后打开对应消息。截图检查发现历史测试种子的 Unix 时间戳 1 使测试会话显示 56 年前，改成相对测试时间一小时前，重跑截图。

### 多文件复测

run-ZM7aqv，SPLASH_IOS_REVIEW=1，已通过。审阅两处变更，切换到第二个文件并返回，展开失败工具后确认已审阅。反馈明确拒绝时可以修订重发，接收后丢失响应时复用原请求核实。服务重启后脚本独立核验只有一次投递。更新了[审阅](../screenshots/ios/ios-turn-review.png)和[多文件](../screenshots/ios/ios-review-all-files.png)等截图。

run-Ica7PG 重测通过，75.457 秒。已检查相对时间、[项目选择](../screenshots/ios/ios-library-projects.png)、[正文命中](../screenshots/ios/ios-library-match.png)和[跳转后的回复](../screenshots/ios/ios-library-jump.png)，替换深色设置截图。仅使用测试主机目录。

### 对齐复核与复测配置

run-geqqw2，SPLASH_IOS_AGENTS=1 SPLASH_IOS_BATCH=1。隔离 Codex 与 Claude Code 两个测试 npm 包完成批量更新，保存参数后重新打开详情检查一致。接口验证参数首尾空白、读取和清空。对照 AgentsOverview.svelte 后进一步收紧批量资格，安装器没有明确更新时只保留单项检查。补充 SPLASH_IOS_BUSY=1 的忙碌跳转、停止、空闲断开和更新流程。

run-AysCht 在目标恢复后缺少停止按钮。合成会话的身份为 Claude，src/acp/actor.rs 只处理 Codex 的自主 threadStatus 事件。续跑测试改为 Codex 身份及对应 fixture。服务端能力限制保持不变。SPLASH_IOS_DIAGRAM=1 测试有效和无效 Mermaid 围栏，SPLASH_IOS_CONTINUATION=1 测试追加澄清。GitHub 视图新增原 ID 更新和另存，纳入 SPLASH_IOS_GITHUB=1。

NUC 重启后旧验收目录已消失，新建独立目录，离线编译 Linux x86_64 无桌面版。只复制构建缓存，在临时目录使用已有 OpenSSL 开发库。新建三个合成仓库，真实 Agent 均读对随机值且没有编辑。首次界面验证在输入临时令牌前因焦点失败。Mac 复用隔离项目和测试库备份。服务重启时历史与 Diff 可见，已停止会话不提供模型配置，需要明确重连。增加 TEST_RUNNER_SPLASH_IOS_MATRIX_RECONNECT=1，仅限已鉴别的测试主机与合成会话。

### 设备构建与工作区

通用 iOS arm64 独立 QA 与 Runner 的 build-for-testing 及 codesign --verify --deep --strict 通过。预检使用临时回环证书，无推送，未访问手机。确认应用包内包含 SwiftTerm 和 Mermaid 许可证及 mermaid.min.js。target/iphone-next/qa/prepare.py 增加离线资源复制，target/ios-six/prepare-matrix.py 仅替换矩阵自己的回环限制。最终须用当次隧道和证书重建。预检后已修改会话管理和文件预览。

Mac 真实 Codex 复测中服务端已空闲，管理页仍停留在 Starting。现在等待握手期间每秒重新检查，切走取消，收到会话状态变化同步刷新。批量升级第二轮成功安装两个测试包，随后被系统延迟出现的保存密码提示遮挡。调整 XCTest 等待和关闭时机。

工作区文件增加图片预览、切换尺寸和文件大小。像素解码最长边限制 3072，动画只预览首帧。原始文件仍可下载。工具位置保留主机路径和一基行号。测试使用仓库现有的 Splash 图标，API 已核对返回字节。just check 131 项通过。just e2e --workers=2 --retries=1，401 项通过，13 项跳过，未触发重试。此轮套件构建在新增图片与行号测试之前。

### GitHub 保存视图与 Linux 复验

run-rQVEhE，111.575 秒通过。测试[保存视图](../screenshots/ios/ios-github-views.png)、修改原名、确认没有旧副本、删除并恢复自定义筛选，再完成离线 Actions、Issue 和 PR 工作会话。仅测试另存入口显示。新增 Codex 移动 API 续跑用例已通过，检查阻塞、追加澄清、运行中允许取消、拒绝旧请求、完成且保留一个用户提示和两个轮次。

NUC 第二次模拟器运行 113.683 秒通过，覆盖三组真实读取、工具、设置和修改提交。因提前创建了目录，原脚本跳过 Git 初始化。逐个核对三款 Agent 真实写入的 result.py 为 42 后才建立临时基线，通过移动 API 各发一条修改指令。三个会话完成，逐项核对唯一变更文件、差异从 42 到 43 及当前文件与新版本一致。输入设置截图和旧六组证据分开保存。复查这三个项目时需设置 TEST_RUNNER_SPLASH_IOS_MATRIX_REVISION=1，旧 Mac 项目的期望仍为 0 到 42。常规模拟器不触发真实 Agent 请求。

### 更新与启动配置复测

run-kr77YI，SPLASH_IOS_AGENTS=1 SPLASH_IOS_BATCH=1，在主机检测后[确认版本](../screenshots/ios/ios-agents-confirm.png)、[核对升级结果](../screenshots/ios/ios-agents-updated.png)、保存并重新查看[参数](../screenshots/ios/ios-agent-arguments.png)，77.295 秒通过。三项 Diff 单测通过，包含不同长度替换段、两侧行号和显示完整文件。未升级用户 CLI。

run-AysCht 之后的组合复测已确认阻塞目标可发起独立运行并切换至完成。LazyVStack 回收上方历史行使可访问树里的用户消息数从 2 变成 1，不能据此判断重复发送。改用带认证的隔离控制接口核对最终目标、完整用户消息和实际写入 Agent 的请求数。初次有效图表和无效源码回退均出现，有效图因初始视口偏小，正在重拍。

### 直连与网关联测

run-o1OV7b，SPLASH_IOS_RUNTIME=26.2 SPLASH_IOS_TINYAUTH=/tmp/splash-tinyauth-native SPLASH_IOS_QUEUE_RACE=1 SPLASH_IOS_WATCH=1 just ios-test，5 项全部通过，零跳过。直连 237.673 秒，Tinyauth 登录、TOTP、令牌过期与重新连接 84.198 秒，另有三个 Diff 用例。检查并更新新建页、[可用性](../screenshots/ios/ios-agent-readiness.png)、图片预览、[并排比较](../screenshots/ios/ios-diff-split.png)、[指定行](../screenshots/ios/ios-source-position.png)、文件与队列竞争截图。图标使用现有应用资源。移动 API 新增工作树冲突回归，已验证其他客户端重连后拒绝旧强制删除及文件保留。重测 34 个前端单元测试及 HTTP 两组检查均通过。当前 QA 通用 iOS 设备包重新构建和签名检查通过，仍须按当次隧道重建。

### Mac 三组重连

隔离主机重启后经真实客户端“管理会话”逐一重新连接，Codex、Antigravity、Claude Code 均恢复至 Ready。模拟器 XCTest 170.881 秒通过，对照了三组历史回复、展开工具、变更、连接和输入选项。Mac 与 NUC 六份运行中的会话快照对照见[矩阵](iphone-acceptance.md#再次核对的六组真实会话)。测试服务已结束，未触碰正式数据库。真实主机上没有运行 CLI 升级。

### 升级前查看连接

iOS 26.2 模拟器，SPLASH_IOS_AGENTS=1 SPLASH_IOS_BUSY=1 just ios-test 直连 74.283 秒通过。从 Agent 详情进入工作会话，停止后返回，确认断开空闲会话，再检查及升级隔离的测试包。已核对四张截图并更新 README。首次受键盘遮挡影响，调整测试中密文输入的点击位置后通过。

### NUC 三组二次变更与 GitHub 并发

模拟器 XCTest 134.337 秒通过。NUC 重启后使用三个全新目录，第一次写入 42 后建立 Git 基线，第二次分别更新到 43。已复核三份文件、差异、活动、会话和设置，更新[六组对照](iphone-acceptance.md#再次核对的六组真实会话)。已核实临时服务可执行路径，关闭 NUC 测试实例与 SSH 转发，清理两端的测试令牌，两个本地端口无监听。保留隔离测试目录供 USB 复用。

e2e 的 npm run check 与移动 API 通过，新增保存视图并发写入、旧删除冲突、工作流过滤与历史作业校验。当前用户界面的 Actions 请求在切换工作流后丢弃已取消响应，切换运行尝试后按请求和选择校验归属。

### 阻塞目标与离线图表复测

SPLASH_IOS_CONTINUATION=1 SPLASH_IOS_DIAGRAM=1 just ios-test，iOS 26.2 后台直连 70.870 秒通过。隔离控制端检查两条用户消息、更新后完整目标、一次 session/prompt 和最终完成状态。已检查阻塞、澄清、运行和完成四张截图。图表视口修正后正常利用可用宽度，源码切换和错误回退通过。六张截图已加入 README。

### 历史并发与构建复验

已测旧历史标识刷新与分叉失败，另一端重连后刷新、分叉与删除原生历史均返回 409。未断开连接或删除历史，正常断开后原流程通过。e2e 的 npm run check、移动 API 与 just ios-build 通过。含最新 Actions 选择校验的独立 QA 和 Runner 使用回环证书重新 build-for-testing，并分别通过严格签名验证。本次未安装或推送。

### 另一端编辑已暂停目标

SPLASH_IOS_GOAL=1 just ios-test，后台直连 99.341 秒通过。测试端使用独立请求改写已暂停目标，正在编辑的手机保留原草稿并禁用保存。加载最新内容、再编辑保存、恢复和清除成功。截图见[交接矩阵](iphone-acceptance.md)。Actions 首次扩展复测通过，检查截图后细化历史尝试中的最新结果标签，独立 QA 与 Runner 已再次通过通用设备构建和签名检查。

### Actions 历史尝试验收

run-sS1vfE，SPLASH_IOS_GITHUB=1 just ios-test，直连 131.894 秒通过。隔离 gh 返回两次尝试，选择 CI 后过滤 Release，核对第一次与最新作业互不混用。选择历史记录时注明顶栏为最新结果。复测保存视图、日志、Issue 和 PR 草稿均通过。三张截图已检查并同步至 README，未访问真实 GitHub 仓库。对照本阶段日志共 53 个临时模拟器均已删除，无启动设备或 Simulator.app 进程，测试端口 49831、49832 无监听。README 与两份交接文档的 iOS 图片链接均存在。下阶段持续核对前端交互、真实跨客户端同步、历史冲突提示与不同主机 Shell，集中 USB 验收尚未执行。

### 历史冲突恢复与共享设置

SPLASH_IOS_LIFECYCLE=1 just ios-test，iOS 26.2 直连 94.257 秒通过。隔离代理在 SwiftUI 刷新历史前让第二客户端真实重连。手机收到拒绝后撤下旧操作，显示错误和重新加载入口。首次 AX 标签断言未通过，明确错误文本的无障碍标签后重新验证。载入连接状态后已禁用刷新，断开后刷新成功，分叉审阅保留未发送草稿。已更新截图。

新增 compare_set_setting，重新执行 just codegen。Web GitHub 保存视图、收件箱及移动端共用 SQLite 原子条件写入，原 set_setting 继续可用。just check 132 项、34 个前端单测、HTTP 服务与移动 API 测试通过。Playwright 单测验证旧网页删除不覆盖移动端改名，刷新后重新选择并删除，旧移动记录再写入收到 409。

### Linux 主机终端

使用同一 NUC 测试二进制与隔离数据库临时副本，HOME 和数据目录均新建，分别启动 Bash 和 /bin/sh。移动 API 已验证读写、尺寸 29 × 83、合成 Codex 目录 result.py、重连保留输出、重开后旧关闭令牌无效。首次无间隔轮询在输出到达前结束，调整为间隔 100 毫秒后两种 Shell 均通过。子进程已退出，临时副本自动回收。此轮 Linux 为接口证据，未验证 Windows。Mac 侧 SPLASH_IOS_ZSH=1 的 API 套件通过。

### SwiftUI 与 Web 同时编辑保存视图

run-kRLvzj，SPLASH_IOS_GITHUB=1 SPLASH_IOS_WEB_PEER=1 just ios-test，直连 154.114 秒通过。手机保存和编辑，后台 Chromium 登录隔离主机并选择同一视图，Web 修改名称后手机提交旧删除收到拒绝。刷新后只见新名称，删除成功，继续完成 Actions 与 PR 流程。两张真实截图已复核，使用的是离线 gh 和临时仓库。

### Zsh 输入与全量回归

SPLASH_IOS_ZSH=1 SPLASH_IOS_TERMINAL=1 just ios-test，97.489 秒通过。Mac 隔离 HOME 和 ZDOTDIR，在原生终端输入命令确认 Zsh 和项目文件，收起并重新接入后核对输出，结束共享进程。已检查并链接两张实拍模拟器截图。

just e2e --workers=2 --retries=1 用时 9.7 分钟，401 直接通过、14 跳过、1 项重试后通过。新增移动路由场景仅运行于 Web。历史工作树删除确认用例首次启动显示 Elyra 默认页面，尚未进入删除操作，重试正常。随后单跑 tests/shared/history.spec.ts:524 --project=web --repeat-each=3 --workers=1 --retries=0，3 次均通过。未确认首次加载异常原因。

### GitHub 部分加载和主机路径

run-phzzZZ，SPLASH_IOS_FEEDS=1 just ios-test，直连 74.018 秒通过。延迟一组请求，检查暂停后保留数据和恢复。另一组返回 404，保留其余 14 组的 17 条结果，展开失败来源后重试，恢复成 15 组 18 条。远程搜索命中 Issue 和 PR，仓库筛选范围内批量取消和恢复选择均通过。已检查五张模拟器截图，批量选择截图顶部输入区被导航栏部分遮住，暂不加入 README。

NUC 使用新建临时目录和测试库副本，对照大小写不同的 Demo 和 demo，中文、空格和加号路径，验证浏览、父目录、添加、拒绝错误路径移除、正确移除保留磁盘文件、源文件和真实 Diff。Mac 移动 API 已增加带中文、加号、百分号和井号的二进制原件逐字节校验，并验证拒绝工作区外符号链接。

### 区分手动关联与 Git 自动识别

主机仓库列表增加兼容性字段 has_manual_links。重新生成绑定并验证移动 API，从自动识别的仓库开始，添加第二个项目手动关联，再解除手动关联，核对原项目仍在。34 个前端单元测试和两组 HTTP 测试通过。SwiftUI 从仓库详情添加主机目录后更新项目列表，解除手动关联前显示确认。首轮创建新 Issue 后 PR 已移出列表的可访问区域，增加滚动步骤复测。

### 选取消息中的部分文字

长按用户消息或助手回复后点 Select text，打开只读的原文窗口。长按文字可拖动系统手柄跨段落和代码块选择，保留 Markdown 标记。窗口固定打开时的内容，避免流式更新重置选区。Copy message 仍复制整条消息。

run-X7CjZB，iOS 26.5 后台模拟器执行 just ios-test 通过，未配置网关的测试跳过。对合成回复长按后选取 Calculator，点击系统 Copy，通过 simctl pbpaste 核对只取得该词。已检查[菜单](../screenshots/ios/ios-message-menu.png)和[选区](../screenshots/ios/ios-message-selection.png)，无启动中的模拟器。尚未在真机验收。

### 2026-12-19 · 局部复制内测准备

已获内部上传授权。当前工作区相对上次内测 01550fc 的 iOS 变化只有 ConversationView.swift。候选归档位于本机 `target/ios-testflight-selection.ujaPD9/Splash.xcarchive`，0.1.0（6），构建号待核对 App Store Connect。开发签名校验通过。Mac 锁屏时 Xcode 无法从钥匙串读取账户（-25308），分发导出失败，未上传。需解锁后核对 Xcode 账户、真机验收和线上构建号，再使用同目录的 ExportOptions.plist 和 UploadOptions.plist 进行仅限内部测试的导出、上传，检查 Splash Owner 分组。

### 2026-12-19 · 0.1.0 (6) 内测上传成功

机主确认线上最新为构建 5。解锁后重新导出成功，确认正式 Bundle ID、生产推送权限、不可调试和 TestFlight Internal Only。iPhone 15 Pro 通过 USB 运行独立离线 QA，以原版 ConversationView 加载两条合成消息。首次被系统弹窗打断，处理 QA 提示后 test.yrPEHm 真机 XCTest 36.925 秒通过，检查两张选区截图，助手和用户各选中一个词并点击 Copy。移除 QA 和 Runner 后核对正式版仍为 0.1.0 (5)。未接触个人对话。新加坡时间 11:01:29 Xcode 确认构建 6 上传成功，Apple 开始处理。当前浏览器连接不可用，尚未核实处理完成、加密问卷状态或加入 Splash Owner。请沿用此构建，不重复上传。

### 2026-12-19 · 外出时的 iPhone 迭代约定

采用[远程验收流程](iphone-app-plan.md)。Mac 后台模拟器尽量验证，Agent 复核结果与截图，按需请机主审阅。机主确认候选构建并明确同意上传后，使用 TestFlight Internal Only 进行真机反馈和多轮更新。此次约定没有授权新上传。

待验证：在 Mac 已登录并锁屏、接电且保持唤醒时，从 iPhone 的 Mac 工作台运行模拟器测试，再用已知归档仅尝试本地导出，禁止上传。记录签名和账户认证各自的结果。若再现 -25308，优先验证独立签名配置和 App Store Connect 认证。[Apple 工程师说明](https://developer.apple.com/forums/thread/724013)的登录钥匙串解锁行为针对 SSH，尚未在 Splash 共享终端验证。不要在共享终端输入个人登录密码。系统图形确认仍可能需要本人操作。本次仅更新流程，未锁屏测试、签名或分发。

### 2026-12-19 · Mac 锁屏开发实验

17:20:52–17:25:35（新加坡），接电、已登录，Mac 上的命令行启动各步骤。4 份采样日志合计 132 次均检测到锁屏，含并行阶段。Xcode 27.3，iOS 源码与 2c0610f 一致。运行中的工作树有其他端改动，未验证正式网关或机主真机到本次命令的完整路径。

- `just ios-build` 成功。`SPLASH_IOS_TERMINAL=1 SPLASH_IOS_ZSH=1 just ios-test` 在 iOS 26.5 隔离后台模拟器运行，run-aNTmmC，104.639 秒，5 通过、网关登录过期恢复未配置跳过、0 失败。合成项目中运行 zsh、读取 calculator.py、重新接入查看输出、结束 Shell。启动期间首张截图全黑，应用加载后直截与三张 XCTest 附件均正常，已复核。测试完成后无运行中的模拟器。
- 另做 generic iOS Release 本机归档，开发签名通过 codesign 严格校验。诊断目录 `target/ios-locked.oO8LJe` 中的 LockedSmoke.xcarchive 复用构建号 6，仅用于本地校验，不得发布。
- 对原构建 6 的归档使用原 ExportOptions.plist，destination=export，不带 -allowProvisioningUpdates。本地导出退出 70，Xcode 读取账户返回 -25308，随后报缺少分发签名身份。锁屏时本地可见 1 个开发身份、0 个分发身份。上次成功的分发摘要标明 Cloud Managed Apple Distribution。不能仅凭这次错误断定解锁登录钥匙串即可恢复云签名，未做同参数解锁对照。
- 下一步单独验证受支持的非交互账户认证与分发签名，先只导出，核对分发签名和内部测试标志后再决定上传。没有解锁或修改钥匙串，没有上传，不要重传构建 6。

### 2026-12-19 · 构建 6 的同参数分发对照

沿用原归档和原 ExportOptions.plist，输出到不同目录，三次均为本地 export。17:21 锁屏时立即失败（-25308）。17:34:19 开始时未检测到锁屏，17:35:37 结束时已锁屏，此次成功得到 Cloud Managed Apple Distribution 签名、仅供内部测试的 0.1.0 (6) IPA。17:36:02 重新在锁屏下启动同命令又失败（-25308）。这说明已成功发起的导出可以在锁屏后完成一次，未证明仅在启动时解锁就一定足够。没有上传新包。没有验证从共享终端解锁桌面或钥匙串。要实现仅用手机发布，仍需在 Mac 锁屏时验证非交互式 Apple 身份与签名权限。

### 2026-12-19 · 远程试用三项原生功能

- 项目默认显示最近 5 条，More 每次展开 5 条，Less 收起，搜索覆盖折叠项。支持 local_archive 的主机显示归档入口和本地副本大小。会话断开后可确认归档。主机在启动锁下复查连接，避免误停刚被其他设备重连的会话。批量清理核对项目归属、已归档状态和重复 ID，仅清理 Splash 副本。没有新增桌面命令或共享绑定类型。
- 会话菜单的 Memos 通过 OIDC 手机会话访问，支持私有创建、搜索、分页、编辑、删除、引用到未发送草稿及从已完成回复保存。需要同步部署[网关与路由](../deploy/cloud-junzerg/oidc/memos.md)。旧网关只支持 Web 接口。当前主机服务也要更新到支持 local_archive 的版本。未经机主确认未部署或重启在线服务。
- 第一次 iOS 26.5 临时设备约四分钟仍未进入 XCTest，已终止本次测试并确认设备回收。17:37:56 至 17:41:17，SPLASH_IOS_RUNTIME=26.2 SPLASH_IOS_TOOLS=1 just ios-test，run-jZ2Sv0 共 62 次采样均锁屏。5 通过、1 个独立网关登录过期测试因未配置而跳过，0 失败。使用真实隔离主机和本地模拟 Memos HTTP 接口，验证展开收起、私有创建、编辑、删除、引用、归档、取消清理及全选删除。网关鉴权由单独的合成测试验证。没有直连个人笔记，没有真机或上线网关验收。截图 7 张已复核并链接 README，未遗留启动中的模拟器。
- just frontend、just check、just ios-build、移动 API、HTTP、49 项前端和 11 项网关测试通过。just e2e --workers=2 --retries=1 共 449 首次通过，18 跳过，3 重试通过。Web projects.spec.ts:49、transcript.spec.ts:89、:105 关闭重试、单 worker 各跑两次，6 次全通过。全量测试过程中同一工作树有其他 Mac 端任务，移动归档加固后已重建并单独验证接口。仅在本机 macOS 上验证。
- 17:41:49–17:43:56 三项功能的 generic iOS Release build 和 codesign --verify --strict --deep 均通过，所有采样均锁屏。没有更改版本或生成待上传的新内测归档。17:44 再查 simctl 无运行设备。常用目录未发现现成的 App Store Connect API 密钥，未读取个人密钥。下一步先由机主确认范围并安排不影响现有任务的上线窗口，再验证分发认证和内测安装。

### 2026-12-19 · 本机签名配置位置

机主已生成团队密钥。Mac 上已创建[通用目录和本地 ID 配置](iphone-app-plan.md#app-store-connect)，配置回读成功。旧的 ~/SplashSigning 目录为空，今后使用 ~/.appstoreconnect/private_keys。交接时私钥文件尚未放入，未验证 API 认证、云签名或上传。后续先按本机配置检查文件，勿要求机主把私钥发到会话。

### 2026-12-19 · 首次锁屏 API 密钥验证

在约定目录找到私钥，已收紧至 600，目录 700。使用本机 profile 传入 Xcode 三个 authenticationKey 参数，复用原构建 6 和 destination=export，未上传。两轮采样均锁屏。第一次未开启 -allowProvisioningUpdates，应用信息 GET 成功，导出找不到可用的分发签名。第二次开启该选项，Apple 仍接受 API 身份并返回应用信息（HTTP 200），但明确拒绝云端分发签名（Cloud signing permission error），本地也没有可用的 iOS Distribution 私钥。原账户的 -25308 仍出现在日志中。构建号重复的 409 在之前成功的同参数本地导出中也有，不能据此重传或更改构建号。

无需再次索取现有密钥。需机主决定后续采用本地 Apple Distribution 签名身份配合原 API 密钥，还是单独配置具备云端分发签名权限的凭据。不要自动扩大团队授权或撤销密钥。复测先本地导出，机主明确接受新构建后才上传。

### 2026-12-19 · 新团队密钥通过锁屏云签名

新加坡时间 18:12:04–18:12:31，25 次采样均锁屏。复用原 0.1.0 (6) 归档和原 ExportOptions.plist，使用新团队密钥、三个 authenticationKey 参数和 -allowProvisioningUpdates。Apple 账户 GET 返回 200，Xcode 本地导出成功。默认登录账户仍报 -25308，未阻止使用新密钥。分发摘要为 Cloud Managed Apple Distribution。沙盒内 codesign 报信任链错误，在正常系统信任环境中复核同一 IPA，codesign --verify --deep --strict 通过。已核对 App 和团队标识、不可调试、生产推送、beta 权限和 TestFlight Internal Only。

本机保留两套配置，参见[签名配置](iphone-app-plan.md#app-store-connect)。没有上传、撤销密钥或更改版本。构建 6 已上传过，不要重传。三项新功能仍须单独确认主机及网关上线，核对线上构建号，生成新归档并按机主批准的范围执行内测上传。本次只验证锁屏导出，未验证锁屏上传和 Apple 处理结果。
