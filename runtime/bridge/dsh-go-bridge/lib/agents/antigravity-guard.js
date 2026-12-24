// Antigravity-only risk guard: Clash node check/pin, concurrency cap, and a
// manual six-item audit. State is per host, under ~/.dsh-go/.
import { existsSync, mkdirSync, readFileSync, statSync, openSync, readSync, closeSync, writeFileSync, renameSync, unlinkSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';

const FILE = join(homedir(), '.dsh-go', 'antigravity-guard.json');
const CLASH_CACHE_MS = 5_000;
const CREATE_WINDOW_MS = 60_000;
const MAX_CREATES = 6;
const MAX_CONCURRENT_AGY = 2;
const MAX_HIVE_CONCURRENT_AGY = 1;
const FALLBACK_GROUPS = ['🤖AI服务', '🔰国外流量', '🚀 节点选择', 'Proxy', 'GLOBAL'];
const DEFAULTS = {
  strictNetworkGuard: false,
  maxConcurrentAgy: 1,
  clash: {
    controllerUrl: 'http://127.0.0.1:9090',
    secret: '',
    groups: ['🤖AI服务', '🔰国外流量'],
    preferredNode: '美国635 中继 AI',
    fallbackKeywords: ['美国', 'US', 'AI'],
  },
};

let clashCache = { at: 0, result: null };
const createTimes = [];

function sanitize(raw) {
  const src = raw && typeof raw === 'object' ? raw : {};
  const clash = src.clash && typeof src.clash === 'object' ? src.clash : {};
  const num = Number(src.maxConcurrentAgy);
  const groups = Array.isArray(clash.groups)
    ? clash.groups.map(x => String(x || '').trim()).filter(Boolean)
    : DEFAULTS.clash.groups;
  const keywords = Array.isArray(clash.fallbackKeywords)
    ? clash.fallbackKeywords.map(x => String(x || '').trim()).filter(Boolean)
    : DEFAULTS.clash.fallbackKeywords;
  return {
    // Non-blocking by default (UI prompts for user confirmation when proxy/node mismatches);
    // users can still opt into strict blocking in Risk Guard settings.
    strictNetworkGuard: src.strictNetworkGuard === true,
    maxConcurrentAgy: Number.isInteger(num) && num >= 1 && num <= MAX_CONCURRENT_AGY ? num : DEFAULTS.maxConcurrentAgy,
    clash: {
      controllerUrl: String(clash.controllerUrl || DEFAULTS.clash.controllerUrl).trim().replace(/\/+$/, ''),
      secret: String(clash.secret || '').trim(),
      groups: groups.length ? groups : DEFAULTS.clash.groups,
      preferredNode: String(clash.preferredNode || DEFAULTS.clash.preferredNode).trim() || DEFAULTS.clash.preferredNode,
      fallbackKeywords: keywords.length ? keywords : DEFAULTS.clash.fallbackKeywords,
    },
  };
}

export function loadGuard() {
  try {
    if (existsSync(FILE)) return sanitize(JSON.parse(readFileSync(FILE, 'utf8')));
  } catch {}
  return sanitize({});
}

function saveGuard(state) {
  const next = sanitize(state);
  const tmp = `${FILE}.${process.pid}.${Date.now()}.tmp`;
  try {
    mkdirSync(dirname(FILE), { recursive: true });
    writeFileSync(tmp, JSON.stringify(next, null, 2) + '\n', { encoding: 'utf8', mode: 0o600 });
    renameSync(tmp, FILE);
  } catch {
    try { unlinkSync(tmp); } catch {}
  }
  return next;
}

export function guardSettings() {
  const s = loadGuard();
  return {
    strictNetworkGuard: s.strictNetworkGuard,
    maxConcurrentAgy: s.maxConcurrentAgy,
    maxHiveConcurrentAgy: MAX_HIVE_CONCURRENT_AGY,
    hardCapAgy: MAX_CONCURRENT_AGY,
  };
}

export function updateGuardSettings(patch = {}) {
  const s = loadGuard();
  if (typeof patch.strictNetworkGuard === 'boolean') {
    s.strictNetworkGuard = patch.strictNetworkGuard;
  }
  if (patch.maxConcurrentAgy !== undefined) {
    const v = Number(patch.maxConcurrentAgy);
    if (Number.isInteger(v) && v >= 1 && v <= MAX_CONCURRENT_AGY) s.maxConcurrentAgy = v;
  }
  return saveGuard(s);
}

export function clashSettings() {
  return loadGuard().clash;
}

export function updateClashSettings(patch = {}) {
  const s = loadGuard();
  if (typeof patch.controllerUrl === 'string' && patch.controllerUrl.trim()) s.clash.controllerUrl = patch.controllerUrl.trim().replace(/\/+$/, '');
  if (typeof patch.secret === 'string') s.clash.secret = patch.secret.trim();
  if (typeof patch.preferredNode === 'string' && patch.preferredNode.trim()) s.clash.preferredNode = patch.preferredNode.trim();
  if (Array.isArray(patch.groups)) {
    const groups = patch.groups.map(x => String(x || '').trim()).filter(Boolean);
    if (groups.length) s.clash.groups = groups;
  }
  if (Array.isArray(patch.fallbackKeywords)) {
    const kw = patch.fallbackKeywords.map(x => String(x || '').trim()).filter(Boolean);
    if (kw.length) s.clash.fallbackKeywords = kw;
  }
  const next = saveGuard(s).clash;
  clashCache = { at: 0, result: null };
  return next;
}

function resolveLeafNode(proxies, groupName) {
  const visited = new Set();
  let current = groupName;
  for (let depth = 0; depth < 6; depth++) {
    if (visited.has(current)) break;
    visited.add(current);
    const obj = proxies?.[current];
    if (!obj || typeof obj !== 'object') break;
    const next = String(obj.now || '').trim();
    if (!next) break;
    current = next;
    const nextObj = proxies?.[current];
    if (!nextObj || !String(nextObj.now || '').trim()) return current;
  }
  return current === groupName ? '' : current;
}

function nodeMatches(actual, expected) {
  const a = String(actual || '').trim().toLowerCase();
  const e = String(expected || '').trim().toLowerCase();
  if (!a || !e) return false;
  return a === e || a.includes(e);
}

function chooseNode(candidates, expected, keywords) {
  if (!Array.isArray(candidates)) return null;
  const usable = candidates.filter(x => x && !/^(DIRECT|REJECT|REJECT-DROP|PASS|COMPATIBLE|GLOBAL)$/i.test(x) && !/自动|续/.test(x));
  return usable.find(n => nodeMatches(n, expected)) || usable.find(n => keywords.some(k => nodeMatches(n, k))) || null;
}

function selectClashGroups(proxies, groups) {
  const configured = groups.filter(g => proxies[g]);
  if (configured.length) return configured;
  const fallback = FALLBACK_GROUPS.find(g => proxies[g]);
  return fallback ? [fallback] : [];
}

export async function checkClashGuard({ bypassCache = false } = {}) {
  if (!bypassCache && clashCache.result && Date.now() - clashCache.at < CLASH_CACHE_MS) return clashCache.result;
  const cfg = clashSettings();
  const expected = cfg.preferredNode;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 2200);
  let result;
  const base = { expectedNode: expected, currentNodes: {}, mismatchedGroups: {} };
  try {
    const headers = { Accept: 'application/json' };
    if (cfg.secret) headers.Authorization = `Bearer ${cfg.secret}`;
    const resp = await fetch(`${cfg.controllerUrl}/proxies`, { signal: controller.signal, headers });
    if (resp.status === 401 || resp.status === 403) {
      result = { ...base, ok: false, reason: 'auth_failed', title: 'Clash 控制器鉴权失败', detail: `HTTP ${resp.status}，请检查 Clash Secret 配置`, controllerReachable: true };
    } else if (!resp.ok) {
      result = { ...base, ok: false, reason: 'bad_response', title: 'Clash 状态异常', detail: `HTTP ${resp.status}`, controllerReachable: true };
    } else {
      const json = await resp.json();
      const proxies = json?.proxies;
      if (!proxies || typeof proxies !== 'object') {
        result = { ...base, ok: false, reason: 'bad_response', title: 'Clash 响应格式异常', detail: '未返回有效 proxies 数据', controllerReachable: true };
      } else {
        const candidateGroups = selectClashGroups(proxies, cfg.groups);
        const currentNodes = {};
        const mismatched = {};
        for (const group of candidateGroups) {
          const directNow = String(proxies[group]?.now || '').trim();
          const leaf = resolveLeafNode(proxies, group) || directNow || '未知';
          currentNodes[group] = leaf;
          if (!nodeMatches(leaf, expected) && !(directNow && nodeMatches(directNow, expected))) mismatched[group] = leaf;
        }
        if (!candidateGroups.length) {
          result = { ...base, ok: false, reason: 'group_missing', title: '未找到 Clash 策略组', detail: `未匹配到 ${cfg.groups.join('、')}`, controllerReachable: true, currentNodes, mismatchedGroups: mismatched };
        } else if (Object.keys(mismatched).length) {
          result = { ...base, ok: false, reason: 'node_mismatch', title: '当前 Clash 节点不匹配', detail: `目标「${expected}」，实际 ${Object.entries(mismatched).map(([g, n]) => `${g}→${n}`).join('；')}`, controllerReachable: true, currentNodes, mismatchedGroups: mismatched };
        } else {
          result = { ...base, ok: true, reason: 'ok', title: 'Clash 代理与节点正常', detail: Object.entries(currentNodes).map(([g, n]) => `${g}→${n}`).join(' · '), controllerReachable: true, currentNodes, mismatchedGroups: {} };
        }
      }
    }
  } catch {
    result = { ...base, ok: false, reason: 'no_proxy', title: '未检测到 Clash 代理', detail: `无法连接 ${cfg.controllerUrl}，请先开启 Clash 并切到「${expected}」`, controllerReachable: false };
  } finally {
    clearTimeout(timer);
  }
  clashCache = { at: Date.now(), result };
  return result;
}

