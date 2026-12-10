# Splash iPhone 原生客户端设计

状态为设计完成、原型已退役。当前 [Xcode 工程](../ios/Splash.xcodeproj) 保留 SwiftUI 启动骨架和原生测试入口。实现顺序、当前进度和接续任务见 [跨会话交接](iphone-app-handoff.md)。

## 产品目标

iPhone 用来随手继续远程开发。打开 Splash 后，用户能看见哪台主机在工作、哪个会话等自己决定，并在同一屏完成查看、回复或授权。MacBook 和 Linux 主机继续运行项目、Agent 和终端，Splash Server 保存会话和运行状态。iPhone 首版仍以 iOS 17 为最低版本。

Codex 的移动端参考是从运行中的任务直接进入对话，在上下文里处理问题和批准请求，再把工作交回远程主机。macOS 端参考它把项目、会话和并排审阅组织成一个长期工作的空间。Splash 采用自己的名称、视觉和导航，保留跨主机和多 Agent 的产品特点。 [Codex 移动端工作流](https://developers.openai.com/blog/mastering-codex-remote-for-engineering) · [Codex macOS 工作台](https://openai.com/index/codex-for-almost-everything/)

| 界面 | 首要任务 | 布局 |
| --- | --- | --- |
| iPhone · iOS | 查状态、继续会话、处理待办 | 单列列表和全屏对话 |
| Mac 远程客户端 · macOS | 按项目持续开发、并行观察 Agent、审阅文件 | 独立里程碑。侧栏、对话、详情面板适合大屏 |
| 现有 Web 工作台 | 打开文件、终端和复杂设置 | 继续通过 Safari 访问 |

## iPhone 页面和交互

入口为底部的 **会话** 和 **主机**。应用第一次连接成功后默认打开会话列表。点进会话进入全屏对话，系统返回按钮和边缘返回手势会回到原来的列表滚动位置。设置入口放在主机页。

```mermaid
flowchart LR
    Connect["连接网关"] --> Sessions["会话 · 全部／运行中／待处理"]
    Sessions --> Conversation["全屏对话"]
    Sessions --> New["新建 · 主机 → 项目 → Agent"]
    New --> Conversation
    Conversation --> Reply["直接回复"]
    Conversation --> Decide["当场处理权限或问题"]
    Conversation --> Safari["在 Safari 打开工作台"]
    Hosts["主机"] --> Sessions
    Hosts --> Connect
```

| 页面 | 默认显示 | 主要操作 |
| --- | --- | --- |
| 会话 | 全部主机的最近会话，筛选为「全部 / 运行中 / 待处理」。每行显示标题、项目、主机、Agent 和有文字的状态。待处理显示数量 | 点一行继续会话。切换主机筛选。顶部新建按钮选择主机、项目和 Agent |
| 对话 | 顶部显示会话标题、主机和状态，正文按时间显示用户消息、Agent 回复与工具结果。可操作的请求独立成卡片。输入框贴近键盘 | 回复、回答 Agent 的问题、批准或拒绝权限、跳到最新。文件、终端从「在 Safari 打开工作台」进入 |
| 主机 | MacBook · macOS、peng-nuc · Linux 等已连接主机，各自显示在线状态、运行数和待处理数 | 添加、重新认证、重连或移除主机，点数字跳到相应筛选 |
| 连接 | 首次打开时显示网关地址和连接状态。登录结束回到原生会话列表 | 输入地址、启动系统认证、取消或重试。单台主机的认证错误在该主机处理 |
| 新建会话 | 依次选择主机、现有项目、已就绪 Agent。工作区设置由 Host 的实际能力决定 | 新建后进入对话并聚焦输入框。启动失败时保留选择和已输入的文字 |

**保持阅读位置。** 用户停留在最新消息时跟随新内容。用户往上读时，保留位置并显示「跳到最新」。网络恢复后先对齐快照和事件，再更新状态。自己在 Mac 上已经处理的请求，在 iPhone 上及时变为已处理。权限卡必须显示原请求、可选项和执行主机，提交成功后才显示结果。

**输入和恢复。** 键盘弹起时仍能看到输入框和最近回复。发送失败保留草稿，结果不明确时先重新读取会话再决定是否重试。运行中的会话默认按服务端现有规则排队，只有支持转向的 Agent 才显示明确的转向操作。退出对话或短暂断网后，按主机和会话恢复草稿。后台返回时恢复当前页面并同步状态。

**视觉和辅助功能。** 以 Splash 的黄色标识和现有语义色作强调，采用系统文字样式、明暗模式、键盘和导航。普通状态用文字加图标，权限与错误提示留给需要决定的内容。标题、状态和按钮支持大号文字及 VoiceOver。窄屏和单手下最频繁的点击集中在列表行、输入区与请求卡。

**首版范围。** 主机连接、会话列表、新建和继续对话、流式回复、权限和问题处理、重连，以及现有工作台的 Safari 入口。第二阶段为历史查找、变更与截图预览、队列编辑和转向的完整交互。通知、原生终端和编辑器在主流程通过验收后排期。

## 服务端和客户端契约

- **单一状态来源。** 复用 Splash Server 的会话和 Agent 逻辑。已有 `list_sessions`、`open_session`、`session_transcript`、`send_prompt`、`resolve_permission`、`resolve_question`，以及主机状态和长轮询事件。SwiftUI 负责呈现和操作，移动层通过类型明确的接口接入。阶段 1 用真实隔离服务验证序列化和事件游标，确认是直接复用现有协议，还是增加仅面向移动端、带版本的 JSON 适配层。保持各端现有 IPC 客户端兼容，业务逻辑仍调用同一服务端处理函数。 [生成的命令与事件绑定](../app/src/bindings.ts)
- **主机隔离。** 主机连接按规范化 HTTPS origin 与 host base path 区分，会话和草稿以主机与会话 ID 作为联合键。每个主机独立连接、认证和重连。单个 Host 失联时保留它的上次状态并标明过期，其他 Host 继续可用。
- **认证是第一道工程验收。** 当前公网网关先检查 Tinyauth，再经主机路径进入 Splash Server。现有主机 Bearer token 单独使用时无法代替网关登录。拟采用系统认证会话完成现有网页认证，再通过同一可信 origin 的一次性交接返回 App，原生网络客户端换取可撤销、可过期的会话凭据，凭据放 Keychain。下一会话先确定现有网关能否支持这个交换，以及主机授权如何独立验证；使用隔离环境证明前不改生产 Nginx/Tinyauth。禁止把长期凭据放进回调 URL、截图或日志。 [网关配置示例](../deploy/cloud-junzerg/nginx-splash.junzerg.cn.conf.example)
- **事件与重连。** 用现有 `TranscriptSnapshot` 的逐条版本与 `TranscriptEvent` 的增量和 reset。切换会话时隔离快照与事件，避免迟来的旧快照覆盖新回复。主机重启、游标过期或事件断层时重新获取快照，直到同步完成才允许依赖当前状态的写操作。测试覆盖快照与事件竞态、跨主机同 ID、重复或乱序事件、断网草稿，以及权限已被其他客户端处理。 [生成的会话事件绑定](../app/src/bindings.ts)
- **写入与授权。** 显式绑定主机、会话与权限或问题请求 ID。发送过程逐步显示发送中、已确认、失败，结果未知时禁止自动重发。队列、转向、取消权限等行为由服务端和 Agent 能力决定，移动端只展示受支持的操作。

## 阶段与验收门槛

| 阶段 | 交付 | 退出标准 |
| --- | --- | --- |
| 0 · 设计与退役 | 方案、交接文件、可运行的 SwiftUI 骨架 | 本地 iOS 目标不再进入旧网页工作台，后台启动测试通过 |
| 1 · 认证与只读 | 原生连接页、接口契约、主机状态验证 | 通过隔离 HTTPS 环境完成认证、到期、撤销及单台主机恢复，验证命令和事件连接 |
| 2 · 会话与对话 | 会话列表、筛选、只读全屏对话与增量回复 | 两台隔离 Host 能正确区分；切换、滚动、前后台恢复与服务器重启均通过 |
| 3 · 写入与待处理 | 新建、回复、权限、结构化问题、草稿与基础排队 | 不重复发送，权限不串 Host；Mac 与 iPhone 可以接着处理同一会话 |
| 4 · 真机与分发 | 键盘、单手、辅助功能和现场网络验收，再进行内测签名与分发 | 用户从打开 App 到找到会话并完成一次回复，遇到权限请求也能原地处理；用户明确认可后再上传 |
| 后续 | 历史、审阅、完整队列与通知；macOS 另开里程碑 | 各能力单独验收；通知能准确进入对应 Host 和会话 |

## 开发与交接

从 Splash 的 MacBook 主机会话运行 Xcode 命令行。 `just ios-build` 只编译。 `just ios-test` 会创建并清理自己的后台模拟器，覆盖成功、失败和中断。当前测试只覆盖骨架启动。接通 API 后，测试通过隔离 Splash Server 与 fixture agent 增加真实流程和截图，结果保存在 `target/ios-test-results/`。保持 Simulator.app 关闭，结束后用 `xcrun simctl list devices booted` 核对本次设备已回收。只有需要用户参与时才用 iPhone 真机。每个里程碑更新 [跨会话交接](iphone-app-handoff.md)。

涉及服务端、Web 或共享类型变更时，继续执行 [AGENTS.md](../AGENTS.md) 的对应验证。截图只用隔离项目和合成会话，说明实际测试设备。真机验收通过后，以 **TestFlight Internal Only** 上传，测试组只包含用户的 Apple 账号。 [Apple 内部测试说明](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/)

## 原型记录

网页壳曾在实体 iPhone 上验证网关登录、进入 MacBook 工作台和加载 Agent 状态。手机上的工作台复用了桌面网页，实际试用显示主要操作过于拥挤，因此退出当前 iOS 设计。以下为旧原型的隔离模拟器截图。 [连接页](../screenshots/ios-connect.png) · [服务器登录](../screenshots/ios-server-login.png) · [工作台](../screenshots/ios-workbench.png) · [重试](../screenshots/ios-workspace-unavailable.png)
