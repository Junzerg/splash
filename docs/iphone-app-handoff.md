# Splash iPhone 跨会话交接

## 从这里继续

MacBook 的 iPhone 登录和项目读取已上线，并于 2026-12-11 完成真机验收。直连与 Tinyauth 登录共用只读项目接口。下一阶段从项目内的只读会话列表开始，再验证会话快照、事件游标和断线恢复。后续工作在 Splash 的 MacBook 主机会话中进行。 [整体设计](iphone-app-plan.md) · [仓库指令](../AGENTS.md)

- 阶段 0 已落地。旧网页壳退出 iOS 工程，SwiftUI 启动骨架、签名配置、共享 scheme、资产和后台测试流程可复用。
- 阶段 0 实测通过 `just ios-test`、`just frontend`、`just check` 和 `e2e` 目录下的 `npm run check`。原生启动测试确认没有 WebView，结果在 `target/ios-test-results/run-FkCAgJ/Splash.xcresult`。临时模拟器已回收，本阶段使用的是后台模拟器。
- 旧版真机测试已经证明从手机到公网网关再到 MacBook 工作台可达。桌面网关的 MacBook 标签使用 macOS。
- 直连使用现有 `POST /login` 和只读 `GET /__mobile/v1/projects`。Tinyauth 路径通过系统浏览器交换主机限定的网关凭据，再用主机 token 授权读取相同的项目接口。选择项目后的会话读取及事件同步仍待实现。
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

## 每次交接更新

保留当前阶段和下一项工作。交回前更新以下内容，要能让下一个会话直接操作：

- **本次改动**及关键文件。记录重要的设计或协议决定。
- **实测证据**。列出运行命令、结果、截图或测试结果位置。注明模拟器清理情况及真机验证范围。
- **待办与阻塞**。写明下一会话的入口、需要的凭据或用户参与，以及通过条件。本次验收覆盖 MacBook 登录及项目读取。TestFlight 分发属于阶段 4。