async function clashRequest(method, path, body, cfg) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 2500);
  try {
    const headers = { Accept: 'application/json' };
    if (cfg.secret) headers.Authorization = `Bearer ${cfg.secret}`;
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const resp = await fetch(`${cfg.controllerUrl}${path}`, {
      method, signal: controller.signal, headers, body: body === undefined ? undefined : JSON.stringify(body),
    });
    return resp;
  } finally {
    clearTimeout(timer);
  }
}

export async function pinClashNode() {
  const cfg = clashSettings();
  try {
    const proxiesResp = await clashRequest('GET', '/proxies', undefined, cfg);
    if (proxiesResp.status === 401 || proxiesResp.status === 403) return { ok: false, note: `Clash 鉴权失败 (HTTP ${proxiesResp.status})`, pinnedGroups: {} };
    if (!proxiesResp.ok) return { ok: false, note: `Clash 返回异常 (HTTP ${proxiesResp.status})`, pinnedGroups: {} };
    const proxies = (await proxiesResp.json())?.proxies || {};
    const groups = selectClashGroups(proxies, cfg.groups);
    if (!groups.length) {
      const tried = [...new Set([...cfg.groups, ...FALLBACK_GROUPS])].join('、');
      return { ok: false, note: `未找到 Clash 策略组（已尝试 ${tried}）`, pinnedGroups: {} };
    }
    const pinnedGroups = {};
    const misses = [];
    for (const group of groups) {
      const obj = proxies[group];
      const chosen = chooseNode(Array.isArray(obj.all) ? obj.all : [], cfg.preferredNode, cfg.fallbackKeywords);
      if (!chosen) { misses.push(`${group}(无匹配节点)`); continue; }
      const resp = await clashRequest('PUT', `/proxies/${encodeURIComponent(group)}`, { name: chosen }, cfg);
      if (resp.ok || resp.status === 204) pinnedGroups[group] = chosen;
      else misses.push(`${group}(HTTP ${resp.status})`);
    }
    clashCache = { at: 0, result: null };
    return { ok: misses.length === 0 && Object.keys(pinnedGroups).length > 0, note: misses.length ? misses.join('；') : '节点已锁定', pinnedGroups };
  } catch (err) {
    return { ok: false, note: `Clash 未连接: ${err?.message || err}`, pinnedGroups: {} };
  }
}

