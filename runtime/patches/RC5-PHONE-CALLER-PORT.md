# DSH 0.2.2-rc.5 手机通道移植：phone-caller / phone-run-end 生命周期元数据

本文件记录把「工具调用归属（phone caller）+ run 结束回收（run-end lifecycle）」这层事实
从 rc.1 的补丁链移植到 **0.2.2-rc.5** 的设计、改动范围与实测证据。
工作树：`/root/workspace/rc5-runtime-port`（d0bacae + 本提交），未 push，未改主 porter 的
`runtime/patches/pins.json`、`runtime/patches/series` 与任何 rc.1 基础 `.diff`。

## 1. 结论

* 6 个补丁的 **rc.5 变体**落在 `runtime/patches/versions/0.2.2-rc.5/`（同名），由 `rtbuild.patch_file()`
  的逐版本变体机制自动选用；rc.1 继续读基础 `.diff`，一字未改。
* 用真 `patch-dsh` 在 rc.5 干净前缀上跑完整 android 链：**229 选中 / 221 应用成功（215 + 恢复的 6）、
  0 失败**；再不带 `--record` 在另一棵干净前缀复跑，哈希链一致、应用集相同。
* 仓库既有测试直接复用、**未改一行断言**：`phone-caller-batch.mjs` 4/4、`phone-caller-context.test.mjs`
  13/13、`diagnostics-tool-isolation.test.mjs` 2/2、`companion-full-host-tools.test.mjs` 4/4 全绿。
* 安全属性逐条保持（见 §3）：身份由 Host 采集、`Object.freeze`，绝不取自模型参数；
  仅在 stdio + 配置显式 opt-in + 服务端协商 `dsh-go/phone-caller` v1 时才发送；run end 只走私有请求、
  首分类终局、失败可重试但绝不重复。未新增任何审批/授权/沙箱旁路，也未放宽任何门槛。

## 2. 为什么"重写后无落点"不成立：4 个承重点在 rc.5 的等价物

rc.5 重写的是 `dsh-mcp-client` 的**内部结构**（模块级 `opts`/`client` 变成按代构造 + `current` 记录），
补丁需要的接缝全在：

| rc.1 承重点 | rc.5 等价物 |
| --- | --- |
| `syncTools(..., opts, ...)` 的模块级 `opts` | 每次 `enqueueSync(record)` 内构造的 `opts`（同一份字段集） |
| `call: (args, execution) => client.callTool(...)` | `call: async (args, execution) => { const result = await client.callTool(...) }`，`_meta` 注入点相同 |
| `!disposed && client === generation` 判"当前代" | `current.wire.client === generation && isCurrent(current)`（`record.connectedAt` 等价于旧 `connectedAt`） |
| `generation.request({method, params}, schema, {timeout})` | 同一 SDK（`@modelcontextprotocol/client@2.2.0`）的 `client.request(req, specTypeSchemas.EmptyResult, {timeout})` |
| `dsh-tools` / PTC / `contracts.d.ts` 锚点 | 逐字相同（`const { calls, signal, agent, toolSet, … } = input`、`const agent = exec.agent` 的 `base` 展开、`...exec.agent ? {agent} : {}`） |

`dsh-tools`/`dsh-tool-executor-ptc`/`dsh-mcp-client` 之外没有新增文件，也没有引入新的运行时依赖：
`emitAgentEvent`、`ToolBatchInput.log`、`agent.session` 在 rc.5 都还在；`specTypeSchemas.EmptyResult`、
`SdkError/SdkErrorCode`、`ProtocolError.isInstance` 由同一个 SDK 版本提供（`EmptyResultSchema` 在 rc.1 时代
也从未存在，是 `phone-run-end-schema` 事后改正的笔误，见 §5）。

## 3. 安全属性（逐条保持，未弱化）

