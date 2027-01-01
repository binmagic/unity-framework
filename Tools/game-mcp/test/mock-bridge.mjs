/**
 * [INPUT]: 依赖 node:net、node:crypto、node:fs、node:path
 * [OUTPUT]: 对外提供 startMockBridge（按冻结协议回假快照 / 回执的 mock 桥）
 * [POS]: T7.8。网关在桥未完成时也能跑协议回归；也用来验「桥未起 / 桥被占用 / dryRun 零注入」这类
 *        真实桥上不好制造的分支
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 只实现网关用得到的那部分：HTTP 握手、客户端掩码解码、文本帧、ping/pong、close、单连接门禁。
 * 行为刻意对齐真实桥：首帧必须是 hello、未知 method 回 INVALID_ARGS、screenshot 回 UNSUPPORTED、
 * 第二个连接回 BRIDGE_BUSY 帧后关闭。
 */
import { createHash, randomBytes } from 'node:crypto';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';

const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const OPCODE_TEXT = 0x1;
const OPCODE_CLOSE = 0x8;
const OPCODE_PING = 0x9;
const OPCODE_PONG = 0xa;

const GAME = { id: 'mock', title: 'MockGame', version: '0.0.1' };
const GAP_VERSION = '1.0.0';

function encodeFrame(opcode, payload) {
  const body = Buffer.isBuffer(payload) ? payload : Buffer.from(String(payload), 'utf8');
  const header = [0x80 | opcode];
  if (body.length < 126) {
    header.push(body.length);
  } else if (body.length <= 0xffff) {
    header.push(126, (body.length >> 8) & 0xff, body.length & 0xff);
  } else {
    header.push(127);
    const high = Math.floor(body.length / 0x100000000);
    const low = body.length >>> 0;
    header.push(
      (high >>> 24) & 0xff, (high >>> 16) & 0xff, (high >>> 8) & 0xff, high & 0xff,
      (low >>> 24) & 0xff, (low >>> 16) & 0xff, (low >>> 8) & 0xff, low & 0xff,
    );
  }
  return Buffer.concat([Buffer.from(header), body]);
}

function fault(code, message, hint, retryable = false, extra = {}) {
  return { code, message, hint, retryable, ...extra };
}

/**
 * 信封助手：handle 的分支只需要说「成功给了什么」或「失败是什么」，
 * 真正的 { id, result } / { id, error } 由连接层统一包——分支里手写信封一定会漂。
 */
function errorResponse(_id, f, jsonRpcCode = -32000) {
  return { __envelope: 'error', jsonRpcCode, fault: f };
}

function resultResponse(_id, result) {
  return { __envelope: 'result', result };
}

/** mock 的能力目录。 */
function buildManifest(section, detail) {
  const entry = (id, title, extra = {}) => ({ id, kind: extra.kind ?? 'query', title, summary: extra.summary ?? null, ...(detail ? extra.detail ?? {} : {}) });
  const all = {
    game: GAME,
    queries: [
      entry('core.session', '会话状态'),
      entry('core.flow', '流程状态'),
      entry('core.logs', '日志', { detail: { params: { limit: { type: 'int', default: 20, min: 1, max: 500, desc: '条数' } } } }),
      entry('mock.big', '大数组（分页用）'),
    ],
    actions: [
      entry('mock.quick', '快速开始', {
        kind: 'action',
        summary: '点快速开始并等落定',
        detail: { risk: 'state_changing', execKind: 'macro', bypassUi: false, params: { tag: { type: 'string', default: 'manual' } }, steps: [{ kind: 'ui.click', node: '@nav.quick' }] },
      }),
      entry('mock.danger', '危险动作', {
        kind: 'action',
        summary: 'risk=irreversible，用来验 confirm 流程',
        detail: { risk: 'irreversible', execKind: 'handler', bypassUi: true, params: {} },
      }),
      entry('gm.cheat', '调试动作', {
        kind: 'action',
        summary: 'gm.* 动作（未开 allowGm 时网关与桥都要拒）',
        detail: { risk: 'debug', execKind: 'handler', bypassUi: true, params: {} },
      }),
    ],
    playbooks: [],
    states: [],
    events: [{ id: 'gameplay.demo', kind: 'event', title: '演示事件' }],
    aliases: [
      { alias: '@nav.quick', nodeId: 'DemoMain#Content/QuickBtn', title: '快速开始' },
      { alias: '@nav.title', nodeId: 'DemoMain#Content/Title', title: '标题' },
    ],
  };

  if (!section || section === 'all') {
    return all;
  }
  const key = { queries: 'queries', actions: 'actions', playbooks: 'playbooks', states: 'states', events: 'events', aliases: 'aliases' }[section];
  if (!key) {
    return null;
  }
  return { game: GAME, [key]: all[key] };
}

