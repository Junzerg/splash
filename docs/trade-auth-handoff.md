# Splash 与 Trade 统一认证交接 · 2026-12-13 SGT

本次由 Mac 上的 Alpha-Climber 会话统筹。先核对两仓的分支、提交和未提交改动。主方案、现场待验项和回退顺序见 Alpha-Climber 的 `main` 分支 `docs/v3/P1.0-HANDOVER.md`。Trade 本地工程基线为 `9946ada7`，Splash 观察基线为 `dev/junzerg` 的 `2ecede56`。两仓独立构建和回退。

先读 [AGENTS.md](../AGENTS.md)、[iPhone 交接](iphone-app-handoff.md#freeze)和[验收矩阵](iphone-acceptance.md#freeze)。现有 iOS 里程碑已冻结，新版仍待机主验收。保留原验收基线，单独验证认证改动。不要重新启动旧 Goal、扩大 UI 范围或启动[手机远程开发实战](remote-development.md)。

## 首先复核的兼容性问题

- 目标是在独立身份入口使用同一个人账号和 TOTP。Splash 和 Trade 分别作为 OpenID Connect 客户端，由各自服务端完成授权码交换并维护应用会话。两边不交换业务令牌，不以跨应用免登录为验收条件。
- [网关](../deploy/cloud-junzerg/mobile-auth.mjs)根据 Splash 公网主机名推导上游 Cookie 名，只接受同源的登录、双因素及继续跳转，每次访问还会复核上游会话。直接切换认证域名会破坏这些假设。先用隔离用例复现，再验证从独立登录页安全返回 Splash 的路径。保留现有入口供回退，不能简单放宽跳转目标或共享父域 Cookie。
- [iPhone 登录](../ios/Splash/GatewayServer.swift)使用临时系统浏览器会话。保留回调校验、一次性交换、分主机凭证存储，以及网关会话与主机令牌的独立校验。不要在 App 放入服务端密钥。核对[移动端协议](../deploy/cloud-junzerg/mobile-auth.md)及[路由模板](../deploy/cloud-junzerg/nginx-splash.junzerg.cn.conf.example)，模板不能证明线上已开通所有主机。

## 验证与交付

在仓库根运行 `node --test e2e/tests/gateway/mobile-auth.test.mjs`。交接时原有同源模拟用例通过。新增用例应覆盖跨域回跳、取消与重放、失效和撤销、认证服务中断、Mac 与 NUC 路由互用凭证被拒。保留直连与 Web 登录回归。使用独立 `SPLASH_DATA_DIR` 和合成数据。涉及原生路径时在 Mac 按项目规范运行 `just ios-test` 并更新 iPhone 交接，区分模拟器和真机证据。

本页不授权接触真实会话、生产账户、部署、重启服务、真机安装、签名发布或 TestFlight 上传。NUC 上既有的两个发布脚本工作区改动未纳入本次交接。