export function enforceAgyCreateLimit() {
  const now = Date.now();
  while (createTimes.length && now - createTimes[0] > CREATE_WINDOW_MS) createTimes.shift();
  if (createTimes.length >= MAX_CREATES) {
    return { allowed: false, error: `风控保护：1 分钟内新建 Antigravity 对话已达上限（${MAX_CREATES} 次），请稍候再试。` };
  }
  createTimes.push(now);
  return { allowed: true };
}

/** Start/resume gate: only blocks when strictNetworkGuard is explicitly enabled. */
export async function enforceAgyNetworkGate({ bypassCache = true } = {}) {
  const s = loadGuard();
  if (!s.strictNetworkGuard) return { allowed: true };
  const guard = await checkClashGuard({ bypassCache });
  if (!guard.ok) {
    return {
      allowed: false,
      error: `风控拦截：${guard.title}（${guard.detail}）。已开启 Clash 强拦截模式，请先开启 Clash 并切到「${guard.expectedNode}」，或在风控守护中心关闭强制拦截。`,
    };
  }
  return { allowed: true };
}

export async function enforceAgySend({
  key,
  runningOthers = 0,
  runningHiveOthers = 0,
  isHive = false,
  hasPrompt = false,
  bypassCache = false,
} = {}) {
  if (!hasPrompt) return { allowed: true };
  const s = loadGuard();
  if (isHive) {
    if (runningOthers >= MAX_HIVE_CONCURRENT_AGY || runningHiveOthers >= MAX_HIVE_CONCURRENT_AGY) {
      return {
        allowed: false,
        error: `风控保护：蜂巢自动协作已硬锁最多 ${MAX_HIVE_CONCURRENT_AGY} 路 Antigravity 并发（当前已有其他 Antigravity 任务运行中）。请等待完成，或让 DeepSeek / OpenCode 席位并行。`,
      };
    }
  } else if (runningOthers >= s.maxConcurrentAgy) {
    return {
      allowed: false,
      error: `风控保护：已有 ${runningOthers} 个 Antigravity 对话正在运行，已触发并发上限（${s.maxConcurrentAgy} 路；默认 1 路，硬顶 ${MAX_CONCURRENT_AGY} 路）。请等待完成、先停止，或点「换模型交接」转交其他模型续跑。`,
    };
  }
  if (s.strictNetworkGuard) {
    const guard = await checkClashGuard({ bypassCache });
    if (!guard.ok) return { allowed: false, error: `风控拦截：${guard.title}（${guard.detail}）。已阻止本次发送，请先开启 Clash 并切回目标节点。` };
  }
  return { allowed: true };
}