function buildControls(big) {
  const controls = [
    {
      id: 'DemoMain#Content/QuickBtn',
      alias: '@nav.quick',
      kind: 'button',
      label: '快速开始',
      state: { visible: true, enabled: true, selected: false, checked: false, editable: false, focus: false },
      actions: ['ui.click'],
      rect: [0.1, 0.2, 0.3, 0.1],
      window: 'DemoMain',
      layer: 'UI',
    },
    {
      id: 'DemoMain#Content/Title',
      alias: '@nav.title',
      kind: 'label',
      label: '连连看 Demo 主界面标题文字比较长用来测截断',
      state: { visible: true, enabled: true, selected: false, checked: false, editable: false, focus: false },
      actions: [],
      rect: [0.1, 0.05, 0.8, 0.08],
      window: 'DemoMain',
      layer: 'UI',
    },
    {
      id: 'DemoMain#Content/SoundToggle',
      kind: 'toggle',
      label: '音效',
      state: { visible: true, enabled: true, selected: false, checked: true, editable: false, focus: false },
      actions: ['ui.click', 'ui.set'],
      rect: [0.1, 0.4, 0.1, 0.06],
      window: 'DemoMain',
      layer: 'UI',
      value: true,
    },
    {
      id: 'DemoMain#Content/NameInput',
      kind: 'input',
      label: '昵称',
      state: { visible: true, enabled: true, selected: false, checked: false, editable: true, focus: false },
      actions: ['ui.input'],
      rect: [0.1, 0.5, 0.4, 0.06],
      window: 'DemoMain',
      layer: 'UI',
      value: '',
    },
    {
      id: 'DemoMain#Content/DisabledBtn',
      kind: 'button',
      label: '置灰按钮',
      state: { visible: true, enabled: false, selected: false, checked: false, editable: false, focus: false },
      actions: ['ui.click'],
      rect: [0.6, 0.4, 0.2, 0.06],
      window: 'DemoMain',
      layer: 'UI',
    },
  ];

  if (!big) {
    return controls;
  }

  const extra = [];
  for (let i = 0; i < 255; i++) {
    extra.push({
      id: `DemoMain#Content/Row${i}/Item`,
      kind: i % 3 === 0 ? 'label' : 'button',
      label: `第 ${i} 行的一个比较长的可读文本用来把 token 预算撑爆`,
      state: { visible: true, enabled: true, selected: false, checked: false, editable: false, focus: false },
      actions: i % 3 === 0 ? [] : ['ui.click'],
      rect: [0.05, 0.05 + (i % 20) * 0.04, 0.9, 0.03],
      window: 'DemoMain',
      layer: 'UI',
    });
  }
  return [...controls, ...extra];
}

