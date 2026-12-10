# 现有 Purge Panel 服务端入口：alpha.3 安装、加载和卸载复验

用于区分官方 Web 插件装载链路和完整 dsh-purge 产品行为。现有独立面板包的服务端 `index.js` 只导出名字和空的 `apply()`，`cordis.patch.yml` 只声明该入口。探针以固定 SHA-256 核对并原样复用这两个文件。其余元数据在临时目录缩成最小包，并移除客户端导出和依赖。因此本实验不会加载完整插件、Web 客户端、预设或额外服务，也不会改变默认授权。

```bash
timeout -k 2 125 bash scripts/probe-alpha3-panel-server-lifecycle.sh /path/to/existing/0.2.3-alpha.3
```

- 使用现成的官方 alpha.3 和 pnpm，只读挂载、临时 HOME、独立网络命名空间。缺失依赖即停止，不另装一个运行时。若已有的 pnpm 位于 Corepack cache 等挂载范围外，可用 `PROBE_PNPM_ENTRY` 指定其中的 `bin/pnpm.mjs` 或 `bin/pnpm.cjs`；只允许经元数据核对为 12.26.0 的包目录。入口哈希变化或 pnpm 版本不符都会在进入宿主前停止，此行为已用临时无害文件验证。
- 对照安装前、安装后、卸载后、恢复临时 profile 后的官方 Web 进程。真实 Loader 的 entry 和 Cordis `ACTIVE` 判定装载状态；根路由始终必须向匿名请求返回 401。
- 用官方 `dsh plugin --profile web add/remove` 安装和移除临时最小包。最后测试的是临时 profile 快照恢复，**不是**正式包的回滚命令。
- 正式 Purge 公共 CLI 的 `--uninstall` 另在隔离的合成 profile 实际执行。备份、卸载、真实文件回退及包回滚的 15 个定向用例通过，其中包回滚使用无害合成档案和桩安装器，并确认失去维护锁时不会覆盖新写入，未覆盖完整 Web 安装。
- 环境隔离验证、语法通过、插件 active、认证 UI 可见和正式完整包可用是不同结论。此探针不会测试后两项。

## dev-sg 宿主实测（2026-12-10）

复跑使用 alpha.3 现成运行时和已固定的 pnpm `.mjs` 入口。脚本 SHA-256 为 `ca67ccb8477d261b01458ec70455b3c132d7b0f3b84ac21847e50812522cfc52`，进程退出码为 0。

| 阶段 | 官方 CLI / Web Loader | 匿名 HTTP |
| --- | --- | --- |
| 安装前 | 未加载入口 | 401 |
| 官方 CLI 安装后 | 安装成功；真实 Loader 状态为 `ACTIVE` | 401 |
| 官方 CLI 卸载后 | 卸载成功；Loader 中不再有此入口 | 401 |
| 恢复装前 profile 快照后 | Loader 中无此入口 | 401 |

实测只覆盖现有面板的无操作服务端入口。未加载客户端或整包，未验证浏览器交互；快照恢复也不是正式包回滚。此前 15 个定向用例是单独的测试证据，正式插件的完整兼容状态不变。
