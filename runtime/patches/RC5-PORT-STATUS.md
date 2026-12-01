# DSH 0.2.2-rc.5 运行时移植状态（未完成，可核实）

本文件记录把运行时从 DSH **0.2.2-rc.1** 迁到 **0.2.2-rc.5** 的当前状态与证据。

当前计数（可复核）：android **223/229 应用成功（0 失败）、6 个整补丁退役 + 1 个单文件退役、0 阻塞**；**rc.5 android pins 已录制并在全新前缀上复验（223 个补丁）**。手机通道（phone-caller / run-end 生命周期）与 `companion-signals`、`provider-discovery-headers` 均已移植成功。rc.1 基线 229/229 通过；六 overlay 隔离启动 0 警告。**ohos 目标仍未移植**（`ohos-mcp-stdio-unavailable.diff` 卡在 mcp-client 重写）。

## 已完成

* `runtime/locks/dsh-0.2.2-rc.5/{package.json,package-lock.json}`
  用 `build-runtime.sh` 相同的安装配方（`npm install --save-exact --cpu=… --os=linux
  --libc=glibc --ignore-scripts`，再用 `hoist-candidates` 复装）生成；670 个包，`zod`
  由 4.4.3 升到 4.6.6，`@deepseek-ai/dsh` 版本断言通过。
  原件校验：`registry.npmjs.org` 与 `registry.npmmirror.com` 的 `0.2.2-rc.5`
  `dist.integrity` 完全一致（`sha512-cNbp12tLYLUTXaVli7zwwMjzmmEVCD1PRldg4oKtXM4+…`），
  也等于锁文件里记录的 `integrity`。
* `runtime/lib/rtbuild.py` 新增**按版本退役记录**（`pins.retired` / `pins.retiredFiles`）。
  一条退役必须写明理由，并记录它跳过的文件在**该版本上游的 sha256**（或记明上游已删除
  该文件）；每次 `patch-dsh` 都会把每条退役连同理由打印出来。没有退役记录的补丁仍然硬
  失败，不会被悄悄跳过。
* `runtime/lib/android_recipe.py` 把退役记录并入该版本的 pins 身份串（没有退役的版本
  载荷保持逐字节不变，基线 compat 哈希不受影响）。
* 逐条重锚后，android 集合里 **162 个补丁已在 rc.5 干净前缀上按 `series` 顺序应用成功**
  （含 `runPnpm` 新增 `expected` 形参、`loadNodePty` 改名、`read(headerSeq)` 日志读取、
  `resolveWorkspaceRoot` → `isExecutionWorldPath`、`fsErrorFromErrno`、typert 导出表、
  `append()` 重构等上游改动）。
* 隔离启动验证（App 真实启动参数，见下）在打过上述补丁的 rc.5 树上**通过**。

## 未完成（阻塞）

以下补丁在 rc.5 上仍无法应用，因此**没有**记录 rc.5 的 pins，`patch-dsh` 目前对
`--dsh-version 0.2.2-rc.5` 会在第一个缺失 pin 的补丁处退出（安全失败，不会产出半打补丁的
运行时）：

| 补丁 | 卡住的位置 |
| --- | --- |
| `web-preset-save-freshness.diff` | `dsh-client-ui-agent-preset/lib/client.js` 目标在 32 KB 单行内 |
| `schedule-private-scope.diff` | `dsh-schedule/lib/index.js` 的 `scheduleTaskSchema` 懒定义漂移 |
| `messages-usage-evidence.diff` / `companion-auxiliary-single-request.diff` | `dsh-llm-deepseek/lib/index.js` |
| `piai-usage-evidence.diff` / `piai-bedrock-usage-evidence.diff` / `empty-tool-name-replay.diff` / `ohos-piai-empty-models.diff` | `dsh-llm-pi-ai/lib/index.js` |
| `piai-dashscope-system-role.diff` | `@earendil-works/pi-ai` 的 `detectCompat` 已改成 `supportsDeveloperRole: isOpenAI`（本补丁想加的条件已由上游满足，但要先核实再决定退役） |
| `companion-*`（usage-receipts、lookup-answer-window、compare-output-window、screen-image、screen-piai-image、agent-model-call、public-lookup-observer、task-approval-cause、find-drafts-files、read-file-capacity、receipt-file-bytes） | 多数锚在**我们自己的**前序插入块上（如 `recallDrivers`、`prepareCompanionAuxiliaryCall`），需要按 rc.5 的链重新排序/重锚 |
| `ohos-web-converter-lazy.diff` | `dsh-tool-web/lib/index.js` 的 turndown 注释与实例构造漂移 |