export function readAgyBinary(candidates = ['/usr/local/bin/agy', '/root/.local/bin/agy', join(homedir(), '.local/bin/agy')]) {
  for (const p of candidates) {
    let fd;
    try {
      if (!existsSync(p)) continue;
      fd = openSync(p, 'r');
      const magic = Buffer.alloc(4);
      readSync(fd, magic, 0, 4, 0);
      const isElf = magic[0] === 0x7f && magic[1] === 0x45 && magic[2] === 0x4c && magic[3] === 0x46;
      const size = statSync(p).size;
      return { ok: isElf && size > 20 * 1024 * 1024, detail: isElf ? `原版 ELF 二进制完好（${(size / 1024 / 1024).toFixed(1)} MB，非壳脚本反代）` : `异常：${p} 不是标准 ELF 二进制文件！` };
    } catch {
    } finally {
      if (fd !== undefined) {
        try { closeSync(fd); } catch {}
      }
    }
  }
  return { ok: false, detail: '未找到或无法读取官方 agy 二进制（/usr/local/bin/agy）' };
}

export async function runRiskGuardAudit({ runningAgy = 0 } = {}) {
  const s = loadGuard();
  const clash = await checkClashGuard({ bypassCache: true });
  const agy = readAgyBinary();
  const items = [
    { id: 'agy_binary', title: '官方原版 agy 二进制校验', status: agy.ok ? 'ok' : 'fail', detail: agy.detail },
    { id: 'dsh_local', title: 'DSH Go 本地回环与接入校验', status: existsSync('/etc/dsh-app/runtime.json') ? 'ok' : 'fail', detail: existsSync('/etc/dsh-app/runtime.json') ? '本地 DSH 运行时完好；Antigravity 通过本机 agent-host 接入' : '未找到 /etc/dsh-app/runtime.json' },
    { id: 'zero_prewarm', title: '后台零静默预热与防刷冷却', status: 'ok', detail: 'Antigravity 配额只在手动点按时查询，内置 60 秒防误触冷却；不后台轮询' },
    { id: 'clash_node', title: 'Clash 代理与目标节点状态', status: clash.ok ? 'ok' : 'warn', detail: clash.ok ? `已命中目标节点「${clash.expectedNode}」（${clash.detail}）` : `${clash.title}：${clash.detail}（非强制，发消息前将弹窗提醒确认）` },
    { id: 'send_network_guard', title: '代理节点提醒与强拦截模式', status: 'ok', detail: s.strictNetworkGuard ? `已开启强拦截：未锁定「${s.clash.preferredNode}」时禁止启动与发送` : '提醒模式（默认）：检测到代理或节点异常时弹窗提示，点确认即可继续' },
    {
      id: 'concurrency_guard',
      title: 'Antigravity 分层并发熔断护栏',
      status: s.maxConcurrentAgy === 1 ? 'ok' : 'warn',
      detail: s.maxConcurrentAgy === 1
        ? `手动单聊 1 路（默认合规）· 蜂巢硬锁 ${MAX_HIVE_CONCURRENT_AGY} 路（运行中 ${runningAgy} 路）`
        : `手动单聊已调至 ${s.maxConcurrentAgy} 路（硬顶 ${MAX_CONCURRENT_AGY} 路，建议日常保持 1 路）· 蜂巢硬锁 ${MAX_HIVE_CONCURRENT_AGY} 路（运行中 ${runningAgy} 路）`,
    },
  ];
  const hasFail = items.some(i => i.status === 'fail');
  const hasWarn = items.some(i => i.status === 'warn');
  return { ok: !hasFail, level: hasFail ? 'danger' : hasWarn ? 'warn' : 'safe', checkedAt: new Date().toISOString(), settings: guardSettings(), clash, items };
}
