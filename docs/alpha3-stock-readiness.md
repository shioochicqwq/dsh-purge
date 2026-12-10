# DSH 0.2.3-alpha.3 原版基线复验

上一轮复验只确认原版 CLI 版本、Headless 帮助。Web 未进入就绪状态，且当时未收集足以归因的分阶段结果。应首先把原版 Web 启动问题与候选插件问题分开；不能仅根据出错阶段将问题归给插件。

`scripts/probe-stock-alpha3-readiness.sh` 只使用现成官方运行时、只读挂载与全新临时 HOME，在独立网络命名空间内执行。在任何阶段都不装载 dsh-purge 或其他额外插件，不读取实际 profile、不运行模型、不发外网请求；隔离失败后不重试宿主直连或外部 Web。测试 Web 首次 HTTP 响应前，单独检测网络命名空间的 loopback 是否能绑定。必要的诊断被归为固定类别，不复制原始应用日志或环境变量。

```bash
timeout -k 2 78 bash scripts/probe-stock-alpha3-readiness.sh /path/to/existing/0.2.3-alpha.3
```

- `stock-cli=0.2.3-alpha.3`：实际二进制版本。版本不符时不再执行其余步骤。
- `stock-headless-config=ok`：官方 Headless profile 的有效配置可读，不代表能完成 Headless 会话或模型调用。
- `isolated-loopback=ok`：同一网络命名空间可绑定本机回环地址，不代表应用已监听。
- `stock-web-http=…`：收到根路由的 HTTP 状态。仅 2xx 结合 HTML 证明官方 Web 壳可获取；不是浏览器渲染或登录验收。若进程退出或未就绪，只记录阶段、退出码与诊断类别。

## 候选分支的独立防护测试（2026-12-10）

RCM 已有 Node v24.19.0，无安装。**63/63 本轮通过**：

- alpha.3 委派权限文本保持及消息空值幂等（2）。
- Owner HTTP 认证、会话权限保持、备份与 CLI 卸载（25）。
- 备份刷新保护、社区管理路由准入、Host/Origin 同源防护及真实 Cordis 插件生命周期（36）。

兼容 manifest 与运行时资格名单均确认 alpha.3 仍是未认证状态。上述测试只覆盖独立防护，不视为整套插件、生产 Web、配对、认证 UI 或实际 ACP 会话已经验收。

## 原版探针的执行状态

本轮 RCM mount 不可读取现成的宿主 alpha.3 运行时；本地只验证了脚本语法和缺少官方 CLI 时停止。交给现有宿主运维会话时，模型侧返回 HTTP 402，原版探针没有产生宿主侧输出。这不是 DSH Web 的 HTTP 状态，不能用来解释上一轮 Web 未就绪的原因。原版 Web 基线仍待实跑，整套兼容状态仍是未认证。