## Android rc.5 出包流程（显式、可选，默认仍是 rc.1）

`build-runtime.sh` 的 `DSH_VERSION` 默认值**没有改动**（OHOS 的 `measure.sh` 与其它调用方都继承它）；
rc.5 走显式包装脚本：

```sh
runtime/tools/build-android-rc5.sh              # 两个 ABI，layered（base + engine）
runtime/tools/build-android-rc5.sh arm64-v8a    # 单个 ABI
```

脚本先做两项离线预检，任一失败则不开始构建：

1. `runtime/tools/rc5-android-identity.py` —— 从 **锁定的输入**（Ubuntu base 摘要、`locks/ubuntu-noble-*.json`
   里 extra deb 的摘要、Python 摘要）重算 `upgrade_descriptor`，断言：
   * 该描述符的参数里**没有** DSH 版本 / npm 锁 / 补丁集（源码级检查）；
   * `paths` 与 App 的 `EngineUpgrade.kt` 里的 `ENGINE_PATHS` 逐一相同（15 条）；
   * baseId 与传给它的 DSH 版本无关（同一组输入换版本重算完全一致）。
   实测（2026-12-01）：
   `arm64-v8a baseId=4e5b05da…fc38`，`x86_64 baseId=9d8240d4…3dea64`，两条 `paths` 均与 App 一致。
2. 逐补丁检查该版本是否“有 pin 或已退役”：当前 229 个选中 / 14 个退役 / **0 个无 pin**。

构建完成后脚本打印每个 ABI 的 `runtimeVersion` / `dshVersion` / `manifest.upgrade.baseId`，
与已装 rootfs 的 `etc/dsh-app/runtime.json` 对比即可确认是“原地替换引擎路径”（不搬 `/root`、不重建系统、无需卸载）。

## 发布就绪度（明确结论）

**未达发布就绪**。手机通道缺口已补齐（phone-caller / phone-run-end / companion-signals 均已在 rc.5 应用），
剩下的就绪条件是发布前的实测：在真机/真 rootfs 上跑一次原地升级，并对比 `manifest.upgrade.baseId` 与
`etc/dsh-app/runtime.json` 的实测值（arm64 计算值 `4e5b05da…6737fc38` 与 v34 现网值一致）。历史记录：
`phone-caller`（`_meta["dsh-go/phone-caller"]`：`{v:1, sessionId, runId, callId}`）与
`phone-run-end{,-schema,-retry,-live-retry}` 因 rc.5 重写 `dsh-mcp-client` 而未移植，
`companion-signals` 依赖同一个 `phoneCaller` 采集器。三者合计移除的是“工具调用归属 + run 结束回收”这层事实，
不是审批/沙箱门槛（本轮未改动任何审批/授权/沙箱行为）。要恢复需按新 `mcp-client`
（`callTool` 为 async 包装、无模块级 `opts`、`StdioConfigInput` 扩展到
`startupTimeoutMs`/`closeTimeoutMs`/`expandTemplates`）重新设计，或由使用方明确接受该缺口。

OHOS 目标未移植：`--target ohos --record` 在 `ohos-mcp-stdio-unavailable.diff` 处失败（同一处 mcp-client 重写）。

## 已登记退役（rc.5，附理由）

* 上游已覆盖：`office-converter-lazy`（包被删，`dsh-office-kit` 自己懒加载）、
  `zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-fs-parent-kind`（`fsErrorFromErrno` 已把 ENOTDIR
  归入 `FS_NOT_FOUND`）、`zzzzzzzzzz-agent-team-input-recovery`（`dsh-experimental-agent-team`
  被删，teammates 改为普通 subagent）、`zzzzzzz-input-recovery` 的
  `dsh-api-session-controller` 单文件（`hasPromptRequest` 已改为收据扫描）。