1. **归属不可伪造**：`phoneCaller` 由 Host 的 batch 用 `agent.session.id` + Host 侧 Agent epoch
   （`WeakMap` 分配 `randomUUID`）生成并 `Object.freeze`；模型给的同名参数被原样保留在 `args` 里但
   永不参与归属（`phone-caller-batch.mjs` 的 `raw args ignored`/`frozen` 断言覆盖）。
2. **只在协商后发送**：`_meta["dsh-go/phone-caller"]` 仅当 `initialize` 的
   `experimental["dsh-go/phone-caller"].v === 1` 才发出；旧服务端、未 opt-in、无 host Agent 三种情况都
   退回 legacy wire（`preserves legacy wire` 三个分支断言）。
3. **只在托管本地通道 opt-in**：配置位 `dshGoPhoneCaller` 只对 `transport: "stdio"` 生效，且由 App 在
   `runtime.json` 的 `dshPatches` 含 `…-phone-caller.diff` 时才写进 overlay（`PhoneGuest.kt`），
   仓库侧不放宽这一条件。
4. **run end 是私有请求，不是工具**：走 `dsh-go/phone-run-end` 请求 + `EmptyResult` 校验；
   身份沿用首调用的 `{sessionId, runId}`，首个 completion 分类终局，重复 end 不重发
   （`refusal`/`retained once` 断言）。
5. **不夹带原因文本**：`completion` 只有 `completed | other | unknown`，`reason` 的 body 不外发
   （`end classification is finite and never forwards reason bodies`）。
6. **审批/授权/来源/沙箱**：本组补丁完全不触碰这些路径（`tools/pre-execute`、approval、sandbox 无改动）；
   本移植未新增任何 fallback。

## 4. 六个变体的内容（与 rc.1 原补丁一一对应）

| 变体（`versions/0.2.2-rc.5/`） | 文件 | 与 rc.1 的差别 |
| --- | --- | --- |
| `…zzzz-phone-caller.diff` | `types/batch.js`、`types/pipeline.js`、`types/contracts.d.ts`、PTC `index.js`、`mcp-client/lib/index.js`、`lib/types/{index,tools}.d.ts` | `opts` 改为 `enqueueSync` 内构造；`call` 闭包从表达式改写为 rc.5 的 async 体 |
| `…zzzz-phone-caller-bundle.diff` | `dsh-tools/lib/pipeline.js`（bundle） | 采集段与 listen 段逐字同 rc.1，缩进/引号跟随 rc.5 bundle |
| `…zzzzz-phone-run-end.diff` | `types/batch.js`、`types/events.d.ts`、`mcp-client/lib/index.js`、`lib/types/tools.d.ts` | `opts` 内联 `onPhoneCall`；"当前代"判定换成 `current.wire.client === generation && isCurrent(current)` |
| `…zzzzzz-phone-run-end-schema.diff` | `mcp-client/lib/index.js` | 保持 rc.1 的两步形态（先 `EmptyResultSchema`，本补丁改正为 `EmptyResult`），与 rc.1 的补丁边界一致 |
| `…zzzzzzz-phone-run-end-retry.diff` | `mcp-client/lib/index.js` | 保留 end 的 Map 与 `deliverPhoneEnds()` 同上；"当前活连接"取自 `current` 记录 |
| `…zzzzzzzz-phone-run-end-live-retry.diff` | `mcp-client/lib/index.js` | 1s 有界重试与 `dispose()` 清理，逐字同 rc.1 |

## 5. 已知的、与本移植无关的两个既有缺陷（各自需另立一项）

### 5.1 `parentAgent` 无源引用：阻断任何 Agent 创建

rc.5 上 `zzzzzz-session-deletion.diff` 的重锚在 `dsh-agent-loop/lib/index.js` 的 `initializeAgent` 里留下了
一个无源引用：

```js
if (parentAgent !== void 0) ownerCtx.get("sessionPersistence")?.dshGoDeletion?.assertAdmit(parentAgent.id);
```

