# iPhone 日常开发验收矩阵

<a id="freeze"></a>
## 2026-12-13 功能冻结与交付目标

按机主更新后的 Goal 执行。冻结基线为 d2c9576 加当时工作区，Web 侧含 71 个命令和在途 GitHub 关联修正。保留全部已实现功能。停止追踪后续 Web 新增功能。以下交付门槛取代早期全量对齐要求，下方历史章节的“部分”“尚未实现”描述对应当时证据，不自动构成交付阻塞。

|必要能力|已有证据|冻结后交付检查|
|---|---|---|
|主机与认证|隔离直连、Tinyauth、二次验证、过期重登、同会话 ID 双主机与草稿隔离|独立 QA 分别进入 Mac、NUC，核对主机、项目与会话归属|
|Agent 日常会话|[六组真实会话](#再次核对的六组真实会话)、新建、改名、搜索、历史导入、断开与恢复。模拟器验证另一端抢先重连后的冲突恢复|USB 核对六组历史、配置、工具和文件，合成数据验证新建与恢复|
|对话与可靠投递|流式跟随、取消、追加、转向、队列编辑和竞争、跨重启去重、图片和文件草稿|附件失败重试、预览返回及 320 行工具输出完整复制已通过。USB 重跑发送、队列与停止|
|权限、提问和计划|允许、拒绝、单选、多选、自由输入、其他端先处理、跨会话拒绝、Goal 澄清和冲突|USB 检查问题、审批与计划，不在真实账号上变更权限|
|长任务与重连|400 轮、服务重启、断线、前台恢复和结果未知；真机前一版已完成冷启动通知路由|核对本轮回归记录，不能自动重放未确认请求|
|文件、图片和 Git|路径与越界检查、图片预览、指定行、监听、分栏 Diff、Mac 与 NUC 文件复核|USB 核对实际文件、变更和导航，保留主机路径语义|
|推送|[Apple 沙盒](#2026-12-12-apple-沙盒真机推送)已验证三类投递、路由与退订，另有模拟器跨主机验证|检查 QA 签名和沙盒条件。明确区分此前实投和本次设备结果，禁止生产推送|
|原生体验|原生三级导航、深色大字、中文输入、长按、返回位置、系统键盘和预览|核对实际截图及真机布局，无底栏、默认项目、置顶或归档|

**阻塞交付的条件**包括上述日常流程不可用、越权访问、敏感信息或私有推理泄露、跨主机误操作、丢稿、重复投递、崩溃及重要回归。任何已实现页面发生这些问题均须修复。独立 QA 真机验收和清理必须有实际记录。未授权部署、发布或 TestFlight。

**非阻塞差异**包括 Windows 专项、桌面多标签与快捷键的逐一复刻、协议日志原始载荷、全量高级搜索组合、GitHub Actions 大规模分页与账号异常组合、每个提供方的所有权限和模型组合、真实 CLI 升级及生产 APNs 轮换。见[交接](iphone-app-handoff.md#freeze)。原始敏感协议字段继续隐藏。Alpha-Climber 仅属未来规划。

<a id="device-20261213"></a>
## 2026-12-13 冻结版 iPhone 15 Pro 验收

代码为 `21a5ed8`，新 Mac 的 `2ecede5` 仅增加换机说明。Xcode 27.2，iOS 27.2.1。按机主最后指示，只计入手机与 Mac 间控制和数据均经 USB 的结果。先前的无线及混合链路测试仅用于排错。直接访问调试隧道 IPv6 地址时 HTTPS 握手失败。最终使用以下方式验证数据路径。

- 用 `devicectl` 确认目标为有线连接的 iPhone 15 Pro。XCTest 通过该设备运行，使用同一次签名的独立 QA 和 Runner。
- QA 仅向手机回环地址发出 HTTPS 请求。临时 QA 内的 TCP 转发器将请求配对到 Mac 经 `iproxy -l` 建立的 USB 连接。限定当前设备，Mac 侧入口、TLS 服务及测试服务器均绑定 `127.0.0.1`。不使用无线回退。证书在 QA 中固定，未向系统安装根证书。
- 逐轮检查 USB 数据通道、TLS 握手、登录拒绝与成功、项目和会话读取。Mac 到 Linux NUC 仍用独立 SSH 本地转发，实际 Agent 在各自主机上运行。

独立 QA 使用单独的包名、URL scheme、钥匙串服务和临时证书。只在测试副本中为指定主机固定证书、重置测试偏好和切换自动化入口，保留正式工程的 TLS 与签名配置。登录先提交错误令牌并检查拒绝，再连接对应的隔离服务。两台主机各有三个新 Git 项目，六组都由移动 API 创建会话并发送两次请求。每个 Agent 都用工具读取了独有的随机值，然后把 `result.py` 从 `result = 0` 改成 `result = 42`。逐组检查了回复、已完成工具、两条用户消息、原文件和 Diff，Git 只有该文件变化。

Mac Codex 首次下载适配器超时。先查会话和投递记录，确认没有用户消息或已接收请求，再在隔离缓存准备 codex-acp 2.14.0 并重启测试服务。Mac Antigravity 的编辑需单次批准，核对目标文件和替换内容后通过移动 API 授予一次。未更改账号权限。

### 真机六组复测

每组在 iPhone 上打开已有会话，检查回复、展开工具、核对 Diff 的新旧两行、从会话管理重连并打开输入设置。配置项数来自重连后的移动 API。截图只选取不含私人路径或账号信息的合成项目画面。

|主机|Agent|配置项数|iPhone 15 Pro 实录|
|---|---|---:|---|
|Mac|Codex|5|[Git Diff](../screenshots/ios/ios-15pro-mac-codex-diff.png)|
|Mac|Antigravity|3|[编辑和单次批准记录](../screenshots/ios/ios-15pro-mac-antigravity-loaded.png)|
|Mac|Claude Code|4|[输入设置](../screenshots/ios/ios-15pro-mac-claude-settings.png)|
|Linux NUC|Codex|5|[Git Diff](../screenshots/ios/ios-15pro-nuc-codex-diff.png)|
|Linux NUC|Antigravity|3|[输入设置](../screenshots/ios/ios-15pro-nuc-antigravity-settings.png)|
|Linux NUC|Claude Code|4|[工具和回复](../screenshots/ios/ios-15pro-nuc-claude-loaded.png)|

Mac 重连组用时 197.371 秒，NUC 重连组用时 154.762 秒。Mac 复用了本轮创建的三份隔离历史，NUC 在切换到纯 USB 后重新创建三份项目和真实会话。最初 NUC 转发的目标误指向已关闭的 Mac 服务，登录前失败。修正到独立 SSH 转发端口后从头通过。两轮分别记录到八条 USB 数据连接。重连后逐组复核两条用户消息、完成的工具、随机值、文件与配置，再断开测试会话并关闭服务。NUC 临时目录和 SSH 转发均已清理。

### 隔离 fixture 与原生交互

真机使用临时工程中的 `ConnectTests`，用仓库的 fake-acp、测试服务和恢复代理生成合成数据。每轮使用单独的服务地址。Mac 从 XCTest 日志读取预定义的测试步骤并调用本机控制端，Runner 不访问网络控制端。故障注入和另一端操作由 Mac 执行，应用本身的读写和 UI 断言在 iPhone 上完成。

|范围|结果|
|---|---|
|多主机|真机 92.539 秒。两个服务的会话 ID 相同，交替进入后分别保留不同草稿。首次切换时系统点击坐标无效，改用可见区域并在仍停留于项目页时重试导航。|
|完整对话|真机 199.783 秒。浏览文件、变更与工具输出，输入多行消息，核对键盘与发送按钮位置。流式输出中向上滚动后阅读位置保持稳定，可回到最新消息。打开队列编辑后取消、移除消息、停止生成，再新建会话，完成问答、审批和历史恢复。|
|问答与审批|单独复测 102.822 秒，在[提问](../screenshots/ios/ios-15pro-question.png)中选择 Markdown、摘要和示例后提交。新会话选择 High，单次批准读取，核对[编辑前后差异](../screenshots/ios/ios-15pro-edit-request.png)后拒绝修改。|
|转向、队列与停止|真机专项 72.409 秒。任务运行期间执行转向，核实 fake-acp 仅收到一次请求。随后[打开消息菜单](../screenshots/ios/ios-15pro-pending-menu.png)、进入编辑、取消编辑、[移除消息](../screenshots/ios/ios-15pro-queue.png)并停止任务。|
|恢复与并发审批|真机 58.881 秒。先[拒绝并保留草稿](../screenshots/ios/ios-15pro-message-rejected.png)，再丢失确认，由另一端同意读取、拒绝编辑。[状态未知](../screenshots/ios/ios-15pro-delivery-unknown.png)时通过显式重试恢复。服务重启前后都验证只投递一次、两项审批结果保留。|
|断线与长历史|真机 53.841 秒。在键盘展开时关闭隔离服务，[草稿和历史仍显示](../screenshots/ios/ios-15pro-conversation-reconnecting.png)，发送禁用。重启服务后原草稿可发送并收到回复。另用 48.732 秒验证 400 轮记录的滚动和返回最新位置。|
|会话管理|真机 78.387 秒。首轮启动报开发者证书不受信任，后续有系统弹窗和锁屏阻挡。解锁后复用原签名包通过。另一端先重连，手机[拒绝过期的历史刷新](../screenshots/ios/ios-15pro-history-conflict.png)。重新加载并断开后，可创建[复核分支并保留未发送草稿](../screenshots/ios/ios-15pro-review-fork.png)。|
|目标与计划|真机 92.212 秒。查看运行中的计划步骤和用量，暂停后由另一端修改目标。[冲突时本地草稿保留](../screenshots/ios/ios-15pro-goal-conflict.png)，旧稿不能直接保存。加载最新内容后重新编辑并保存，恢复目标后清除，最后停止任务。|
|后台原生回归|iPhone 17 Pro 模拟器、iOS 27。默认 `just ios-test` 直连与三个 Diff 用例通过，Tinyauth 未配置而跳过。另跑双主机、队列竞争、深色大字、400 轮历史、320 行工具与命令全文复制。|
|附件与中文输入|后台模拟器在 iOS 27 系统菜单中丢失照片按钮标识，XCTest 增加可点击的菜单项回退。复测照片草稿重启恢复、拼音输入、携带附件重试、错误下载后预览和返回均通过。未操作机主相册或相机。真机点击复制代码并核对 Copied 状态，合成示例代码会写入系统剪贴板。320 行全文比对仅在模拟器进行。|

### 推送边界

独立 QA 签名和通配符描述文件均无推送能力。新机未配置 QA 专用 APNs 凭据，离线签名预检按预期拒绝该包。`python3 scripts/test_check_ios_push.py` 通过 4 项，`node --test e2e/tests/gateway/apns.test.mjs` 通过 2 项。后台 iOS 27 模拟器注入通知，冷启动和同会话 ID 跨主机路由通过。未向 Apple 发送通知，真机完成、提问、审批、退订与令牌轮换仍未实测。

### 复核与清理

两组主机测试和九组隔离场景均通过 XCTest。每轮都记录到 USB 转发、TLS、错误令牌返回 401、正确登录返回 204，以及项目和会话读取成功。16 张真机截图逐张与通过的测试附件做了字节比对。补充验证包括 e2e 目录的 `npm run check`、移动 API 专项和 `git diff --check`。本次只调整 XCTest、截图和文档，未改正式客户端或服务端，未跑完整桌面端套件。

卸载前核对签名和应用清单，只移除本次新增的 QA 与 Runner。卸载后只剩原有 Splash 0.1.0（构建 1），版本、构建号和安装 URL 与测试前相同。未启动正式 App 检查私人数据。13 台临时模拟器均已删除，Mac 与 NUC 的隔离服务和转发已关闭。未推送、部署、上传 TestFlight 或发布。

<a id="web-parity"></a>
## 冻结前的 Web 对照记录

2026-12-12 对照基线 d2c9576 加工作区。以下为初查，尚未完成逐项验收。核对 Web 页面、菜单、快捷操作和错误恢复，再追踪到绑定、服务端、网关、SwiftUI 和测试。不能仅凭绑定存在或 Agent 可启动判定支持。

|阶段|对照范围|原生现状与验收要求|
|---|---|---|
|1 会话目标|Goal、Plan、额度与输入命令|已有计划进度和命令。补目标状态、耗时、收起展开、按能力设置、修改、暂停、继续和清除，核对跨端冲突、重连及额度显示|
|2 主机与 Agent|探测、版本、安装方式、升级、参数与设置|已有创建时选择。补检查、忙碌会话跳转、空闲断开、升级失败恢复。升级仅在隔离测试安装中执行|
|3 项目与历史|目录选择、项目管理、搜索、待办、会话生命周期|已有部分入口。核对全文定位、分叉、刷新、断开、重启、移除、本地和远端删除边界|
|4 对话和工作区|消息渲染、工具、文件链接、附件、Git、原件下载及工作区更新|已有对话、文件和 Diff。逐项核对预览、保存、分享、权限失败和跨主机隔离|
|5 开发工具|终端、技能、MCP、命令文件、文档与诊断|逐项对照 Web 实际入口，验证交互、连接生命周期和敏感数据边界|
|6 GitHub|项目关联、检索、Issue、PR、评论、进入工作会话、Actions 与日志|核对 Web 各流程，用隔离数据测试，不写入真实仓库或发布外部消息|
|7 收尾|设置、主题、平台差异与增量复查|范围已冻结，保留已有成果。保留无默认项目、无底栏、无置顶归档的明确约束，平台差异单列|

每项记录实际支持的主机和 Agent、原生入口、自动化与截图证据。通用功能按相应主机验证，Agent 特有能力按 Mac 和 NUC 上三种 Agent 分别核对。原六组结果只覆盖原有流程。完成后台复验后集中 USB 验收，禁止把网页跳转或占位控件算作原生完成。


### 2026-12-12 首批逐项证据

下表均为 iPhone 17 Pro 后台模拟器或隔离 API 测试，无本批 USB 结果。新能力还需在支持它们的真实主机和 Agent 上核验。显示按协议协商，与之前六组真实 Agent 的基本读写验证分开记录。

|Web 操作|SwiftUI 入口|支持条件及验证范围|
|---|---|---|
|control_goal、会话目标状态、计划|会话标题下方的[目标](../screenshots/ios/ios-goal-active.png)，目标[详情](../screenshots/ios/ios-goal-details.png)|按 goal_actions 控制。模拟器完成暂停、编辑和恢复。API 覆盖清除、重复条件、过期编辑、能力受限。模拟器验证[阻塞](../screenshots/ios/ios-goal-blocked.png)、[澄清](../screenshots/ios/ios-goal-clarify.png)、[续跑](../screenshots/ios/ios-goal-continued.png)及[完成](../screenshots/ios/ios-goal-complete.png)。[跨端编辑冲突](../screenshots/ios/ios-goal-conflict.png)实测保留草稿、禁用旧保存、加载新目标后再编辑和恢复|
|session_account_quota|会话菜单及输入区[用量](../screenshots/ios/ios-agent-usage.png)|上报上下文或允许查额度时显示。模拟器验证测试额度，API 验证不支持路径|
|list_agents、probe_agent、check_agent_updates、update_agent_cli、set_agent_args、批量断开|主机菜单 → [Agents](../screenshots/ios/ios-agents.png)|主机声明 agent_management。模拟器检查和升级单个临时 CLI，API 另测过期、忙碌、空闲、失败重试。[批量更新](../screenshots/ios/ios-agents-confirm.png)与[保存参数](../screenshots/ios/ios-agent-arguments.png)收紧范围后已复测，已验证[运行中跳转](../screenshots/ios/ios-agent-busy.png)、停止、[断开空闲会话](../screenshots/ios/ios-agent-idle.png)后单项升级|
|browse_folders、add_project、remove_project|添加项目 → [浏览主机目录](../screenshots/ios/ios-browse-folder.png)，长按项目 → 移除|模拟器 run-OSS86v 通过，API 验证磁盘保留和路径错误。Linux NUC 接口已验证中文、空格、加号与大小写不同的目录，Windows 路径仍待验|
|search_sessions、rename_session|当前项目搜索 → [结果](../screenshots/ios/ios-search-transcript.png) → [消息](../screenshots/ios/ios-search-jump.png)|项目范围 FTS，首个可见正文或工具结果。模拟器标题搜索和正文定位通过。API 验证私有思考、其他项目和归档排除。另有对话内 400 轮检索及工具展开测试|
|refresh_session_history、session_history_capabilities、fork_session、restart_session、disconnect_session、delete_agent_history、delete_session|会话菜单 → Manage session|API 在合成 Claude 历史完成分叉、重连、断开及两种删除。活动会话拒绝移除，父会话保留。模拟器[刷新](../screenshots/ios/ios-history-management.png)和[审阅分叉](../screenshots/ios/ios-review-fork.png)通过。脏工作树二次确认待验证|
|acknowledge_session、待办分组和恢复|项目页托盘按钮|API 覆盖过滤归档、确认、拒绝旧提醒。验证路由与刷新时使用合成数据|
|工作区下载、附件下载|[文件详情](../screenshots/ios/ios-file.png)、Diff 与消息附件|模拟器 run-Wn4rkh 验证下载至[系统预览与分享入口](../screenshots/ios/ios-file-download.png)，未向外分享。接口验证原件、跨会话和越界拒绝。|

### Web 绑定逐项追踪

对照冻结时 app/src/bindings.ts 的 [71 个命令](iphone-web-baseline.txt)。覆盖表示已有对应入口，部分表示缺少子流程或完整验证，未接入表示缺少原生能力。命令清单不能代替 UI 逐项对照。针对冻结基线运行 `node e2e/scripts/check-iphone-parity.mjs` 检查冻结清单及对应行的遗漏，不追踪后续新增命令。

|绑定|状态|对应入口与待办|
|---|---|---|
|list_projects, add_project, browse_folders, remove_project|覆盖|项目列表、主机目录浏览、路径输入与移除确认，见上表|
|list_sessions, open_session, rename_session, search_sessions|部分|项目会话列表、重命名、全文查找与定位。对话内前后循环、跨格式和命令查找通过。跨项目检索已通过接口和模拟器正文命中跳转测试|
|create_session|部分|项目内选 Agent 和工作树，增加额外目录。会话库选项目后再新建。已验证[版本和不可用原因](../screenshots/ios/ios-agent-readiness.png)及重新检查|
|discover_sessions, preview_session, import_session|覆盖|查找、分页、预览、恢复。按真实提供方另行确认|
|session_history_capabilities, refresh_session_history, fork_session|部分|管理会话、刷新、分叉、审阅草稿、父会话。移动 API 确认历史标识变化后拒绝刷新和分叉。其他端重连后，刷新、分叉与删除原生历史均返回冲突，保留连接和历史。模拟器已验证[冲突提示和重新载入](../screenshots/ios/ios-history-conflict.png)、断开、刷新与分叉|
|disconnect_session, restart_session, delete_agent_history, delete_session|部分|断开、重连、两类删除及工作树二次确认。已验证脏工作树警告、其他客户端重连后拒绝过期删除、重新断开并二次确认|
|acknowledge_session|部分|主机待办分组、确认、重连、检查 Agent 和进入变更。审阅页内确认和反馈去重已在合成项目验证|
|session_transcript|部分|原生流式对话、工具、Markdown、[Mermaid 图表](../screenshots/ios/ios-diagram.png)、源码切换和语法错误回退。已验证失败工具摘要和审阅反馈重试。模拟器展开[320 行工具输出](../screenshots/ios/ios-tool-output.png)，逐字核对输出及含命令的完整剪贴板内容|
|send_prompt, send_attachments, steer_prompt, cancel, update_prompt_queue|覆盖|发送和结果未知恢复、运行中转向、队列操作与停止，详见原阶段测试|
|resolve_permission, resolve_question|覆盖|权限、问答、计划确认。跨客户端先行处理按已有回归继续验证|
|control_goal, session_account_quota, set_option|部分|目标、计划、用量和输入选项。真实提供方及阻塞目标的后续验证见上表|
|list_agents, check_agent_updates, probe_agent, set_agent_args, update_agent_cli|部分|主机 Agent 设置。模拟升级版本仅为临时测试值，不碰机主 CLI|
|list_skills, list_command_files, list_mcp_servers, read_doc|覆盖|Agent 资源页，按能力和来源过滤，文档正文、元数据、命令、MCP 环境变量名。文件限制复用服务端|
|list_dir, read_file, file_diff, workspace_status|覆盖|工作区树、源文件、变更与单文件 Diff。[图片](../screenshots/ios/ios-file-image.png)、[工具行号](../screenshots/ios/ios-source-position.png)、[并排与整份文件](../screenshots/ios/ios-diff-split.png)已通过|
|read_attachment, save_workspace_file|部分|下载原件至受保护的临时副本、预览、系统分享。模拟器验证[错误响应拦截](../screenshots/ios/ios-download-error.png)、[重试](../screenshots/ios/ios-download-retry.png)、[图片预览](../screenshots/ios/ios-download-preview.png)和返回后分享入口可用。未向外部 App 分享|
|session_git, watch_workspace|部分|分支、仓库及 PR 链接，下拉刷新和主机监听。文件与 Diff 打开时外部写入及还原、两端独立退订已验证，[多文件逐项切换](../screenshots/ios/ios-review-all-files.png)已在模拟器验证|
|term_open, term_write, term_resize, term_close|部分|原生 SwiftTerm 接入会话 PTY，API 验证尺寸、读写、重新连接、关闭和旧令牌失效。模拟器重新连接并结束临时目录中的 Bash，NUC 上的 Bash 和 /bin/sh 已通过移动 API 独立复验。Mac Zsh 接口与[原生键盘输入](../screenshots/ios/ios-shell-zsh.png)、[重新连接](../screenshots/ios/ios-shell-zsh-reattached.png)通过，Windows 未验证|
|rpc_log, watch_rpc|部分|会话增量读取协议元数据，筛选、展开和跟随。仅允许协议字段，隐藏原始载荷。API 覆盖重启与跨会话游标。模拟器已筛选和展开事件，不显示未经筛选的原始数据|
|github_catalog, github_page, github_comments, github_search|部分|[收件箱](../screenshots/ios/ios-github.png)、筛选及 PR 讨论已在模拟器验证。[暂停](../screenshots/ios/ios-github-paused.png)、[重试失败来源](../screenshots/ios/ios-github-partial.png)、[远程检索](../screenshots/ios/ios-github-search.png)和匹配仓库批量选择已通过模拟器，[保存、更新及删除视图](../screenshots/ios/ios-github-views.png)已验证，SwiftUI 和 Chromium 已验证[过期删除被拒绝](../screenshots/ios/ios-github-conflict.png)及[刷新名称](../screenshots/ios/ios-github-reloaded.png)|
|github_create_issue, github_link_project, github_work_session|部分|创建、关联项目、工作会话和 PR 分支。隔离模拟器验证 Issue 发布确认和 PR 分支[未发送草稿](../screenshots/ios/ios-github-draft.png)，[添加主机目录](../screenshots/ios/ios-github-folder.png)并[手动关联](../screenshots/ios/ios-github-linked.png)，确认解除后仍保留 Git 自动匹配。已通过 API 与 SwiftUI 测试|
|github_actions_runs, github_actions_workflows, github_actions_jobs, github_actions_log|部分|模拟器验证运行、失败作业及日志过滤。已验证[工作流](../screenshots/ios/ios-github-workflows.png)筛选、切换至[首次尝试](../screenshots/ios/ios-github-earlier.png)再回到[最新尝试](../screenshots/ios/ios-github-jobs.png)，检查作业身份与结果标签|
|get_settings, set_setting, compare_set_setting|部分|主机默认 Agent、隔离方式、后台提醒。主题和字号保留在本机，GitHub 收件箱和保存视图复用主机设置，移动 API 并发更新同一保存视图返回一次 200 与一次 409，旧删除被拒绝，刷新后删除成功。Playwright 已验证网页和移动接口交替修改、旧删除冲突和刷新，SwiftUI 与 Chromium 在同一隔离服务通过反向操作|
|app_info|部分|主机设置 → 关于，版本、平台、Shell、目录、代码链接和第三方许可证，模拟器已验证|
|frontend_ready|平台差异|桌面 WebView 启动握手，SwiftUI 没有 WebView|
|archive_session|明确排除|遵循机主不提供归档入口的要求|

纯前端另查项目分组、消息查找与高亮、工具输出复制、审阅最新回复和反馈、斜杠命令、输入辅助、快捷键、主题字号、引导、连接状态、侧栏及多标签功能的单手替代操作。保留无底栏、无默认项目、无置顶或归档的要求。

### 再次核对的六组真实会话

Mac 使用隔离测试库副本，NUC 重启后新建三个测试目录。后台 iOS 26.2 模拟器实测各会话返回的设置，选项随版本和账号变化。三个 Agent 都通过了首次读取、后续文件写入及独立 Git 内容复核。此轮核对的是输入设置显示，未切换真实账号模型，也未升级主机 CLI。

|Agent|Mac 重连后设置|NUC 设置|两台主机本次实际返回的 goal_actions|两台主机的输入选项|
|---|---|---|---|---|
|Codex|[Mac](../screenshots/ios/ios-mac-current-codex.png)|[NUC](../screenshots/ios/ios-nuc-current-codex.png)|设置、暂停、恢复、清除|模型、模式、推理强度、快速模式、协作模式|
|Antigravity|[Mac](../screenshots/ios/ios-mac-current-antigravity.png)|[NUC](../screenshots/ios/ios-nuc-current-antigravity.png)|空列表，无控制入口|模型、模式、思考等级|
|Claude Code|[Mac](../screenshots/ios/ios-mac-current-claude.png)|[NUC](../screenshots/ios/ios-nuc-current-claude.png)|设置和清除|模型、模式、Effort、Ultracode|

六组会话均上报支持转向、图片输入及额度检查。本表记录能力协商，未在真实账号上逐项写入目标或验证额度数值。仅在收到目标数据后展示目标，操作取决于会话返回的动作。模拟器验证 Mac 重启后重新连接与三份 0 → 42 的变更。NUC 三份 42 → 43 已按文件、Git 差异及模拟器复核，见 [Codex](../screenshots/ios/ios-nuc-current-codex-diff.png)、[Antigravity](../screenshots/ios/ios-nuc-current-antigravity-diff.png)、[Claude Code](../screenshots/ios/ios-nuc-current-claude-diff.png)。

### 原始验收基线

2026-12-12 开工基线。完成指已有对应测试证据，部分指仍有场景缺失，未实现指原生端缺入口或协议。按 A 到 F 顺序验收，后续结果见交接。所有写入使用隔离项目。

|阶段|工作流|开工状态|验收条件|
|---|---|---|---|
|A|直连、Tinyauth、主机管理|单台登录和到期部分完成，多台未实现|同 ID 双主机、Keychain 恢复、过期及移除、另一台不受影响|
|A|项目|切换和长列表返回完成，添加及计数未实现|按主机路径添加，错误可重试，运行和待办随状态变化|
|A|会话|已有列表和状态，创建、搜索、菜单、历史未实现|可用 Agent 新建，改名复制 ID，查找、预览、恢复并打开正确项目|
|B|阅读和活动|Markdown、代码复制、跟随、上翻、跳转、停止及活动展开完成，其余部分|消息长按、键盘过渡、长历史、失败重试、工具结果和时间顺序，排除私有思考|
|B|输入|多行、内存草稿部分完成，附件及配置未实现|中文换行、重启恢复、照片相机文件预览移除、失败保留、模型强度权限回读|
|C|发送和队列|运行中排队部分完成，管理及转向未实现|确认、拒绝和未知分流，重复请求、重启、编辑冲突、重排撤销、停止暂停与恢复|
|C|待处理|请求展示部分完成，交互未实现|允许拒绝、单多选及文本、计划确认、另一客户端解决、跨会话拒绝|
|D|审阅|未实现|目录、文件、复制、变更、Diff、工具及消息跳转，越界路径拒绝|
|E|APNs|未实现|注册撤销、偏好、完成和待办去重、冷启动和前台路由、真实签名投递|
|F|集成|上一轮单机对话通过|隔离直连、网关、断线重启、多端、深色大字、截图、回归后独立 USB QA，清理设备及服务|

## Agent 能力判据

|Agent|转向条件|其他能力|
|---|---|---|
|Claude Code、Codex|初始化明确返回 steering.supported|按当前会话协商|
|Antigravity|初始化版本至少 1.5|按当前会话协商|
|Glue、Amp、Autohand、Copilot、Devin、Dirac、Droid、Gemini、Goose、Hermes、Junie、Kimi、Letta、OpenCode、OpenHands、Pi、Pool、Vibe|当前 actor 未启用|按当前会话协商|

以 [actor](../src/acp/actor.rs) 与 [会话元数据](../src/acp/model.rs) 为准。配置读取 options，图片输入看 image_input，历史看发现、预览及恢复结果，审批和问答看实时请求及其选项。计划条目只读，有批准请求时才可确认。队列和工作区由主机管理。CLI 探测只供选择候选，下方六组已有真实执行记录。其他提供方仍待实测，fixture 通过仅证明协议路径。

<a id="live-matrix"></a>
## 2026-12-12 Mac 和 Linux NUC 的真实 Agent 联调

后台 iPhone 17 Pro 模拟器，iOS 26.2。Mac 为 Apple Silicon，NUC 为 Linux x86_64。两端分别运行独立的 Splash Server 和真实 CLI，使用六个新建的 Git 项目。NUC 仅通过 SSH 本地转发接入。测试没有使用个人会话。

先通过移动 API 创建会话，请各 Agent 读取各自的 sample.txt。核对随机值及完成的工具调用。再由 XCTest 在手机界面打开会话、展开工具、查看配置并发送修改请求。最后核实 Git 只有 result.py 从 `result = 0` 改为 `result = 42`，从会话菜单打开变更并断言新旧两行。

|主机|Agent|本次写入审批|模拟器实录|
|---|---|---|---|
|Mac|Codex|未请求|[新建](../screenshots/ios/ios-mac-codex-create.png) · [会话](../screenshots/ios/ios-mac-codex-sessions.png) · [回复](../screenshots/ios/ios-mac-codex-loaded.png) · [设置](../screenshots/ios/ios-mac-codex-settings.png) · [差异](../screenshots/ios/ios-mac-codex-diff.png)|
|NUC|Codex|未请求|[新建](../screenshots/ios/ios-nuc-codex-create.png) · [会话](../screenshots/ios/ios-nuc-codex-sessions.png) · [回复](../screenshots/ios/ios-nuc-codex-loaded.png) · [设置](../screenshots/ios/ios-nuc-codex-settings.png) · [差异](../screenshots/ios/ios-nuc-codex-diff.png)|
|Mac|Antigravity|允许一次|[新建](../screenshots/ios/ios-mac-antigravity-create.png) · [会话](../screenshots/ios/ios-mac-antigravity-sessions.png) · [回复](../screenshots/ios/ios-mac-antigravity-loaded.png) · [设置](../screenshots/ios/ios-mac-antigravity-settings.png) · [差异](../screenshots/ios/ios-mac-antigravity-diff.png)|
|NUC|Antigravity|未请求|[新建](../screenshots/ios/ios-nuc-antigravity-create.png) · [会话](../screenshots/ios/ios-nuc-antigravity-sessions.png) · [回复](../screenshots/ios/ios-nuc-antigravity-loaded.png) · [设置](../screenshots/ios/ios-nuc-antigravity-settings.png) · [差异](../screenshots/ios/ios-nuc-antigravity-diff.png)|
|Mac|Claude Code|未请求|[新建](../screenshots/ios/ios-mac-claude-create.png) · [会话](../screenshots/ios/ios-mac-claude-sessions.png) · [回复](../screenshots/ios/ios-mac-claude-loaded.png) · [设置](../screenshots/ios/ios-mac-claude-settings.png) · [差异](../screenshots/ios/ios-mac-claude-diff.png)|
|NUC|Claude Code|未请求|[新建](../screenshots/ios/ios-nuc-claude-create.png) · [会话](../screenshots/ios/ios-nuc-claude-sessions.png) · [回复](../screenshots/ios/ios-nuc-claude-loaded.png) · [设置](../screenshots/ios/ios-nuc-claude-settings.png) · [差异](../screenshots/ios/ios-nuc-claude-diff.png)|

- Codex 0.177.3 和 codex-acp 2.14.0 显示模型、模式、推理强度、快速模式、协作模式。Mac 和 NUC 实际推理强度不同。
- Antigravity 的版本分别为 1.5.28 和 1.5.25。两端返回的模式选项数量分别为 4 和 3。仅 Mac 请求了[单次编辑审批](../screenshots/ios/ios-mac-antigravity-approval.png)。NUC 的直接执行不代表没有审批能力。
- Claude Code 2.1.346 和 claude-agent-acp 0.113.0 显示模型、模式、Effort 和 Ultracode。
- 本轮实测覆盖上述操作。没有逐项更改所有模型或权限，未验证每种提供方的所有历史、图片、计划、提问和转向组合。下文通用回归含合成回放，USB 真机数据来自此前单独验收。

### 从新建到重启后继续工作

两端各建一份空数据库，保留上轮合成 Git 项目。XCTest 从项目页选择 Agent、启动会话、发送第一条消息并核对列表中的 Agent。上表的「新建」来自本轮。其余检查由移动 API 驱动，直接核对真实 Agent 的返回和重启后的存储。

|Agent|Mac 新建与读取|NUC 新建与读取|切换后还原的选项|附件、转向、历史续聊、重启去重|
|---|---|---|---|---|
|Codex|通过|通过|`reasoning_effort`|两端通过|
|Antigravity|通过|通过|`thought_level`|两端通过|
|Claude Code|通过|通过|`effort`|两端通过|

- 首条回复匹配各项目的随机码。随后两次提交同一请求和同一份 receipt.txt，核对仅多一条用户消息且回复包含文件中的独立随机码。Mac Antigravity 读取附件时，核对路径、会话和文件内容后只允许一次。
- 运行中重复提交同一转向请求，核对每组都只有一条转向消息，回复包含新随机码，整个会话仍只有三轮。以已知的旧测试会话 ID 和项目路径配对，预览匹配后恢复，核对所属项目和 Agent。六组均成功续聊并在同一轮转向。
- 修复后重启两个隔离服务，再分别重放六组续聊与转向的原请求。检查消息种类与顺序、原提问和转向各出现一次、无运行中请求。仅对测试中的新投递验证了持久化。修复前缺失的历史消息不会自动补写。
- 范围限于上列推理配置和文本附件。没有把所有模型、权限组合、相机或图片识别列为六组通过。USB 真机验收独立记录。

### 真实队列操作与并发撤回

- 六组使用同一请求 UUID 重发并核对用户消息数量，运行中追加两条、修改顺序、编辑以及停止。Mac 三组和 NUC 上的 Claude Code、Antigravity 在派发之前完成撤回。NUC 上 Codex 先完成当前轮，两条已按新顺序合并进入下一轮。旧版此时错误报告撤回成功。
- 修复后在 Mac、NUC 两端重启各自的隔离服务，使用真实 Codex 验证派发后的撤回返回 404，实际仅投递一次。另一次先停止当前轮，核对队列暂停、移动、编辑、移除及重复移除被拒。上述竞态由移动 API 驱动。
- [单处替换审批](../screenshots/ios/ios-edit-request.png)另有固定回放验证，依次核对新旧文本并拒绝修改。真实 Antigravity 审批则验证允许一次。两个流程使用不同的测试项目。

## 当前实现与证据

以下以本轮独立测试为准。设备指一次性 iOS 26.2 模拟器。对接测试使用隔离服务器、真实 Rust Hub、临时 Git 项目与回放 ACP 消息的 fixture，未使用个人会话。运行记录见[交接](iphone-app-handoff.md)。

|范围|已实现及已验证路径|仍需区分的边界|
|---|---|---|
|1 项目|原生列表、切换、返回位置、运行和待处理计数、按主机目录添加。设备已添加目录并验证长列表返回坐标，API 覆盖添加和读取|目录权限、分隔符和大小写由主机判断|
|2 会话|项目内筛选、改名、复制 ID、可用 Agent、新建、工作树选择。设备完成改名、筛选、新建、查找、预览和恢复|历史取决于 Agent 返回值和工作区是否存在，恢复不强行改变所属项目|
|3 阅读|Markdown、代码和消息复制、长按、活动展开、停止、流式跟随、上翻定位和回到底部。设备验证 400 轮历史、键盘弹出、深色辅助字号|有附件的执行失败需要重新选择附件。长历史以本轮 1,206 条为测试规模|
|4 输入|可增高多行输入、按主机会话保存草稿、文件与系统照片选择、相机、Quick Look、移除。设备选择协商的 High 推理档位并回读，完成系统相册选择、重启后恢复多行及附件、移除、逐键拼音并选择“你好”。API 验证带文件的中文多行消息和三种配置回读|配置由会话协商。相机要求真机及系统授权，主机文件不代表 Agent 具备视觉能力|
|5 运行中发送|设备在流式输出时追加、查看待发气泡与菜单、进入并取消编辑、撤回。已验证拒绝后保留草稿、确认响应丢失后复用同一请求 ID 并核对仅一次入库。API 验证编辑、旧令牌拒绝、重排、停止暂停、相同请求跨重启去重和转向结果未知|预留请求后进程中断会保留未知，避免自动二次投递。旧服务端没有请求去重|
|6 决策|设备提交单选多选、允许和拒绝。另一客户端处理两次审批后手机自动解除待处理。API 验证自由文本、重复决策、跨会话拒绝。待处理操作随会话更新|仅真实批准请求能确认计划。超出支持范围的表单显示原因并允许拒绝|
|7 活动|按轮次折叠耗时、计划进度、工具及结果。设备按顺序展开本轮公开进度、连续工具组和单项命令输出，跳过私有思考|仅显示供应商提供的时长和公开工具字段|
|8 审阅|设备展开目录、切换变更后保留展开、过滤文件并查看代码和带行号的 Git Diff。API 验证变更清单、越界路径拒绝|只过滤已展开的文件树或变更清单。二进制和超限文件标明原因。路径解析、文件系统和 Git 均在主机上执行|
|9 连接|两台独立主机同 ID 会话往返切换、草稿隔离和错误凭据拒绝。设备直连、Tinyauth 二次验证、保存和移除、过期重登、服务端停启、恢复草稿，API 验证游标失效后全量同步|前台恢复保留当前页面。进程重启默认回到已连接主机的项目列表，点通知时按通知定位|
|10 通知|已实现授权设置、注册和撤销、偏好、设备令牌、路由、APNs HTTP/2 提供者。测试签名、载荷和任务及两类待处理事件。系统授权和 simctl push [冷启动定位](../screenshots/ios/ios-notification-route.png)通过。前台停留在另一个主机的同 ID 会话时，点通知切回目标主机并[恢复对应草稿](../screenshots/ios/ios-notification-cross-host.png)|独立 QA 已通过 [Apple 沙盒](iphone-push.md) 三类通知、冷启动、前台点击和退订。未验证生产环境或 Apple 令牌轮换|

## 2026-12-12 Apple 沙盒真机推送

iPhone 15 Pro（iOS 27.2.1）通过 USB 调试隧道连接隔离 HTTPS 服务，Rust 服务端和 Node 提供者使用 Apple APNs 沙盒。独立签名 Splash QA 的 apns1 端到端 XCTest 通过，100.003 秒，1 项通过，0 失败，0 跳过。使用合成会话及 fixture Agent。以下图片记录应用内页面，未收录系统通知中心内容。

1. [通知设置](../screenshots/ios/iphone-15-pro-notifications.png)中开启两个开关，允许系统通知。服务端核对两个订阅同时生效。
2. 结束 App 进程，任务完成后点击真实系统横幅，冷启动进入[指定会话](../screenshots/ios/iphone-15-pro-apns-finished.png)，核对标题。
3. 前台分别点开两条横幅，进入[提问表单](../screenshots/ios/iphone-15-pro-apns-question.png)和[审批界面](../screenshots/ios/iphone-15-pro-apns-permission.png)，核对两种操作控件。
4. 关闭两个开关并保存，服务端确认设备记录数为零。QA 和 Runner 均已卸载。

本次真实推送使用一个主机。跨主机同 ID 路由另由模拟器注入验证。未强制轮换 Apple 设备令牌，未向生产环境发推送。

## 2026-12-12 交互细化后回归

后台 iOS 26.2 运行记录见 [交接](iphone-app-handoff.md)。run-rW2iNC 直连和 Tinyauth 全部通过，另验证深色辅助字号、1,206 条记录、中文拼音和照片、发送结果未知时重启去重。表格按列对齐，完整回复保留原文复制，未完成或超过 200 行、16 列的表格回退为文本。超大 Diff 先去掉相同的首尾行，若剩余两侧合计至少 4,000 行则分开显示两个版本。新界面证据见 [对话](../screenshots/ios/ios-conversation.png)、[队列](../screenshots/ios/ios-pending-menu.png)、[设置](../screenshots/ios/ios-input-settings.png)、[目录树](../screenshots/ios/ios-files.png)、[工具详情](../screenshots/ios/ios-conversation-activity.png)。

交互细化后的 iPhone 15 Pro（iOS 27.2.1）USB 直连回归于 18:15 通过。独立 Splash QA 连接固定证书的隔离 HTTPS 服务，使用合成项目和录制的 Agent 响应。XCTest 单条端到端用例 197.360 秒，1 通过、0 失败、0 跳过。

|真机步骤|截图和核验范围|
|---|---|
|项目和会话|[项目](../screenshots/ios/iphone-15-pro-direct-projects.png)、[会话列表](../screenshots/ios/iphone-15-pro-project-sessions.png)、[新建](../screenshots/ios/iphone-15-pro-new-session.png)|
|阅读与审阅|[Markdown 表格](../screenshots/ios/iphone-15-pro-conversation.png)、[工具组](../screenshots/ios/iphone-15-pro-activity-group.png)、[输入输出](../screenshots/ios/iphone-15-pro-conversation-activity.png)、[展开目录](../screenshots/ios/iphone-15-pro-files.png)、过滤、[文件](../screenshots/ios/iphone-15-pro-file.png)、[行号 Diff](../screenshots/ios/iphone-15-pro-diff.png)、[变更统计](../screenshots/ios/iphone-15-pro-changes.png)|
|运行与跟进|[多行输入](../screenshots/ios/iphone-15-pro-conversation-compose.png)、[流式回复](../screenshots/ios/iphone-15-pro-conversation-stream.png)、[跟进气泡](../screenshots/ios/iphone-15-pro-pending.png)、[消息菜单](../screenshots/ios/iphone-15-pro-pending-menu.png)、[队列](../screenshots/ios/iphone-15-pro-queue.png)、停止请求返回 204。菜单截图不代表逐项执行转向等全部操作|
|配置、待处理和恢复|[单选多选提交](../screenshots/ios/iphone-15-pro-question.png)、[选择 High](../screenshots/ios/iphone-15-pro-input-settings.png)、[计划与审批](../screenshots/ios/iphone-15-pro-permission.png)、允许一次、拒绝、[查找](../screenshots/ios/iphone-15-pro-history.png)、[预览并点击恢复](../screenshots/ios/iphone-15-pro-restore.png)。恢复后的会话截图来自早前的独立测试|

本次常规 USB 回归未投递推送，另见上方独立沙盒验收，没有调用机主相机或读取照片。Tinyauth、多主机、重启和异常恢复使用隔离后台测试。额外的签名检查与真实投递条件见 [推送说明](iphone-push.md)。

## 2026-12-12 交互细化前的真机覆盖

iPhone 15 Pro、iOS 27.2.1，独立签名的 Splash QA 经 USB 隧道连接隔离 HTTPS 直连服务。最终直连 XCTest 通过（165.101 秒），另有独立历史恢复测试通过（43.240 秒）。以下为多次 XCTest 的实际操作范围。使用合成项目和录制的 Agent 响应，不能据此推定所有真实提供方均已通过。

|场景|真机操作和证据|
|---|---|
|导航和阅读|进入项目和会话，打开新建面板，查看 Markdown，复制代码，展开工具输入和输出|
|审阅|打开文件列表和 Python 源码，验证新增行，返回后独立打开 Git 变更列表|
|输入和队列|多行输入、发送、流式接收、运行时追加、打开队列和移除，停止后检查界面与 HTTP 204|
|待处理|新建会话，提交单选及多选答案，展开计划，依次允许一次和拒绝后续请求|
|历史|查找、预览、恢复，核对旧消息和输入框。见[恢复后的对话](../screenshots/ios/iphone-15-pro-restored-conversation.png)|

其余自动化结果见[阶段交接](iphone-app-handoff.md)。多主机、网关、服务重启、中文拼音选词、深色大字、长会话、相册及通知注入均未在这次 USB 流程中重复。未访问机主照片，未实拍或向 Apple 发送通知。后续独立沙盒验收见上文。

## 复现

- `SPLASH_IOS_QUEUE_RACE=1 just ios-test` 在隔离直连流程中由另一客户端先移除同一条消息，再转发原始撤回请求。验证[队列行消失后的失败提示](../screenshots/ios/ios-queue-race.png)。
- `just ios-test` 执行直连主流程。提供 `SPLASH_IOS_TINYAUTH` 可执行文件路径启用本地网关测试。
- 单项测试在前面加一个环境变量，值为 1。新功能用 `SPLASH_IOS_CONTINUATION`、`SPLASH_IOS_DIAGRAM`、`SPLASH_IOS_HOST_LIBRARY`、`SPLASH_IOS_TERMINAL`（加 `SPLASH_IOS_ZSH=1` 切换至 Mac Zsh）、`SPLASH_IOS_RPC`、`SPLASH_IOS_GITHUB`（加 `SPLASH_IOS_WEB_PEER=1` 验证 Chromium 同步）、`SPLASH_IOS_FEEDS`、`SPLASH_IOS_REVIEW`、`SPLASH_IOS_WATCH`、`SPLASH_IOS_LONG_HISTORY=1 SPLASH_IOS_FIND=1`、`SPLASH_IOS_GOAL`、`SPLASH_IOS_AGENTS`（加 `SPLASH_IOS_BUSY=1` 测升级前断开，或加 `SPLASH_IOS_RESOURCES=1` 一并测试资源）、`SPLASH_IOS_LIFECYCLE`、`SPLASH_IOS_ATTENTION`、`SPLASH_IOS_FOLDERS`、`SPLASH_IOS_PREFERENCES`。可用 `SPLASH_IOS_ADAPTIVE`、`SPLASH_IOS_LONG_HISTORY`、`SPLASH_IOS_LONG_PROJECTS`、`SPLASH_IOS_RECONNECT`、`SPLASH_IOS_DECISIONS`、`SPLASH_IOS_INPUT`、`SPLASH_IOS_LIBRARY`、`SPLASH_IOS_RECOVERY`、`SPLASH_IOS_RECOVERY_MEDIA`、`SPLASH_IOS_ISOLATION`、`SPLASH_IOS_PUSH`。推送路由测试使用系统模拟器注入，无真实 APNs 凭据。
- 先执行 `cargo build --no-default-features --bin splash-server --bin fake-acp`，再执行 `node --experimental-strip-types e2e/scripts/test-ios.ts --api-only` 和 `node --test e2e/tests/gateway/*.test.mjs`。API 测试截获提供者标准输入，不联系 Apple。