* 需要重新设计、本轮未移植（**功能缺口，不是“已适配”**）：`phone-caller`、
  `phone-caller-bundle`、`phone-run-end`、`phone-run-end-schema`、`phone-run-end-retry`、
  `phone-run-end-live-retry`（rc.5 重写了 `dsh-mcp-client` 的工具接线）；
  `provider-discovery-headers`（rc.5 重新生成了 typert 契约表）；
  `tool-schema-*` 四个（`dsh-tools` 内部 chunk 由 `shared-DTdn5dXO.js` 改名为
  `shared-DGx6D7zk.js`，需要“按版本路径映射”而不是改内容）；
  `web-composer-mobile-newline`、`web-empty-reply-notice`、
  `input-trigger-source-recovery`、`web-search-key-write-result`（rc.5 的客户端 bundle 被压成
  40–200 KB 单行，整行严格 hunk 无法锚定，需要“子行锚定”补丁形态或改用 bridge 客户端行）。

## 隔离启动验证（不触碰 live `/opt/dsh`）

用 App 真实启动形态在 stage 目录里跑（`/root/workspace/rc5-build`，不入库）：

1. `stage/opt/dsh` → 打过补丁的 rc.5 树；`stage/opt/node/bin/node` → 宿主 node 24.22.1（与
   `NODE_VERSION` 一致）；`stage/opt/dsh-go/dsh-go-bridge` 用 bridge 自己的锁 `npm ci` 装好。
2. `stage/etc/dsh-app/dsh-web.patch.yml` 用 `rtbuild.overlay_entries` 同款内容生成
   （plugin-manager `fallbackRegistries` + bridge 插入行 + `bridge_shared_rows()`），
   唯一改动是把 bridge 路径换成 stage 绝对路径（live 里是 `/opt/dsh-go/…`）。
3. 启动（`launch_template()` 的 guest env + `dsh web` 参数）：

   ```
   env -i HOME=$STAGE/root DSH_HOME=$STAGE/root/.dsh TMPDIR=$STAGE/tmp \
     PATH=… LANG=C.UTF-8 TERM=xterm-256color pnpm_config_registry=… \
     $STAGE/opt/node/bin/node $STAGE/opt/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js \
     web --patch $STAGE/etc/dsh-app/dsh-web.patch.yml --host 127.0.0.1 --port 3922 --no-open
   ```

4. 结果（实测）：

   * stdout 打印 `dsh web: http://127.0.0.1:3922/?token=…`，与 manifest
     `tokenLine.regex` 一致（App 靠这一行判定“插件全加载完、可以连”）。
   * `GET /`（无 cookie）→ **401**；`GET /?token=…` → **303** + `dsh-auth-…` cookie；
     带 cookie `GET /` → **200**（44 KB 外壳）；`GET /dsh-go/v1/inventory` → **200**，
     内容为 `{"v":1,"bridge":"0.4.0","release":{"version":"0.2.2-rc.5",…}}`。
   * `SIGTERM` → 进程干净退出（App 的停止路径）。
   * live 的 `dsh web`（port 3080，pid 26712/26722）全程未受影响。

## 本轮暴露并修掉的两个真实缺陷

* `zzzzzz-session-deletion.diff` 里 `dshGoDisposeForDeletion` 的方法修饰符在重锚时被写成
  `sync`（应为 `async`）；启动时报 `SyntaxError: Unexpected identifier`，已修正。
* 该补丁的 companion `session-deletion/core.mjs` 只由 `patch-dsh` 复制，手工重放时缺文件会
  报 `ERR_MODULE_NOT_FOUND`；验证脚本必须与 `patch-dsh` 一样把它放到
  `dsh-session-persistence-jsonl/lib/dsh-go-deletion.mjs`。

## 下一步（按收益排序）

1. 先把 21 个阻塞补丁收掉（companion 家族先按 `series` 顺序重锚，收益最大）。
2. 需要的新机制：**按版本路径映射**（`shared-*.js` 这类内部 chunk 改名）与**子行锚定**
   （压缩 bundle），两者都只改 `rtbuild.py` 的补丁读取层，不动安全门槛。
3. 收尾后：在干净前缀上 `patch-dsh --record --target android` → `--target ohos`，再用不带
   `--record` 的复跑验证哈希链与 `--target-report`，最后才切 `DSH_VERSION`。