rc.5 的这个函数没有 `parentAgent`（rc.1 有），所以**任何** Agent 创建都抛
`ReferenceError: parentAgent is not defined`。证据：在只有 215 个补丁、完全不含手机补丁的树上
（`runtime/.work/rc5-work`）跑同一测试，13 个用例全失败于同一行——与本移植无关，且早于本移植存在。

本文件的 4 项测试结果是在**私有的验证树**上取得的：该树 = 221 补丁树，仅把上面那一行删掉
（rc.5 无 parent 身份可 admit，`assertAdmit(id)` 保留），不进入任何提交内容。修复该补丁属于另一项工作。

### 5.2 `test_patch_dsh.py::test_shipped_patch_parses_against_pins` 与 `retiredFiles` 不同步

`python3 -I runtime/tests/test_patch_dsh.py`：33 项里 1 项失败，且**与本移植无关**——
该用例用"基础 `.diff` 的文件集"去比对 `pins["patches"][name][version]` 的键，没有算上
`retiredFiles`（rc.5 为 `zzzzzzz-input-recovery.diff` 的
`node_modules/@deepseek-ai/dsh-api-session-controller/lib/index.js` 单独登记了单文件退役）。
证据：把本提交新增的 6 个变体临时移出目录后单跑该用例，仍以完全相同的差异失败。

## 6. 主 porter 接线（三项，均在 pins/series 侧，未由本提交代改）

1. 删除退役记录：`pins.json` → `retired["0.2.2-rc.5"]` 里这 6 个键：
   * `zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-caller-bundle.diff`
   * `zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-caller.diff`
   * `zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-run-end.diff`
   * `zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-run-end-schema.diff`
   * `zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-run-end-retry.diff`
   * `zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-run-end-live-retry.diff`
   （`dsh_retirements()` 会在"既退役又有该版本 pin"时硬失败，所以必须先删退役再记录。）
2. 合并下面这份 pin 片段到 `pins.json` 的 `patches`（rc.5 记录，来自真跑 `--record`）：

