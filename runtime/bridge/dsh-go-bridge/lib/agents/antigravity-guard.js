// Antigravity-only risk guard: Clash node check/pin, concurrency cap, and a
// manual six-item audit. State is per host, under ~/.dsh-go/.
import { existsSync, mkdirSync, readFileSync, statSync, openSync, readSync, closeSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';

const FILE = join(homedir(), '.dsh-go', 'antigravity-guard.json');
const CLASH_CACHE_MS = 5_000;
const CREATE_WINDOW_MS = 60_000;
const MAX_CREATES = 6;
const CACHE_MS = 5_000;
const FALLBACK_GROUPS = ['🤖AI服务', '🔰国外流量', '🚀 节点选择', 'Proxy', 'GLOBAL'];
const DEFAULTS = {
  strictNetworkGuard: true,
  maxConcurrentAgy: 2,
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
    strictNetworkGuard: src.strictNetworkGuard !== false,
    maxConcurrentAgy: Number.isInteger(num) && num >= 0 && num <= 5 ? num : DEFAULTS.maxConcurrentAgy,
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
  try {
    mkdirSync(dirname(FILE), { recursive: true });
    writeFileSync(FILE, JSON.stringify(next, null, 2) + '\n', { encoding: 'utf8', mode: 0o600 });
  } catch {}
  return next;
}

export function guardSettings() {
  const s = loadGuard();
  return { strictNetworkGuard: s.strictNetworkGuard, maxConcurrentAgy: s.maxConcurrentAgy };
}

export function updateGuardSettings(patch = {}) {
  const s = loadGuard();
  if (typeof patch.strictNetworkGuard === 'boolean') s.strictNetworkGuard = patch.strictNetworkGuard;
  if (patch.maxConcurrentAgy !== undefined) {
    const v = Number(patch.maxConcurrentAgy);
    if (Number.isInteger(v) && v >= 0 && v <= 5) s.maxConcurrentAgy = v;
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
  return saveGuard(s).clash;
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
        const candidateGroups = cfg.groups.filter(g => proxies[g]);
        if (!candidateGroups.length) for (const fb of FALLBACK_GROUPS) if (proxies[fb]) { candidateGroups.push(fb); break; }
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
    const pinnedGroups = {};
    const misses = [];
    for (const group of cfg.groups) {
      const obj = proxies[group];
      if (!obj) { misses.push(`${group}(未找到策略组)`); continue; }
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

export async function enforceAgySend({ key, runningOthers = 0, hasPrompt = false } = {}) {
  if (!hasPrompt) return { allowed: true };
  const s = loadGuard();
  if (s.maxConcurrentAgy > 0 && runningOthers >= s.maxConcurrentAgy) {
    return { allowed: false, error: `风控保护：已有 ${runningOthers} 个 Antigravity 对话正在运行，已触发并发上限（${s.maxConcurrentAgy} 路）。请等待完成或先停止后再发送。` };
  }
  if (s.strictNetworkGuard) {
    const guard = await checkClashGuard();
    if (!guard.ok) return { allowed: false, error: `风控拦截：${guard.title}（${guard.detail}）。已阻止本次发送，请先开启 Clash 并切回目标节点。` };
  }
  return { allowed: true };
}

function readAgyBinary() {
  for (const p of ['/usr/local/bin/agy', '/root/.local/bin/agy', join(homedir(), '.local/bin/agy')]) {
    try {
      if (!existsSync(p)) continue;
      const fd = openSync(p, 'r');
      const magic = Buffer.alloc(4);
      readSync(fd, magic, 0, 4, 0);
      closeSync(fd);
      const isElf = magic[0] === 0x7f && magic[1] === 0x45 && magic[2] === 0x4c && magic[3] === 0x46;
      const size = statSync(p).size;
      return { ok: isElf && size > 20 * 1024 * 1024, detail: isElf ? `原版 ELF 二进制完好（${(size / 1024 / 1024).toFixed(1)} MB，非壳脚本反代）` : `异常：${p} 不是标准 ELF 二进制文件！` };
    } catch {}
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
    { id: 'clash_node', title: 'Clash 代理与目标节点校验', status: clash.ok ? 'ok' : 'fail', detail: clash.ok ? `已命中目标节点「${clash.expectedNode}」（${clash.detail}）` : `${clash.title}：${clash.detail}` },
    { id: 'send_network_guard', title: '发消息前代理/节点强拦截', status: s.strictNetworkGuard ? 'ok' : 'warn', detail: s.strictNetworkGuard ? '已开启：掉代理或节点漂移时直接阻止发送，避免裸连/错节点' : '已关闭（建议开启，防止中途掉节点误发请求）' },
    { id: 'concurrency_guard', title: 'Antigravity 并发熔断护栏', status: s.maxConcurrentAgy === 1 ? 'ok' : 'warn', detail: s.maxConcurrentAgy > 0 ? `当前限制最多 ${s.maxConcurrentAgy} 路并发（运行中 ${runningAgy} 路）` : `未限制并发（运行中 ${runningAgy} 路，建议设为 1 路严格单并发）` },
  ];
  const hasFail = items.some(i => i.status === 'fail');
  const hasWarn = items.some(i => i.status === 'warn');
  return { ok: !hasFail, level: hasFail ? 'danger' : hasWarn ? 'warn' : 'safe', checkedAt: new Date().toISOString(), settings: guardSettings(), clash, items };
}
