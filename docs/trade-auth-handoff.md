# Splash 与 Trade 统一认证交接 · 2026-12-13 SGT

## 2026-12-13 23:01 SGT · 正式期限

Trade、Splash Web、Splash iPhone 三台主机和统一身份分别采用固定 7 天（604800 秒）上限，保留 TOTP。应用不续期，移动端不得晚于对应 OIDC 授权到期。未增加闲置超时。单站退出不等于全局注销。下文 300 秒为历史验收或隔离专项。云端只改身份和两个网关的期限，回退见 Alpha-Climber 的 docs/v3/P1.0-CUTOVER.md。重新发布必须保留 NUC 上 web.mjs 的 Elyra 头转发修复。

## Mac 发布结果 · 2026-12-13 SGT

云端已部署 `9f6f107` 网关，Alpha-Climber 为 `911c2fd9`。恢复依据为 Alpha-Climber 的 `docs/v3/P1.0-CUTOVER.md` 现场记录。首次因 Docker 只读目录中的嵌套挂载失败自动回退，恢复原站并使用另一个空会话库。随后将原用户文件独立只读挂载，切换成功。云端服务 `p10-splash` 使用 Node 24.22.2、回环 4792，旧 4790 已停用，`p10-auth` 是唯一运行的身份容器。机主须重新登录。禁止直接启动旧容器或复用旧会话库。

公网浏览器已到达统一登录页。三主机移动授权 303 的客户端和回调均匹配，匿名项目请求为 401。没有改动 iPhone App 或主机令牌。另一个会话的 `2eab048` 仅改动 iPhone UI、测试和文档，未纳入网关发布。真实机主登录和真机回跳须单独验收。下文为发布前记录。

## Mac 发布接力 · 单次切换候选

以 Alpha-Climber `main` 的 `docs/v3/P1.0-CUTOVER.md` 为准，取代下方早期的双实例安排。一次维护窗口只运行一个 Tinyauth，沿用现有用户文件、原密码和 TOTP。切换和回退各用全新的会话库，停机备份原库并保留。隔离实测复制原库会让旧会话值换名后仍然有效。首次验收 300 秒，切换后需重登。授权不会随交接转移。