```json
{
  "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-caller-bundle.diff": {
    "0.2.2-rc.5": {
      "node_modules/@deepseek-ai/dsh-tools/lib/pipeline.js": {
        "after": "89ddf666e152410046e3add732ee6af82cbb8151d831dd7f1995f38c8a2d89eb",
        "before": "679072e59502fc211ac2336f5b3146a96c98636b30846ec70433db42d82a7abb"
      }
    }
  },
  "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-caller.diff": {
    "0.2.2-rc.5": {
      "node_modules/@deepseek-ai/dsh-mcp-client/lib/index.js": {
        "after": "bd9a5b8fb0496fb04e5b029f95927b4fa2b914443df4b4d134307ec6437d536f",
        "before": "879b2364e28563626697dd5e3dcf64dcae61dd215dc8f21b283cb7616a672bde"
      },
      "node_modules/@deepseek-ai/dsh-mcp-client/lib/types/index.d.ts": {
        "after": "395bf51cc1c56b5d56df0db4c1c9ec0f7f69b21f24e22a09d45dfee773df970c",
        "before": "653f5a0511f31e78cbdef9e71aa40ea55ec890029b3c1a2ccd811962b976a172"
      },
      "node_modules/@deepseek-ai/dsh-mcp-client/lib/types/tools.d.ts": {
        "after": "48aad860fa17ce7a07e95aecc034b3b4970ae18d6b36833195d60b605b24ddcb",
        "before": "03adc463bb365dc4cd3617f751508a6729bd4d42eb498e012a5a2444e2ddf4bf"
      },
      "node_modules/@deepseek-ai/dsh-tool-executor-ptc/lib/index.js": {
        "after": "d40583d98afede310188a4c4fa343a999d84dc670fd8206be11ea34e3951c4f2",
        "before": "ce5425f21f6da7eaf5d660979d4e69159f47446f612ccf9553d4e2636a30d86a"
      },
      "node_modules/@deepseek-ai/dsh-tools/lib/types/batch.js": {
        "after": "8eb2502b87abbbbcb50489fe4c56e9925bda12c20f6c098a336bd401beac5064",
        "before": "fc31ae28425535a39eb2fa0b17d14294b186cea0e3a7951333cccbc6e6f07c3b"
      },
      "node_modules/@deepseek-ai/dsh-tools/lib/types/contracts.d.ts": {
        "after": "f51b4ddd78e0a82552b84303c2621b173330cd2ba41e4b9ee7fe55b690a39192",
        "before": "1fd69b43c0062cfaf46bbdb76c11cdff26bfc03361ad6922923e509c8448deb7"
      },
      "node_modules/@deepseek-ai/dsh-tools/lib/types/pipeline.js": {
        "after": "2a59475dfd4a5924be81a64e86025bb83782df99629b0ab43897af3dd27fbf90",
        "before": "7124b0e658b0719d84dde773883fbb44675c11f39176936f0c75c3ecf66e8301"
      }
    }
  },
  "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-run-end.diff": {
    "0.2.2-rc.5": {
      "node_modules/@deepseek-ai/dsh-mcp-client/lib/index.js": {
        "after": "657b993593197790205c3f1fdc9fe79e02b03cde0b20a9f278ee4c482ec9040d",
        "before": "bd9a5b8fb0496fb04e5b029f95927b4fa2b914443df4b4d134307ec6437d536f"
      },
      "node_modules/@deepseek-ai/dsh-mcp-client/lib/types/tools.d.ts": {
        "after": "3ccd3532b2dba5e912245119995a79ed28e284bf05865bb0ec2ee1a683f427f2",
        "before": "48aad860fa17ce7a07e95aecc034b3b4970ae18d6b36833195d60b605b24ddcb"
      },
      "node_modules/@deepseek-ai/dsh-tools/lib/types/batch.js": {
        "after": "7e42960b681c68ecd0e59ae8979a892c28c185ce219627b3654d4875c76da999",
        "before": "8eb2502b87abbbbcb50489fe4c56e9925bda12c20f6c098a336bd401beac5064"
      },
      "node_modules/@deepseek-ai/dsh-tools/lib/types/events.d.ts": {
        "after": "2a8c42015d2cf4f276ce1ddc507e87ed03353a34b45d64fe45639333489941a4",
        "before": "d9b88e373fb94f038c2ee76a30c45fdcd34bd8cca39cef7cd09a8d56de352ac9"
      }
    }
  },
  "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-run-end-schema.diff": {
    "0.2.2-rc.5": {
      "node_modules/@deepseek-ai/dsh-mcp-client/lib/index.js": {
        "after": "0b070b2013fc4c299bacb0f2923a3fc46a94160f79491900a2c89ee3490a8d02",
        "before": "657b993593197790205c3f1fdc9fe79e02b03cde0b20a9f278ee4c482ec9040d"
      }
    }
  },
  "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-run-end-retry.diff": {
    "0.2.2-rc.5": {
      "node_modules/@deepseek-ai/dsh-mcp-client/lib/index.js": {
        "after": "6733a376f82be9e0ee106d715ffe2ab6bf3d8cdd67c58754064a3b037e30b220",
        "before": "0b070b2013fc4c299bacb0f2923a3fc46a94160f79491900a2c89ee3490a8d02"
      }
    }
  },
  "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-phone-run-end-live-retry.diff": {
    "0.2.2-rc.5": {
      "node_modules/@deepseek-ai/dsh-mcp-client/lib/index.js": {
        "after": "b1d31ff56e686c8b713ce9338377a25d71625736d99f6bd6cbabd269b40c9980",
        "before": "6733a376f82be9e0ee106d715ffe2ab6bf3d8cdd67c58754064a3b037e30b220"
      }
    }
  }
}
```

3. 复跑校验（应与本文件 §7 数字一致）：

