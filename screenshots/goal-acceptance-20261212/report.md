# Splash Goal 与 Plan 验收 · 2026-12-12

MacBook Pro，macOS Chromium Web UI，已部署 splash-server 0.2.5 的副本。两个独立 SPLASH_DATA_DIR，五个新会话、十个回合。只读合成项目只有 fare.mjs 与 test.mjs，一条成人短途断言。两方都找到了负参数异常、六岁免票边界和票价封顶缺口。测试后目录仍只有原两文件，独立服务已关闭。未改业务代码或日常数据库。

Codex 列引用用户已有验收，本次未重跑。新增截图均来自真实代理，无 fixture。现有 e2e/tests/shared/goal*.spec.ts 的模拟行为不计为真实提供商能力。

|项目|Codex 基线|Antigravity|Claude Code|
|---|---|---|---|
|认证与协议|沿用验收|agy 1.5.28 原生 ACP v1，声明 Google 登录，实际新建并推理成功|CLI 2.1.346 已登录，适配器 0.113.0 ACP v1，实际推理成功|
|Goal|结构化|命令列表含 goal、plan，无 AIR Goal，无条、计时或侧栏目标|AIR v1 _session/goal 仅 set、clear，条和侧栏同步出现|
|五步 Plan|结构化且可收起|两次各六次 update_steps，五项依次完成。作为普通工具展示，完成后折入 Worked for|默认和快速模型都只见正文，未出现结构化卡片|
|完成|完成态收起|无可收起的 Goal|报告结束后 ready，Goal 仍 active，计时停，未收起|
|模型|可切换|Gemini 4 Neon High → Hydrogen High 后成功答复|[本机映射](models.png) Default glm-5.4 → Haiku glm-5.3-flash[1m] 后成功答复，另测[目标存在时切回默认](model-active.png)|
|受阻后直接继续|原生恢复|[补发 QA-17 成功](agy-direct.png)，仅文字受阻|[文字 blocked](blocked3.png) 时状态仍 active，[补发成功](direct.png)，无原生恢复按钮|
|编辑与删除|支持|无按钮|[编辑](edit.png)、[保存](saved.png)、[确认删除后](deleted.png) 条和标记均消失|
|暂停十秒与恢复|支持|未声明，控件隐藏|未声明，控件隐藏|
|刷新、切换会话|已有验收|对话和模型保留，未虚构目标|目标与标记保留，估算耗时丢失|

## 证据和边界

[脱敏 ACP 摘要和两次五步快照](events.json) 中 agy 为两个会话，npx 为第二台隔离实例的两个 Claude 会话。首个默认 Claude 会话的 npx 未经过记录器，依据 UI 和独立库验收。两个库均无 plan 条目，捕获流均无标准 plan 事件。命令列表仅保留 goal 和 plan。未独立执行 /plan 模式，测试的是 /goal 内原生任务跟踪。

- agy [展开工具](agy-native.png)、[完成折叠](agy-finished.png)、[首轮报告](agy-report.png)。步骤 JSON 在工具行截断，完整状态见摘要。
- Claude [默认模型逐步更新正文](default3.png)、[最终报告](claude-done.png)。额外诊断会话仅给该适配器进程设置 CLAUDE_CODE_ENABLE_TASKS=1，精确搜索及直接请求任务工具仍未产生清单。安装包有 TaskCreate、TaskUpdate、TodoWrite 转换逻辑，不能推断所有 Claude 环境都缺少 Plan。模型名称来自 UI，未验证服务商底层路由。
- Claude [刷新前 11 秒](blocked3.png) → [刷新后 0 秒](blocked-refresh.png)，[切走前 42 秒](before-switch.png) → [返回 0 秒](return.png)。回合耗时仍可见。没有原生暂停与恢复动作，未用停止生成替代十秒暂停。没有收到结构化 blocked 或 complete，无法实测相应原生转换与收起。

## 修复优先级

1. Splash 计时。GoalBar.svelte 的估算时钟随组件销毁，捕获的 Claude active 快照没有 timeUsedSeconds。按会话与目标实例保存累计活跃区间，刷新时从持久记录恢复，暂停、空闲不累加，换目标清零。回归测试覆盖无上游秒数时切换及刷新。
2. agy 适配。对可信的 update_steps 工具输入校验 steps、title 和状态，映射 done 到 completed，以整份快照替换，标准 plan 优先并去重。保留原工具记录。用六次快照回归检查进度和完成收起。
3. Claude 状态说明。区分目标仍设定和回合正在运行。仅按上游状态显示受阻、完成和控制按钮。继续排查 SDK 工具开放配置及模型路由，不能依据正文复选框或回合结束推断进度。