- [内测 0.1.0 (3)](iphone-app-handoff.md#internal-3) 已有 MacBook、NUC、Go Rich 2。保持各自主机路径和令牌。[候选配置](../deploy/cloud-junzerg/oidc/config.json.example)共四个客户端，Web 和三台手机目标分别核对签发方、回调和允许的 sub。无需为本轮网关切换重发 App，仍需机主真机验收。
- 保持上级 `mobile-auth.mjs` 的相对路径，安装 `npm ci --omit=dev --prefix deploy/cloud-junzerg/oidc`，使用独立 Node 24 启动 `node deploy/cloud-junzerg/oidc/splash.mjs /绝对路径/私有配置.json`。核对静态文件白名单和三个主机各自的 [Cookie 映射](../deploy/cloud-junzerg/oidc/host-cookies.conf.example)。保密文件仅在服务器上渲染。
- 现网有 33 条精确移动路由和 `^~` 主机前缀。维护期间将原业务、旧登录和移动路由整体换为 [OIDC 入口](../deploy/cloud-junzerg/oidc/nginx.conf.example)，保留 HTTPS 与证书验证配置。移除活动配置中指向 4790 或直达主机的旁路。回退恢复原路由、旧网关及同源身份服务，先核对重新登录和三主机访问再解除维护。
- NUC 隔离联调覆盖三台模拟主机、每台 11 条移动路由、跨主机拒绝、退出与在途传输。写请求仅检查匿名拒绝。没有访问真实主机业务、上传或操作真机。按上面发布文档和下方原生测试命令复验。真实公网、机主 TOTP、证书续期和回退尚未验收。

## NUC Linux 独立复验 · 2026-12-13 SGT

基线为 Splash `6acb3d1` 和 Alpha-Climber `b971d2ee`。原有发布脚本改动未动。Linux 上用 Node 24 运行 `npm run check --prefix e2e` 共 8 项通过，移动端新增较短空闲期限的断言，验证会在上游完成响应前中断读取。34 项 `node --experimental-strip-types --test app/tests/*.test.ts` 和隔离的 `scripts/test-server-http.py` 通过。重新构建前端、`fake-acp` 及无桌面功能的 `splash-server` 后，从 e2e 目录运行下列用例，15 项通过。

```sh
npx --no-install playwright test --project=web --workers=3 tests/web/{connection,server,host-shell-theme}.spec.ts
```

双仓脚本复验 Mac 与 NUC Cookie 过滤、重复与错配拒绝、换码中途退出、原生会话及主机令牌隔离、后台 401 和顶层文档 302。按候选每分钟 10 次限流完成旧站 → 新站 → 旧站。新身份入口限流返回 429，旧站未变。具体命令见 Alpha-Climber 的 `web/trade/README.md`。

## Web 传输中断与首次验收

首次验收采用 300 秒硬期限，不续期，以应用期限和 ID Token 到期时间中的较早者为准。退出统一身份站仍不能即时撤销各站会话。旧的 Web 入口只在请求开始时验身份，隔离测试曾确认退出后能收到首段或后续内容。新候选把受保护的 Web 流量交给现有 [OIDC 进程](../deploy/cloud-junzerg/oidc/splash.mjs)。

- Nginx 继续按主机筛选 Cookie，覆盖浏览器自报的内部头，关闭响应缓冲与上游重试。[Web 转发](../deploy/cloud-junzerg/oidc/web.mjs)逐次复核身份，只向固定主机传递所选主机 Cookie 和必要的 HTTP 头。主机仍独立校验登录和来源。静态资源只允许已列出的工作台和下载文件，支持分段读取。
- [会话](../deploy/cloud-junzerg/oidc/session.mjs)到期、本站退出或发现授权已撤销时，网关关闭该会话的在途传输。未发响应头时返回 401，已经发送首段的连接直接截断。主机退出成功只中断同一 Web 会话在该主机上的请求。已到达浏览器或网络缓冲区的数据无法追回。中断传输不等于撤销已提交命令，结果不明先核对状态，禁止自动重试。
- 新候选使用单个回环网关进程，内存会话不可跨进程。启动前用锁文件重新安装依赖，配置绝对路径 `webRoot`，只存放 `index.html`、`shell.js`、`shell.css`、`hosts.json` 和可选的 `download/index.html`、`download/Splash-Mini.dmg`。主机地址取自 `hosts` 的固定私有上游。配置、依赖、进程和 Nginx 片段必须整套切换或恢复，禁止继续从旧 location 直连主机。

在仓库根执行以下隔离检查。Web 专项使用临时目录中的真实无桌面版服务与合成身份。双仓 HTTPS 登录、主机退出、本站退出、真实期限及回切用 Alpha-Climber 的 `web/trade/README.md` 命令复验。

```sh
npm ci --prefix deploy/cloud-junzerg/oidc
just frontend
cargo build --locked --no-default-features --bin splash-server
node --test e2e/tests/gateway/{web-auth,mobile-auth}.test.mjs
```

NUC 上述 5 项、8 项 Rust 服务端测试、无桌面版 Clippy、HTTP 烟测、Svelte 检查及前述 Web 回归通过。真实等待时，登录后约 299.6 秒上游长轮询和部分下载都被关闭，未依赖新的鉴权请求。另验证了单主机退出、整站退出、分段读取及 Cookie 过滤。完整 `just check` 和 `just e2e` 均在默认桌面构建时受缺少 pkg-config 和图形开发依赖阻断。没有改系统环境、生产服务或真机。

## 前次交接（以下为历史记录，最新配置及验收见上文）

本次由 Mac 上的 Alpha-Climber 会话统筹。先核对两仓的分支、提交和未提交改动。主方案、现场待验项和回退顺序见 Alpha-Climber 的 `main` 分支 `docs/v3/P1.0-HANDOVER.md`。Trade 本地工程基线为 `9946ada7`，Splash 观察基线为 `dev/junzerg` 的 `2ecede56`。两仓独立构建和回退。

先读 [AGENTS.md](../AGENTS.md)、[iPhone 交接](iphone-app-handoff.md#freeze)和[验收矩阵](iphone-acceptance.md#freeze)。现有 iOS 里程碑已冻结，新版仍待机主验收。保留原验收基线，单独验证认证改动。不要重新启动旧 Goal、扩大 UI 范围或启动[手机远程开发实战](remote-development.md)。

## 首先复核的兼容性问题

- 目标是在独立身份入口使用同一个人账号和 TOTP。Splash 和 Trade 分别作为 OpenID Connect 客户端，由各自服务端完成授权码交换并维护应用会话。两边不交换业务令牌，不以跨应用免登录为验收条件。
- [网关](../deploy/cloud-junzerg/mobile-auth.mjs)根据 Splash 公网主机名推导上游 Cookie 名，只接受同源的登录、双因素及继续跳转，每次访问还会复核上游会话。直接切换认证域名会破坏这些假设。先用隔离用例复现，再验证从独立登录页安全返回 Splash 的路径。保留现有入口供回退，不能简单放宽跳转目标或共享父域 Cookie。
- [iPhone 登录](../ios/Splash/GatewayServer.swift)使用临时系统浏览器会话。保留回调校验、一次性交换、分主机凭证存储，以及网关会话与主机令牌的独立校验。不要在 App 放入服务端密钥。核对[移动端协议](../deploy/cloud-junzerg/mobile-auth.md)及[路由模板](../deploy/cloud-junzerg/nginx-splash.junzerg.cn.conf.example)，模板不能证明线上已开通所有主机。

## 验证与交付

在仓库根运行 `node --test e2e/tests/gateway/mobile-auth.test.mjs`。交接时原有同源模拟用例通过。新增用例应覆盖跨域回跳、取消与重放、失效和撤销、认证服务中断、Mac 与 NUC 路由互用凭证被拒。保留直连与 Web 登录回归。使用独立 `SPLASH_DATA_DIR` 和合成数据。涉及原生路径时在 Mac 按项目规范运行 `just ios-test` 并更新 iPhone 交接，区分模拟器和真机证据。

本页不授权接触真实会话、生产账户、部署、重启服务、真机安装、签名发布或 TestFlight 上传。NUC 上既有的两个发布脚本工作区改动未纳入本次交接。

## 2026-12-13 Mac · B2 隔离候选

从 dev/junzerg 的 90c1304 快进接手，配套 Alpha-Climber main 的 289cb24d。保留另一会话正在更新的冻结验收文档、截图和 ConnectTests.swift，不将其纳入认证迭代。认证 QA 用已提交的 iPhone 源码，生产 App、回调 scheme、Keychain、主机令牌和旧入口均不切换。

实测 [Tinyauth v5.2.0](https://github.com/tinyauthapp/tinyauth/tree/v5.2.0) 用用户名与客户端 ID 生成不同 sub，每次完成授权会替换同一 sub 的旧授权。统一入口退出后，之前的 UserInfo 仍返回成功。用户接受分别退出和短时残留。候选网关当前上限 300 秒，iOS 测试缩短为 15 秒。正式时长未决定。禁止自动续期或把用户重名、重建账号当作安全的新身份。临时人员离开时，先撤应用 allowlist、清本站会话并处理各主机授权，再撤身份服务账号。不能仅删除用户文件。移除 allowlist 后需重启对应进程令内存状态失效。

- 采用 [独立进程](../deploy/cloud-junzerg/oidc/splash.mjs) 和 [专属入口](../deploy/cloud-junzerg/oidc/nginx.conf.example)。按 [配置样例](../deploy/cloud-junzerg/oidc/config.json.example) 给 Web、/hosts/mac 和 /hosts/nuc 原生网关各注册一个客户端。分别登记精确回调 /oidc/callback/splash、/oidc/callback/splash-mac、/oidc/callback/splash-nuc。密钥和允许的 sub 仅保存在仓库外、本站进程可读的文件。测试身份的固定 sub 只在 QA 使用。
- 运行目录为 deploy/cloud-junzerg/oidc，Node 24，npm ci 后用 `node splash.mjs /path/to/private-config.json` 绑定回环 4792。Nginx 在 http 块定义 splash_identity、splash_mac、splash_nuc 三个私有 upstream，按现场核准端口、静态根目录、限流、日志脱敏和 TLS。Web 根目录必须包含 host-shell 和已校验的 hosts.json。保留主机各自的 Splash 登录。/oidc/logout 仅退出工作台 Web 外层会话；各主机的退出、原生 Forget 和统一入口退出各有作用域。
- 旧入口仍用 mobile-auth.mjs 及原同源配置。新入口使用独立的会话对象，网关先完成服务端 OIDC，再回到已绑定的主机授权请求，最后用现有 scheme 交给 App。授权码只消费一次，最长 90 秒且不得超过身份期限。主机令牌独立校验。验证身份服务失败时拒绝请求，已提交的写操作结果不明时不要自动重试。
- Web 主机长轮询在入口按请求验证。已经放行的响应能否在期限内停传仍是现场前阻断项。移动网关额外限制在途下载和读取。候选模板不能直接覆盖当前站点，切换前复核限流、下载、原路由和旧 Cookie。切换后旧入口只能留作不可公开绕行的回退副本。回退时恢复旧 Nginx 路由、同源 Tinyauth 和原网关版本，重登并复核两主机及 Web，不停用 Trade 和公共身份服务。

### 本地复验

```sh
npm ci --prefix deploy/cloud-junzerg/oidc
node --test e2e/tests/gateway/mobile-auth.test.mjs
npm run check --prefix e2e
# 本机已装好 app、e2e 依赖和可执行的 v5.2.0，先跑旧基线并构建隔离用服务
SPLASH_IOS_RUNTIME=26.5 SPLASH_IOS_TINYAUTH="$TINYAUTH_BIN" just ios-test
SPLASH_IOS_RUNTIME=26.5 SPLASH_IOS_TINYAUTH="$TINYAUTH_BIN" e2e/scripts/test-ios-oidc.sh
```

[QA 脚本](../e2e/scripts/test-ios-oidc.sh) 只在临时副本给 XCTest 增加首次授权确认，模拟器单独信任临时 CA。不能只跑网关用例，末尾会检查直连用例留下的另一主机。初次单跑登录和重启通过，缺少第二台主机导致断言失败。随后 Xcode 27.2、iOS 26.5 后台模拟器原同源 run-l7TObD 与跨域 run-D9WWvZ 均为 5/5，覆盖直连、系统浏览器 TOTP、真实合成项目、Keychain 重启、后台过期、重登和 Forget。跨域使用 Mac 路径。NUC 路径另经协议联调，不等于真机或现场验证。双仓联合脚本由 Alpha-Climber 的 web/trade/README.md 说明，只在测试时导入两个独立进程模块。

### 复核后补测

- 需要在 http 块加载 [主机 Cookie 映射](../deploy/cloud-junzerg/oidc/host-cookies.conf.example) 的私有渲染件。名称取自主机 token 的前 12 位，按主机分别匹配名称和值，重复或不匹配时不转发。主机 token 轮换需同步更新私有映射。模板不含实际前缀。非浏览器导航未登录返回 401。只在顶层页面开始登录，避免后台自动刷新不断换发授权。退出与换码并发时，已取消流程不能重建会话。移动转发取移动会话与 OIDC 期限中较早者，撤销中断在途请求。
- Mac 的 4 项网关测试、e2e 的 npm run check（8 项）、just e2e 选取的 Web connection、server、host-shell-theme（15 项）通过。just check 初跑在 hub 的 worktree hook 超时，单跑复现。仅对测试进程设置 GIT_CONFIG_GLOBAL=/dev/null 和合成 Git 作者及提交者身份后，单测和 just check 均通过，未修改全局配置。跨域 QA 脚本 run-UrxA3F 为 5/5，设备已删除。其后收紧的退出竞态、主机 Cookie 与超时处理用联合和 Node 用例复验，未重新跑整套模拟器。
- 双仓脚本用独立旧同源 Tinyauth、Nginx 路由与新身份服务验证旧 → 新 → 旧。两次旧站登录以及新站访问均通过，Trade 原会话可用。按仓库原 10 次/分钟限流快速连续测试时，旧站 TOTP 出现 503。测试副本将登录速率改为每分钟 600 次后完成回切。此参数只供重复跑测试，不是部署建议。切换前复核限流作用范围和告警，真实旧入口回退尚未验收。

## 2026-12-13 · Web 工作区断线修复

机主在 Trade 登录成功后，Splash Web 能授权进入 peng-nuc，但项目加载和事件轮询失败。线上 9f6f107 的 web.mjs 与 NUC 旧文件一致。网关丢弃 Elyra 的三项请求头和两项响应头，隔离真实主机的 list_projects 修复前返回 403。NUC 使用 Node 24 和已构建的 target/debug/splash-server 执行 `node --test e2e/tests/gateway/*.test.mjs`，修复后 7 项通过，覆盖项目和事件成功、无效或缺少令牌拒绝。独立静态审阅通过。

经授权只替换腾讯云 /opt/p10/splash-9f6f107/oidc/web.mjs（SHA256 a5fb098ce5b9666f2b8b89559a962075912ce1f4672fe66326e179551c38f1f5），仅重启 p10-splash。经本机 HTTPS 验证 NUC 页面匿名导航 302、状态、事件和移动项目匿名 401。原文件备份于 /root/p10-20261213/web.kYl6eHo7/web.mjs，回退须先核对当前摘要和授权，恢复该文件并重启 p10-splash。NUC 源码及测试尚未提交，重新发布前须保留修复。真实重新登录及 iPhone 验收待核实。

## 2026-12-15 · 多设备并发会话支持

Tinyauth v5.2.0 在同一用户（相同 `sub`）新端登录时会替换旧的 `access_token`，原网关每次请求在 `verify()` 中调用 `oidc.fetchUserInfo` 导致先登录端（如 Windows Chrome 与 Mac Splash Mini 并行使用网关时）互相踢下线。现修改 `deploy/cloud-junzerg/oidc/session.mjs`，仅在登录回调 `finish()` 阶段一次性调用 `oidc.fetchUserInfo` 核验新签发授权，后续 `verify()` 基于网关本地会话、allowlist 与固定 7 天期限校验，并保留单端 `/oidc/logout` 与到期中断在途传输机制。

仅更新云端 `/opt/p10/splash-9f6f107/oidc/session.mjs`（权限 `0644`，SHA256 `05ecca9c02fbbfe9056bad2ac7a575f56d28d1fe4faa27a4d5f35c6b78aa214f`）并仅重启 `p10-splash`（监听 `127.0.0.1:4792`），未改动 `p10-auth`、Nginx、Mac、NUC、Go Rich 2、Splash Mini（DMG）或 iPhone App。原文件备份于 `/root/p10-20261215/session-backup/session.mjs`（SHA256 `1e4be26862a58021a3beb95b24938d7a8a6902f3c7c1d5886cef51a799e5cee8`）；回退可核对摘要后以 `install -o root -g root -m 0644 /root/p10-20261215/session-backup/session.mjs /opt/p10/splash-9f6f107/oidc/session.mjs` 恢复并执行 `systemctl restart p10-splash`。

本地执行 `node --test e2e/tests/gateway/*.test.mjs`（8/8 通过，含新增 `e2e/tests/gateway/session.test.mjs`）及 `npm run check --prefix e2e`（8/8 通过）。重启后经云端检查 `https://splash.junzerg.cn` 的 `/、/download/、/hosts/mac/、/hosts/nuc/、/hosts/go-rich-2/` 匿名导航均返回 302 跳往 `/oidc/login`，`/oidc/login` 返回 303 跳往 `https://auth.junzerg.cn/authorize`，三主机 `__server/state`、`__events` 与 `__mobile/v1/auth/projects` 匿名请求均返回 401，`p10-splash` 日志无异常。重启后各端重新登录一次即可同时在线，真实多端并发登录待机主确认。