export async function startMockBridge(options = {}) {
  const projectRoot = options.projectRoot;
  const token = options.token ?? randomBytes(16).toString('hex');
  const big = options.big === true;
  const allowGm = options.allowGm === true;

  const state = {
    seq: 100,
    calls: [],
    injected: 0,
    helloCount: 0,
    connections: 0,
    digest: 'abcdef1234567890',
    /** seq → 当时的 digest：桥侧 expectSeq 就是拿它比当前 digest（不是简单比大小）。 */
    digestBySeq: new Map([[100, 'abcdef1234567890']]),
  };

  const nextSeq = () => {
    state.seq += 1;
    return state.seq;
  };

  const snapshot = (view = 'screen') => {
    const controls = buildControls(big);
    const clipped = view === 'screen' ? controls.slice(0, big ? 200 : controls.length) : controls;
    const snap = {
      schema: 'gap/1',
      flow: { state: 'lobby', machine: 'window-stack', sinceSeq: 90 },
      windows: [
        { id: 'DemoMain', title: '主界面', layer: 'UI', modal: false, focus: true, closable: true, state: 'Open' },
        { id: 'UICommonMessageBar', title: '提示', layer: 'Popup', modal: true, focus: false, closable: true, state: 'Open' },
      ],
      controls: clipped,
      hints: [{ kind: 'blocking', text: '引导进行中', target: 'DemoMain#Content/QuickBtn' }],
      gameplay: { pack: 'mock', guideId: null, nested: { deep: { value: 1 } }, list: [1, 2, 3] },
      flags: { busy: false, inTransition: false, needsLogin: false, offline: false, paused: false },
      truncated: big ? { shown: clipped.length, total: controls.length, more: '用 observe(window=DemoMain) 看全量' } : null,
      digest: 'abcdef1234567890abcdef',
      seq: nextSeq(),
      timeMs: Date.now(),
      game: GAME,
      session: { id: 'mock-session', mode: 'editor', paused: false, readOnly: false },
      scene: { unity: 'Demo' },
      cached: false,
    };

    if (view === 'tree') {
      return {
        schema: 'gap/1',
        window: 'DemoMain',
        layer: 'UI',
        state: 'Open',
        root: {
          name: 'DemoMain',
          activeInHierarchy: true,
          children: [
            { name: 'Content', activeInHierarchy: true, children: [{ name: 'QuickBtn', kind: 'button', text: '快速开始', activeInHierarchy: true }] },
          ],
        },
        nodeCount: 3,
        truncated: null,
        seq: snap.seq,
        timeMs: snap.timeMs,
        game: GAME,
        session: snap.session,
        scene: snap.scene,
        flags: snap.flags,
        cached: false,
      };
    }

    state.digestBySeq.set(snap.seq, state.digest);

    if (view === 'diff') {
      return {
        ...snap,
        controls: [],
        _diff: {
          baseline: true,
          added: ['DemoMain#Content/NewBtn'],
          removed: [],
          changed: ['DemoMain#Content/SoundToggle'],
          windowsAdded: [],
          windowsRemoved: [],
          flagsChanged: [],
          digestBefore: '1111111111111111',
          digestAfter: snap.digest,
        },
      };
    }

    return snap;
  };

  const receipts = [];
  const buildReceipt = (actionId, tool, node, risk, dryRun, extra = {}) => {
    const digestBeforeValue = state.digest;
    const atSeq = nextSeq();
    if (!dryRun) {
      state.injected += 1;
      // 注入会改界面：digest 必须变，否则 expectSeq 的过期判定永远测不出来。
      state.digest = `digest${String(state.injected).padStart(4, '0')}abcdef`;
    }
    const receipt = {
      ok: true,
      actionId,
      tool,
      target: { node: node ?? null, label: node ? '快速开始' : null, alias: node === 'DemoMain#Content/QuickBtn' ? '@nav.quick' : null },
      executed: !dryRun,
      dryRun: dryRun === true,
      risk,
      bypassUi: false,
      atSeq,
      digestBefore: digestBeforeValue,
      digestAfter: state.digest,
      effects: dryRun ? [] : [{ type: 'window.opened', data: { id: 'DemoQuick' } }],
      state: { flow: 'lobby', windows: ['DemoMain', 'UICommonMessageBar'], transitioning: [], flags: { busy: false, paused: false } },
      elapsedMs: 3,
      ...extra,
    };
    receipts.push(receipt);
    return receipt;
  };

  const handle = (method, params) => {
    state.calls.push({ method, params });

    switch (method) {
      case 'hello': {
        state.helloCount += 1;
        if (params.token !== token) {
          return { error: errorResponse(null, fault('POLICY_DENIED', 'token 校验失败', '从 session.json 读 token'), -32000), close: true };
        }
        const version = String(params.gapVersion ?? '');
        if (version.split('.')[0] !== GAP_VERSION.split('.')[0]) {
          return { error: errorResponse(null, fault('UNSUPPORTED', `gapVersion 不匹配：${version}`, null), -32000), close: true };
        }
        return {
          result: resultResponse(null, {
            gapVersion: GAP_VERSION,
            capabilities: ['observe', 'query', 'events', 'act', 'invoke', 'wait', 'manifest', 'describe', 'intro', 'screenshot'],
            game: GAME,
            session: { id: 'mock-session', mode: 'editor', paused: false, readOnly: false },
          }),
        };
      }

      case 'ping':
        return { result: { timeMs: Date.now(), seq: state.seq, paused: false } };

      case 'observe': {
        const view = params.view ?? 'screen';
        if (view === 'node') {
          const node = String(params.node ?? '');
          const hit = buildControls(big).find((c) => c.id === node || c.alias === node);
          if (!hit) {
            return { error: errorResponse(null, fault('NODE_NOT_FOUND', `控件不存在: ${node}`, '重新 game_observe，用 filter 找'), -32000) };
          }
          const snap = snapshot('screen');
          snap.controls = [hit];
          snap._nodeId = hit.id;
          snap._chain = [{ name: hit.id.split('/').pop(), isControl: true }, { name: 'Content', isControl: false }, { name: 'DemoMain', isControl: false }];
          return { result: snap };
        }
        if (view === 'window' && !params.window) {
          return { error: errorResponse(null, fault('INVALID_ARGS', 'view=window 需要 window 参数', null), -32602) };
        }
        return { result: snapshot(view) };
      }

      case 'query': {
        const id = String(params.id ?? '');
        const atSeq = nextSeq();
        if (id === 'core.session') {
          return { result: { atSeq, data: { uiReady: true, loggedIn: true, player: { id: 1, name: 'tester' }, windowCount: 2, windows: ['DemoMain', 'UICommonMessageBar'] } } };
        }
        if (id === 'core.flow') {
          return { result: { atSeq, data: { registered: true, state: 'lobby', machine: 'window-stack', since: 90 } } };
        }
        if (id === 'core.logs') {
          const limit = params.params?.limit ?? 20;
          if (typeof limit !== 'number') {
            return { error: errorResponse(null, fault('INVALID_ARGS', '参数不符: limit 必须是 int', '看 game_describe'), -32602) };
          }
          return { result: { atSeq, data: { entries: Array.from({ length: Math.min(limit, 3) }, (_, i) => ({ level: 'Info', text: `log ${i}` })) } } };
        }
        if (id === 'core.errors') {
          return { result: { atSeq, data: { latest: null, entries: [], stats: { total: 0 } } } };
        }
        if (id === 'core.config') {
          return { result: { atSeq, data: { available: true, itemMd5: 'abc', functionOnConfig: [] } } };
        }
        if (id === 'mock.big') {
          const limit = typeof params.limit === 'number' ? params.limit : 200;
          const cursor = params.cursor ? Number(params.cursor) : 0;
          const total = 1000;
          const items = Array.from({ length: Math.min(limit, total - cursor) }, (_, i) => ({ index: cursor + i }));
          const nextCursor = cursor + items.length;
          return {
            result: {
              atSeq,
              data: items,
              truncated: nextCursor < total ? { shown: items.length, total, more: String(nextCursor) } : null,
            },
          };
        }
        return { error: errorResponse(null, fault('NODE_NOT_FOUND', `查询未注册: ${id}`, '用 game_manifest(section=queries) 看已注册查询'), -32000) };
      }

      case 'events': {
        const since = typeof params.since === 'number' ? params.since : null;
        const all = [
          { seq: 101, t: 1, type: 'window.opened', data: { id: 'DemoMain' } },
          { seq: 102, t: 2, type: 'gameplay.demo', data: { tag: 'manual' } },
          { seq: 103, t: 3, type: 'toast', data: { text: '已就绪' } },
        ];
        const filtered = all.filter((event) => (since === null ? true : event.seq > since) && (params.type ? event.type === params.type : true));
        const limit = typeof params.limit === 'number' ? params.limit : 200;
        const page = filtered.slice(0, limit);
        const more = filtered.length > page.length;
        return {
          result: {
            events: page,
            lastSeq: more ? (page[page.length - 1]?.seq ?? state.seq) : state.seq,
            more,
            evicted: 0,
          },
        };
      }

      case 'manifest': {
        const section = params.section ?? 'all';
        const manifest = buildManifest(section, params.detail === true);
        if (!manifest) {
          return { error: errorResponse(null, fault('INVALID_ARGS', `未知 section: ${section}`, '看 game_help'), -32602) };
        }
        return { result: manifest };
      }

      case 'describe': {
        const { kind, id } = params;
        const manifest = buildManifest('all', true);
        const pool = {
          query: manifest.queries,
          action: manifest.actions,
          alias: manifest.aliases,
          playbook: manifest.playbooks,
          state: manifest.states,
          event: manifest.events,
        }[kind];
        if (!pool) {
          return { error: errorResponse(null, fault('INVALID_ARGS', `未知 kind: ${kind}`, null), -32602) };
        }
        const hit = pool.find((item) => item.id === id || item.alias === id);
        if (!hit) {
          return { error: errorResponse(null, fault('NODE_NOT_FOUND', `未注册: ${kind} ${id}`, '用 game_manifest 列目录'), -32000) };
        }
        return { result: hit };
      }

      case 'intro': {
        const m = buildManifest('all', false);
        const queries = m.queries.map((q) => q.id);
        const actions = m.actions.map((a) => a.id);
        const widgets = m.aliases.map((a) => ({
          id: a.alias,
          window: a.nodeId.split('#')[0] || null,
          title: a.title || a.alias,
          kind: null,
          target: null,
          when: null,
        }));
        const lines = [
          '本游戏尚未注册专属玩法介绍，以下是框架根据当前暴露的能力自动生成的说明。',
          `只读查询：${queries.join('、')}。`,
          `自定义动作：${actions.join('、')}。`,
        ];
        if (params.detail === true) {
          lines.push('上手步骤：1. game_help() 读操作守则与能力目录；2. game_intro(detail=true) 读玩法与 Widget Map；3. game_observe(view=screen) 确认当前界面。');
        }
        return {
          result: {
            available: false,
            source: 'framework',
            title: '玩法介绍（框架生成）',
            summary: 'Pack 未注册专属介绍；内容由能力目录推导',
            text: lines.join('\n'),
            highlights: [`只读查询：${queries.join('、')}`, `自定义动作：${actions.join('、')}`],
            steps: params.detail === true
              ? ['game_help() 读操作守则与能力目录', 'game_intro(detail=true) 读玩法与 Widget Map', 'game_observe(view=screen) 确认当前界面']
              : null,
            widgets,
            widgetsSource: 'framework',
            note: '游戏 Pack 可通过 Registry.RegisterIntroProvider(fn) 提供专属玩法说明，通过 Registry.RegisterWidgetMap(fn) 提供控件地图',
          },
        };
      }

      case 'wait': {
        const until = params.until;
        if (!['stable', 'node', 'event', 'ms'].includes(until)) {
          return { error: errorResponse(null, fault('INVALID_ARGS', `未知 until: ${until}`, null), -32602) };
        }
        if (until === 'node' && !params.node) {
          return { error: errorResponse(null, fault('INVALID_ARGS', 'until=node 需要 node', null), -32602) };
        }
        return {
          result: {
            converged: true,
            waitedMs: 120,
            state: { flow: 'lobby', windows: ['DemoMain'], transitioning: [], flags: { busy: false, paused: false } },
            until,
            atSeq: nextSeq(),
          },
        };
      }

      case 'act': {
        const verb = params.verb;
        if (!['click', 'input', 'set', 'drag'].includes(verb)) {
          return { error: errorResponse(null, fault('UNSUPPORTED', `桥不认识的 verb: ${verb}`, null), -32000) };
        }

        const node = params.node ?? params.alias ?? null;
        const known = buildControls(false).find((c) => c.id === node || c.alias === node);
        const dryRun = params.dryRun === true;

        if (typeof params.expectSeq === 'number') {
          if (params.expectSeq > state.seq) {
            return {
              error: errorResponse(
                null,
                fault('INVALID_ARGS', `expectSeq 大于桥当前 seq: ${params.expectSeq} > ${state.seq}`, 'expectSeq 必须是最近一次 observe 返回的 seq'),
                -32602,
              ),
            };
          }
          const digestAt = state.digestBySeq.get(params.expectSeq);
          if (digestAt === undefined || digestAt !== state.digest) {
            return {
              error: errorResponse(
                null,
                fault('NODE_STALE', `expectSeq=${params.expectSeq} 的界面状态已变化，动作未执行`, '用返回的新快照重新决策', true, { snapshot: snapshot('screen') }),
                -32000,
              ),
            };
          }
        }

        if (verb !== 'drag') {
          if (!node) {
            return { error: errorResponse(null, fault('INVALID_ARGS', '缺少 node', null), -32602) };
          }
          if (!known) {
            return { error: errorResponse(null, fault('NODE_NOT_FOUND', `控件不存在: ${node}`, '重新 game_observe'), -32000) };
          }
          if (known.state.enabled === false) {
            return { error: errorResponse(null, fault('NODE_DISABLED', `控件置灰: ${node}`, '看 hints'), -32000) };
          }
        }

        const verbParams = params.verbParams?.[verb] ?? {};
        if (verb === 'input' && typeof verbParams.text !== 'string') {
          return { error: errorResponse(null, fault('INVALID_ARGS', 'input 需要 text', null), -32602) };
        }
        if (verb === 'set' && !['toggle', 'slider', 'select'].includes(verbParams.kind)) {
          return { error: errorResponse(null, fault('INVALID_ARGS', 'set 需要 kind（toggle|slider|select）', null), -32602) };
        }

        const extra = {};
        if (verb === 'input') {
          extra.valueAfter = verbParams.text;
        }
        if (verb === 'set') {
          extra.valueAfter = verbParams.value ?? verbParams.index ?? null;
          extra.noop = false;
        }
        if (verb === 'click') {
          extra.hitPoint = verbParams.point ?? [0.5, 0.5];
          extra.pointAdjusted = false;
        }
        if (verb === 'drag') {
          extra.mode = 'scroll';
        }
        if (dryRun) {
          extra.dryRunPlan = `${verb} ${node ?? JSON.stringify(verbParams)}`;
        }

        return { result: buildReceipt(`ui.${verb}`, `game_${verb}`, known?.id ?? null, 'state_changing', dryRun, extra) };
      }

      case 'invoke': {
        const id = String(params.id ?? '');
        const dryRun = params.dryRun === true;
        const manifest = buildManifest('all', true);
        const declared = manifest.actions.find((item) => item.id === id);

        if (!declared) {
          return { error: errorResponse(null, fault('NODE_NOT_FOUND', `动作未注册: ${id}`, '用 game_manifest(section=actions) 看已注册动作'), -32000) };
        }
        if (id.startsWith('gm.') && !allowGm) {
          return { error: errorResponse(null, fault('POLICY_DENIED', `gm 能力未开启: ${id}`, 'gm 只能由用户在菜单里打开'), -32000) };
        }

        const risk = declared.risk ?? 'state_changing';
        const steps = dryRun
          ? []
          : [
              { stepIndex: 0, kind: 'ui.click', nodeId: 'DemoMain#Content/QuickBtn', ok: true },
              { stepIndex: 1, kind: 'ui.wait', nodeId: null, ok: true },
              { stepIndex: 2, kind: 'emit', nodeId: null, ok: true },
            ];

        const receipt = buildReceipt(id, 'game_invoke', 'DemoMain#Content/QuickBtn', risk, dryRun, {
          steps,
          bypassUi: declared.bypassUi === true,
        });
        return { result: receipt };
      }

      case 'screenshot':
        return { error: errorResponse(null, fault('UNSUPPORTED', '桥尚未实现 method: screenshot', 'screenshot 自 M9 起'), -32000) };

      default:
        return { error: errorResponse(null, fault('INVALID_ARGS', `未知方法: ${method}`, '先 game_help 查看可用工具'), -32602) };
    }
  };

  // ---- 服务端 ----
  let activeConnection = null;
  const server = net.createServer();

  const writeSessionFile = (port) => {
    if (!projectRoot) {
      return;
    }
    const sessionPath = path.join(projectRoot, 'Temp', 'game-agent', 'session.json');
    fs.mkdirSync(path.dirname(sessionPath), { recursive: true });
    fs.writeFileSync(
      sessionPath,
      JSON.stringify(
        {
          pid: process.pid,
          port,
          token,
          gameId: GAME.id,
          projectPath: projectRoot,
          mode: 'editor',
          startedAt: new Date().toISOString(),
          gapVersion: GAP_VERSION,
          allowGm,
        },
        null,
        2,
      ),
      'utf8',
    );
    return sessionPath;
  };

  server.on('connection', (socket) => {
    state.connections += 1;
    socket.setNoDelay(true);

    let handshakeDone = false;
    let buffer = Buffer.alloc(0);
    let handshakeText = '';
    let firstFrame = true;
    let helloOk = false;

    const sendJson = (payload) => {
      if (socket.destroyed) {
        return;
      }
      socket.write(encodeFrame(OPCODE_TEXT, JSON.stringify(payload)));
    };

    const sendFault = (id, f, jsonRpcCode = -32000) => {
      sendJson({
        id: id ?? null,
        error: {
          code: jsonRpcCode,
          message: f.message,
          data: {
            code: f.code,
            hint: f.hint ?? null,
            retryable: f.retryable === true,
            ...(f.snapshot ? { snapshot: f.snapshot } : {}),
          },
        },
      });
    };

    const closeWith = (code, reason) => {
      if (socket.destroyed) {
        return;
      }
      const payload = Buffer.alloc(2 + Buffer.byteLength(reason, 'utf8'));
      payload.writeUInt16BE(code, 0);
      payload.write(reason, 2, 'utf8');
      socket.write(encodeFrame(OPCODE_CLOSE, payload));
      socket.end();
    };

    const onFrame = (opcode, payload) => {
      if (opcode === OPCODE_PING) {
        socket.write(encodeFrame(OPCODE_PONG, payload));
        return;
      }
      if (opcode === OPCODE_CLOSE) {
        socket.end();
        return;
      }
      if (opcode !== OPCODE_TEXT) {
        return;
      }

      let msg;
      try {
        msg = JSON.parse(payload.toString('utf8'));
      } catch {
        sendFault(null, fault('INVALID_ARGS', '请求不是合法 JSON', null), -32602);
        return;
      }

      const { id, method, params } = msg;

      // 单连接门禁：第二个连接回 BRIDGE_BUSY 帧后关闭（真实桥的行为）。
      if (activeConnection !== null && activeConnection !== socket) {
        sendFault(id ?? null, fault('BRIDGE_BUSY', '桥已被占用（单连接）', '关掉另一个客户端', true), -32001);
        closeWith(1008, 'bridge busy');
        return;
      }

      if (firstFrame && method !== 'hello') {
        sendFault(id ?? null, fault('INVALID_ARGS', '首帧必须是 hello', null), -32602);
        closeWith(1002, 'first frame must be hello');
        return;
      }
      firstFrame = false;

      const outcome = handle(method, params ?? {});
      const node = outcome.error ?? outcome.result;

      if (node && node.__envelope === 'error') {
        sendFault(id, node.fault, node.jsonRpcCode);
        if (outcome.close) {
          closeWith(1008, 'handshake rejected');
        }
        return;
      }

      // 兼容分支直接回原始对象（未走 resultResponse）——统一当 result 发。
      const result = node && node.__envelope === 'result' ? node.result : node;
      if (method === 'hello') {
        helloOk = true;
        activeConnection = socket;
      }
      sendJson({ id: id ?? null, result });
    };

    const drain = () => {
      for (;;) {
        if (buffer.length < 2) {
          return;
        }
        const first = buffer[0];
        const second = buffer[1];
        const opcode = first & 0x0f;
        const masked = (second & 0x80) !== 0;
        let length = second & 0x7f;
        let offset = 2;

        if (length === 126) {
          if (buffer.length < offset + 2) {
            return;
          }
          length = buffer.readUInt16BE(offset);
          offset += 2;
        } else if (length === 127) {
          if (buffer.length < offset + 8) {
            return;
          }
          const high = buffer.readUInt32BE(offset);
          const low = buffer.readUInt32BE(offset + 4);
          length = high * 0x100000000 + low;
          offset += 8;
        }

        const maskBytes = masked ? 4 : 0;
        if (buffer.length < offset + maskBytes + length) {
          return;
        }

        let payload = buffer.subarray(offset + maskBytes, offset + maskBytes + length);
        if (masked) {
          const mask = buffer.subarray(offset, offset + 4);
          const unmasked = Buffer.allocUnsafe(length);
          for (let i = 0; i < length; i++) {
            unmasked[i] = payload[i] ^ mask[i & 3];
          }
          payload = unmasked;
        } else {
          payload = Buffer.from(payload);
        }

        buffer = buffer.subarray(offset + maskBytes + length);
        onFrame(opcode, payload);
        if (socket.destroyed) {
          return;
        }
      }
    };

    socket.on('data', (chunk) => {
      if (!handshakeDone) {
        handshakeText += chunk.toString('latin1');
        const end = handshakeText.indexOf('\r\n\r\n');
        if (end < 0) {
          return;
        }
        const head = handshakeText.slice(0, end);
        buffer = Buffer.from(handshakeText.slice(end + 4), 'latin1');
        handshakeText = '';
        handshakeDone = true;

        const keyMatch = /sec-websocket-key:\s*([^\r\n]+)/i.exec(head);
        if (!keyMatch) {
          socket.end('HTTP/1.1 400 Bad Request\r\n\r\n');
          return;
        }
        const accept = createHash('sha1').update(keyMatch[1].trim() + WS_GUID).digest('base64');
        socket.write(
          'HTTP/1.1 101 Switching Protocols\r\n' +
            'Upgrade: websocket\r\n' +
            'Connection: Upgrade\r\n' +
            `Sec-WebSocket-Accept: ${accept}\r\n\r\n`,
        );
        drain();
        return;
      }

      buffer = buffer.length === 0 ? chunk : Buffer.concat([buffer, chunk]);
      drain();
    });

    socket.on('close', () => {
      if (activeConnection === socket) {
        activeConnection = null;
      }
    });
    socket.on('error', () => {
      if (activeConnection === socket) {
        activeConnection = null;
      }
    });
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const port = server.address().port;
  const sessionPath = writeSessionFile(port) ?? null;

  return {
    port,
    token,
    sessionPath,
    state,
    helloOk: () => helloOkFlag(state),
    close: () =>
      new Promise((resolve) => {
        server.close(() => {
          if (sessionPath) {
            try {
              fs.rmSync(sessionPath, { force: true });
            } catch {
              // 忽略
            }
          }
          resolve();
        });
        server.closeAllConnections?.();
      }),
  };
}

function helloOkFlag(state) {
  return state.helloCount > 0;
}