```sh
cd runtime
# 干净前缀上记录（或先删掉上面的 pin 片段再记录）
python3 -I lib/rtbuild.py patch-dsh --prefix <rc.5-干净前缀> --dsh-version 0.2.2-rc.5 \
  --target android --record
# 另一棵干净前缀上做纯校验（哈希链 + 应用集）
python3 -I lib/rtbuild.py patch-dsh --prefix <rc.5-干净前缀2> --dsh-version 0.2.2-rc.5 --target android
```

`series`、`targetSets`、基础 `.diff` 都不需要改：文件名与顺序不变，只是 rc.5 读变体。

## 7. 实测证据（本机，2026-12-01）

1. `patch-dsh --dsh-version 0.2.2-rc.5 --target android --record`：
   `selected 229 of 266`，`221` 个补丁应用（215 原有 + 6 恢复），0 失败；`--out` 记录的名单里包含这 6 个。
2. 同一组变体、另一棵干净前缀、不带 `--record`：通过；`applied` 名单与第 1 步逐项相同；两棵树
   `dsh-tools/lib`、`dsh-mcp-client/lib` 的 `diff -rq` 完全一致。
3. 语法闸门：对 5 个被改的 `.js` 跑 `node --input-type=module --check`，全部通过。
4. 测试（`DSH_PREFIX=<221 补丁验证树，仅删除 §5.1 那一行用于跑用例>`；下面这些跑在
   **直接用已提交的 6 个变体重录出来的树**上，不是作者目录）：

```sh
node --experimental-vm-modules --test runtime/tests/phone-caller-batch.mjs        # 4 pass
node --test runtime/tests/phone-caller-context.test.mjs                          # 13 pass
node --test runtime/tests/diagnostics-tool-isolation.test.mjs                    # 2 pass
node --test runtime/tests/companion-full-host-tools.test.mjs                     # 4 pass
```

5. 补丁机制单测 `python3 -I runtime/tests/test_patch_dsh.py`：33 项 / 32 通过 / 1 个既有失败（§5.2），
   与本移植无关，移出本提交的 6 个变体后同样失败。

覆盖到的行为：归属与 turn 稳定/区分、延迟调用保留已准入 turn、PTC 继承外层 caller 且自带取消信号、
无 host Agent/未 opt-in/旧服务端保持 legacy、真实 `turn/end` 触发私有 ACK、换代后 end 落到新连接、
丢失的 end 保留并在下一连接只投一次、同连接 drop 走 SDK `RequestTimeout` + 1s 有界重试且 ACK 后不重复、
dispose 取消重试计时器、对端拒绝即终局且不影响后续 end、三种未协商情况不发送。

## 8. 未做的事

* 没有 push，没有触发云编译，没有安装/触碰真机（全部为 mock fixture：`runtime/tests/fixtures/phone-caller-mcp.mjs`）。
* 没有改 `pins.json` / `series` / 任何 rc.1 基础 `.diff`；§6 的三项留给主 porter。
* 没有动 `companion-signals`（它对 `phoneCaller` 的锚点已随本移植重新存在，见 §9），也没有动
  §5 的两个既有缺陷。
* 补丁文件名不变，所以 `patch-dsh --out` 产出的 `dshPatches` 名单里仍会有
  `…-phone-caller.diff`，App 的 `PhoneGuest.kt` 判据（`CALLER_PATCH`）无需任何改动即恢复
  `dshGoPhoneCaller: true` 的写入；在只装旧运行时（无该补丁）的设备上它仍然不写，保持 legacy。

## 9. 与 companion-signals 的衔接

`companion-signals` 的第二个 hunk 正锚在
`phoneCaller = Object.freeze({ sessionId: agent.session.id, runId: `${epoch}:${input.log.turn}` });`
之后的 `if (maxParallelToolCalls !== void 0 …)` 上。本移植在 `dsh-tools/lib/pipeline.js`（bundle）里保持了
这两行**逐字不变**，因此该补丁后续重锚不需要为了匹配而放宽任何身份/确认语义；它目前仍是 rc.5 的退役项，
属于独立的一轮工作。

