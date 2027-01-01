/**
 * [INPUT]: 依赖 src/types、src/errors
 * [OUTPUT]: 对外提供 renderSnapshot / renderReceipt / renderWait / renderEvents / renderQuery /
 *          renderManifest / renderDescribe / renderIntro / renderError / renderHelp / estimateTokens
 * [POS]: T7.4 渲染器。文本必须自足可读——只吃 text 的客户端靠它就能完成任务，不依赖 JSON 美化或图片
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 截断策略（契约 technical-design §8.4）：按 token 预算分级丢弃
 *   L0 全量 → L1 缩短 label → L2 丢非交互控件 → L3 gameplay 只留标量 → 仍超预算则硬截断控件行。
 * 无论丢到哪一级，`truncated` 与 `more` 必须保留——Agent 要知道「还有东西没看到」以及「怎么看到」。
 */
import type { BridgeErrorPayload } from '../errors.js';
import type {
  Control,
  EventsResult,
  Hint,
  IntroResult,
  ManifestEntry,
  ManifestResult,
  QueryResult,
  Receipt,
  Snapshot,
  StateSummary,
  StepReceipt,
  WaitResult,
  WidgetMapEntry,
  WindowEntry,
} from '../types.js';

const CONTROL_LINE_MAX = 120;
const DEFAULT_SCREEN_BUDGET_TOKENS = 800;
const LABEL_FULL_MAX = 40;
const LABEL_SHORT_MAX = 12;
const GAMEPLAY_MAX_CHARS = 240;
const EVENT_LINE_MAX = 120;

const CJK_RE = /[\u2E80-\u9FFF\uF900-\uFAFF\uFF00-\uFFEF\u3000-\u303F]/;

/** 粗略 token 估计：CJK 约 1 token/字，其余约 4 字符/token。只用于预算分级，不追求精确。 */
export function estimateTokens(text: string): number {
  let cjk = 0;
  let other = 0;
  for (const ch of text) {
    if (CJK_RE.test(ch)) {
      cjk += 1;
    } else {
      other += 1;
    }
  }
  return Math.ceil(cjk + other / 4);
}

function clip(text: string, max: number): string {
  if (text.length <= max) {
    return text;
  }
  return text.slice(0, Math.max(0, max - 1)) + '…';
}

function compactJson(value: unknown, maxChars: number): string {
  let text: string;
  try {
    text = JSON.stringify(value ?? null) ?? 'null';
  } catch {
    text = '<无法序列化>';
  }
  return clip(text, maxChars);
}

function shortDigest(digest: unknown): string {
  return typeof digest === 'string' && digest !== '' ? digest.slice(0, 8) : '-';
}

function renderFlags(flags: Record<string, boolean> | undefined): string {
  if (!flags) {
    return 'flags{}';
  }
  const keys = Object.keys(flags).sort();
  if (keys.length === 0) {
    return 'flags{}';
  }
  return `flags{${keys.map((key) => `${key}=${flags[key] ? 'true' : 'false'}`).join(',')}}`;
}

function renderStateSummary(state: StateSummary | undefined): string {
  if (!state) {
    return 'state: -';
  }
  const flow = state.flow ?? '-';
  const windows = Array.isArray(state.windows) ? state.windows.join(',') : '';
  const transitioning = Array.isArray(state.transitioning) ? state.transitioning.join(',') : '';
  const parts = [`flow=${flow}`, `windows=[${windows}]`];
  if (transitioning !== '') {
    // transitioning 是 flags.busy 的来源：busy 为真时靠它定位是谁在动。
    parts.push(`transitioning=[${transitioning}]`);
  }
  parts.push(renderFlags(state.flags));
  return `state: ${parts.join(' ')}`;
}

// ------------------------------------------------------------------
// 控件 / 窗口 / hints
// ------------------------------------------------------------------

function controlStateText(control: Control): string {
  const state = control.state ?? {};
  const parts: string[] = [];
  if (state.visible === false) {
    parts.push('hidden');
  } else if (state.enabled === false) {
    parts.push('disabled');
  } else {
    parts.push('on');
  }
  if (state.selected === true) {
    parts.push('sel');
  }
  if (state.checked === true) {
    parts.push('chk');
  }
  if (state.editable === true) {
    parts.push('editable');
  }
  if (state.focus === true) {
    parts.push('focus');
  }
  if (control.value !== undefined && control.value !== null) {
    parts.push(`val=${compactJson(control.value, 40)}`);
  }
  if (control.cell) {
    const key = control.cell.key ? `#${control.cell.key}` : '';
    parts.push(`cell=${control.cell.list ?? '?'}[${control.cell.index ?? '?'}]${key}`);
  }
  return parts.join(' ');
}

function isInteractive(control: Control): boolean {
  if (control.kind === 'label') {
    return false;
  }
  const actions = control.actions;
  return Array.isArray(actions) && actions.length > 0;
}

function renderControlLine(control: Control, labelMax: number): string {
  const id = control.id ?? '(无 id)';
  const alias = typeof control.alias === 'string' && control.alias !== '' ? ` ${control.alias}` : '';
  const kind = control.kind ?? 'unknown';
  const label = typeof control.label === 'string' && control.label !== '' ? `「${clip(control.label, labelMax)}」` : '';
  const actions = Array.isArray(control.actions) && control.actions.length > 0 ? ` verbs=${control.actions.join(',')}` : '';
  const line = `${id}${alias} · ${kind}${label !== '' ? ' · ' + label : ''} · ${controlStateText(control)}${actions}`;
  return clip(line, CONTROL_LINE_MAX);
}

function renderWindowLine(window: WindowEntry, index: number): string {
  const title = typeof window.title === 'string' && window.title !== '' ? `「${clip(window.title, 24)}」` : '';
  const bits: string[] = [];
  if (window.layer) {
    bits.push(`layer=${window.layer}`);
  }
  bits.push(`modal=${window.modal ? 'yes' : 'no'}`);
  if (window.focus) {
    bits.push('focus');
  }
  if (window.closable === false) {
    bits.push('closable=no');
  }
  if (window.state) {
    bits.push(`state=${window.state}`);
  }
  if (window.transitioning) {
    bits.push('transitioning');
  }
  return clip(` ${index + 1}. ${window.id}${title} ${bits.join(' ')}`, CONTROL_LINE_MAX + 20);
}

function renderHints(hints: Hint[] | undefined): string[] {
  if (!Array.isArray(hints) || hints.length === 0) {
    return [];
  }
  const lines = [`hints(${hints.length}):`];
  for (const hint of hints) {
    const kind = hint.kind ?? 'notice';
    const target = typeof hint.target === 'string' && hint.target !== '' ? ` → ${hint.target}` : '';
    lines.push(clip(` [${kind}] ${hint.text ?? ''}${target}`, CONTROL_LINE_MAX));
  }
  return lines;
}

function renderTruncated(truncated: Snapshot['truncated']): string[] {
  if (!truncated) {
    return [];
  }
  const shown = truncated.shown ?? 0;
  const total = truncated.total ?? 0;
  const more = typeof truncated.more === 'string' && truncated.more !== '' ? ` · more=${truncated.more}` : '';
  return [`truncated: shown ${shown} / total ${total}${more}`];
}

function renderGameplay(gameplay: Record<string, unknown> | null | undefined, scalarsOnly: boolean): string[] {
  if (!gameplay || Object.keys(gameplay).length === 0) {
    return [];
  }
  if (!scalarsOnly) {
    return [`gameplay: ${compactJson(gameplay, GAMEPLAY_MAX_CHARS)}`];
  }
  const scalars: Record<string, unknown> = {};
  let dropped = 0;
  for (const [key, value] of Object.entries(gameplay)) {
    if (value === null || typeof value !== 'object') {
      scalars[key] = value;
    } else {
      dropped += 1;
    }
  }
  const suffix = dropped > 0 ? `（已丢 ${dropped} 个非标量字段）` : '';
  return [`gameplay: ${compactJson(scalars, GAMEPLAY_MAX_CHARS)}${suffix}`];
}

// ------------------------------------------------------------------
// 快照
// ------------------------------------------------------------------

export interface RenderSnapshotOptions {
  /** token 预算，screen 默认 800。 */
  budgetTokens?: number;
  /** 视图名（observe 的 view），影响是否渲染 tree / diff / node 附加段。 */
  view?: string;
}

interface SnapshotLevel {
  labelMax: number;
  interactiveOnly: boolean;
  gameplayScalarsOnly: boolean;
}

const LEVELS: SnapshotLevel[] = [
  { labelMax: LABEL_FULL_MAX, interactiveOnly: false, gameplayScalarsOnly: false },
  { labelMax: LABEL_SHORT_MAX, interactiveOnly: false, gameplayScalarsOnly: false },
  { labelMax: LABEL_SHORT_MAX, interactiveOnly: true, gameplayScalarsOnly: false },
  { labelMax: LABEL_SHORT_MAX, interactiveOnly: true, gameplayScalarsOnly: true },
];

function renderHeader(snapshot: Snapshot): string {
  const game = snapshot.game ?? {};
  const title = game.title ?? game.id ?? 'unknown';
  const version = game.version ? ` v${game.version}` : '';
  const flow = snapshot.flow ?? {};
  const flowState = flow.state ?? '-';
  const machine = flow.machine ? `(machine=${flow.machine})` : '';
  const parts = [
    `[${snapshot.schema ?? 'gap/1'}] ${title}${version}`,
    `flow=${flowState}${machine}`,
    `seq=${snapshot.seq ?? '-'}`,
    `digest=${shortDigest(snapshot.digest)}`,
    renderFlags(snapshot.flags),
  ];
  if (snapshot.session?.paused === true) {
    parts.push('PAUSED');
  }
  if (snapshot.cached === true) {
    parts.push('cached');
  }
  if (snapshot.scene?.unity) {
    parts.push(`scene=${snapshot.scene.unity}`);
  }
  return parts.join(' · ');
}

function renderTreeSection(snapshot: Snapshot): string[] {
  const root = snapshot['root'];
  if (!root || typeof root !== 'object') {
    return [];
  }
  const lines: string[] = [];
  const window = snapshot['window'];
  const layer = snapshot['layer'];
  const state = snapshot['state'];
  const nodeCount = snapshot['nodeCount'];
  lines.push(
    `tree: window=${String(window ?? '-')} layer=${String(layer ?? '-')} state=${String(state ?? '-')} nodes=${String(nodeCount ?? '-')}`,
  );

  const walk = (node: Record<string, unknown>, depth: number): void => {
    if (depth > 6 || lines.length > 120) {
      return;
    }
    const name = String(node['name'] ?? '?');
    const kind = typeof node['kind'] === 'string' ? ` [${node['kind']}]` : '';
    const text = typeof node['text'] === 'string' && node['text'] !== '' ? ` 「${clip(node['text'], 20)}」` : '';
    const active = node['activeInHierarchy'] === false ? ' (inactive)' : '';
    lines.push(`${'  '.repeat(depth + 1)}${name}${kind}${text}${active}`);
    const children = node['children'];
    if (Array.isArray(children)) {
      for (const child of children) {
        if (child && typeof child === 'object') {
          walk(child as Record<string, unknown>, depth + 1);
        }
      }
    }
  };

  walk(root as Record<string, unknown>, 0);
  return lines;
}

function renderDiffSection(snapshot: Snapshot): string[] {
  const diff = snapshot['_diff'];
  if (!diff || typeof diff !== 'object') {
    return [];
  }
  const record = diff as Record<string, unknown>;
  const list = (key: string): string[] => (Array.isArray(record[key]) ? (record[key] as unknown[]).map(String) : []);
  const baseline = record['baseline'] === true;
  const lines = [
    `diff: baseline=${baseline ? 'yes' : 'no'} digest ${shortDigest(record['digestBefore'])}→${shortDigest(record['digestAfter'])}`,
  ];
  const added = list('added');
  const removed = list('removed');
  const changed = list('changed');
  const windowsAdded = list('windowsAdded');
  const windowsRemoved = list('windowsRemoved');
  const flagsChanged = list('flagsChanged');
  lines.push(` +controls(${added.length}): ${clip(added.join(', '), 100)}`);
  lines.push(` -controls(${removed.length}): ${clip(removed.join(', '), 100)}`);
  lines.push(` ~controls(${changed.length}): ${clip(changed.join(', '), 100)}`);
  lines.push(` +windows(${windowsAdded.length}): ${clip(windowsAdded.join(', '), 100)}`);
  lines.push(` -windows(${windowsRemoved.length}): ${clip(windowsRemoved.join(', '), 100)}`);
  lines.push(` ~flags(${flagsChanged.length}): ${clip(flagsChanged.join(', '), 100)}`);
  return lines;
}

function renderNodeChain(snapshot: Snapshot): string[] {
  const chain = snapshot['_chain'];
  if (!Array.isArray(chain) || chain.length === 0) {
    return [];
  }
  const names = chain.map((item) => {
    if (item && typeof item === 'object') {
      const record = item as Record<string, unknown>;
      const name = String(record['name'] ?? '?');
      return record['isControl'] === true ? `[${name}]` : name;
    }
    return String(item);
  });
  return [`chain: ${names.join(' ← ')}`];
}

function buildSnapshotText(snapshot: Snapshot, level: SnapshotLevel, view: string): { text: string; dropped: number } {
  const lines: string[] = [renderHeader(snapshot)];

  const windows = Array.isArray(snapshot.windows) ? snapshot.windows : [];
  if (windows.length > 0) {
    lines.push(`windows(${windows.length} 自顶向下):`);
    windows.forEach((window, index) => {
      lines.push(renderWindowLine(window, index));
    });
  }

  const allControls = Array.isArray(snapshot.controls) ? snapshot.controls : [];
  const controls = level.interactiveOnly ? allControls.filter(isInteractive) : allControls;
  const dropped = allControls.length - controls.length;
  if (controls.length > 0) {
    lines.push(`controls(${controls.length}):`);
    for (const control of controls) {
      lines.push(` ${renderControlLine(control, level.labelMax)}`);
    }
  } else if (view === 'diff') {
    lines.push('controls(0): diff 视图不带控件明细，用 observe(view=screen) 看全量');
  } else {
    lines.push('controls(0): 当前没有可操作控件');
  }

  if (dropped > 0) {
    lines.push(`… 已丢弃 ${dropped} 个非交互控件（用 observe(detail=true) 看全量）`);
  }

  lines.push(...renderNodeChain(snapshot));
  lines.push(...renderTreeSection(snapshot));
  lines.push(...renderDiffSection(snapshot));
  lines.push(...renderHints(snapshot.hints));
  lines.push(...renderGameplay(snapshot.gameplay, level.gameplayScalarsOnly));
  lines.push(...renderTruncated(snapshot.truncated));

  return { text: lines.join('\n'), dropped };
}

/** 渲染一份快照为紧凑文本（按预算分级丢弃）。 */
export function renderSnapshot(snapshot: Snapshot, options: RenderSnapshotOptions = {}): string {
  const view = options.view ?? 'screen';
  const budget = options.budgetTokens ?? DEFAULT_SCREEN_BUDGET_TOKENS;

  let last = '';
  for (const level of LEVELS) {
    last = buildSnapshotText(snapshot, level, view).text;
    if (estimateTokens(last) <= budget) {
      return last;
    }
  }

  // 仍超预算：硬截断。丢弃顺序是「先控件行（从后往前），再其它行」，
  // 但头部、truncated 与「已丢弃」说明必须留着——Agent 靠它们知道还有东西没看到、怎么看到。
  return hardTruncate(last.split('\n'), budget);
}

function hardTruncate(lines: string[], budget: number): string {
  const kept = [...lines];
  let removed = 0;

  const noteFor = (count: number): string =>
    `… 另有 ${count} 行因预算未显示；用 observe(view=window/node) 或 filter 缩小范围`;
  const mustKeep = (line: string): boolean => line.startsWith('truncated:') || line.startsWith('…');
  const overBudget = () => estimateTokens([...kept, noteFor(removed)].join('\n')) > budget;

  // 第一轮：丢控件行（缩进 + 含 ' · '），从后往前。
  for (let i = kept.length - 1; i >= 1 && overBudget(); i--) {
    const line = kept[i] ?? '';
    if (mustKeep(line)) {
      continue;
    }
    if (line.startsWith(' ') && line.includes(' · ')) {
      kept.splice(i, 1);
      removed += 1;
    }
  }

  // 第二轮：还超就丢其它非必须行（hints / gameplay 排最后丢不动，只能砍）。
  for (let i = kept.length - 1; i >= 1 && overBudget(); i--) {
    const line = kept[i] ?? '';
    if (mustKeep(line)) {
      continue;
    }
    kept.splice(i, 1);
    removed += 1;
  }

  if (removed > 0) {
    kept.push(noteFor(removed));
  }
  return kept.join('\n');
}

// ------------------------------------------------------------------
// 回执 / 等待 / 事件 / 查询 / 目录
// ------------------------------------------------------------------

function renderEffects(effects: Array<Record<string, unknown>> | undefined): string[] {
  if (!Array.isArray(effects) || effects.length === 0) {
    return [];
  }
  const lines = [`effects(${effects.length}):`];
  for (const effect of effects) {
    const type = String(effect['type'] ?? 'event');
    const data = effect['data'];
    lines.push(clip(` ${type} ${data === undefined ? '' : compactJson(data, 80)}`, EVENT_LINE_MAX));
  }
  return lines;
}

function renderSteps(steps: StepReceipt[] | undefined): string[] {
  if (!Array.isArray(steps) || steps.length === 0) {
    return [];
  }
  const lines = [`steps(${steps.length}):`];
  steps.forEach((step, index) => {
    const number = step.stepIndex ?? index;
    const kind = step.kind ?? '?';
    const node = step.nodeId ? ` ${step.nodeId}` : '';
    if (step.ok === false) {
      const code = step.code ?? 'GAME_ERROR';
      const hint = step.hint ? ` · hint=${clip(step.hint, 60)}` : '';
      lines.push(clip(` ${number}. ✗ ${kind}${node} ${code}${hint}`, CONTROL_LINE_MAX + 20));
      return;
    }
    lines.push(clip(` ${number}. ✓ ${kind}${node}`, CONTROL_LINE_MAX));
  });
  return lines;
}

function renderReceiptHeadline(receipt: Receipt): string {
  const tool = receipt.tool ?? receipt.actionId ?? 'game_act';
  const target = receipt.target ?? {};
  const node = target.node ?? '-';
  const alias = target.alias ? ` ${target.alias}` : '';
  const label = target.label ? `「${clip(target.label, 24)}」` : '';
  const bits: string[] = [];
  if (receipt.risk) {
    bits.push(`risk=${receipt.risk}`);
  }
  if (receipt.bypassUi === true) {
    bits.push('bypassUi');
  }
  bits.push(`seq=${receipt.atSeq ?? '-'}`);
  bits.push(`digest ${shortDigest(receipt.digestBefore)}→${shortDigest(receipt.digestAfter)}`);
  if (typeof receipt.elapsedMs === 'number') {
    bits.push(`${Math.round(receipt.elapsedMs)}ms`);
  }
  if (receipt.dryRun === true) {
    bits.push('dryRun（未注入）');
  }
  if (receipt.executed === false && receipt.dryRun !== true) {
    bits.push('executed=false');
  }
  if (receipt.replayed === true) {
    bits.push('replayed');
  }
  if (receipt.noop === true) {
    bits.push('noop（值未变）');
  }
  return `${tool} ${node}${alias}${label} · ${bits.join(' · ')}`;
}

/** 渲染动作回执。ok=false 时首行是 `✗ code message`，但仍要带上已完成步骤与现场。 */
export function renderReceipt(receipt: Receipt): string {
  const lines: string[] = [];

  if (receipt.ok === false) {
    const error = receipt.error ?? {};
    const code = error.code ?? 'GAME_ERROR';
    const message = error.message ?? '动作失败';
    lines.push(`✗ ${code} ${message}`);
    if (error.hint) {
      lines.push(`hint: ${error.hint}`);
    }
    lines.push(`action: ${renderReceiptHeadline(receipt)}`);
  } else {
    lines.push(`✓ ${renderReceiptHeadline(receipt)}`);
  }

  if (Array.isArray(receipt.hitPoint) && receipt.hitPoint.length >= 2) {
    lines.push(
      `hitPoint=[${receipt.hitPoint[0]},${receipt.hitPoint[1]}] adjusted=${receipt.pointAdjusted === true ? 'true' : 'false'}`,
    );
  }
  if (receipt.valueAfter !== undefined && receipt.valueAfter !== null) {
    lines.push(`valueAfter=${compactJson(receipt.valueAfter, 60)}`);
  }
  if (receipt.mode) {
    lines.push(`mode=${receipt.mode}`);
  }
  if (typeof receipt.dryRunPlan === 'string' && receipt.dryRunPlan !== '') {
    lines.push(`dryRunPlan: ${clip(receipt.dryRunPlan, 200)}`);
  }

  lines.push(...renderSteps(receipt.steps));
  lines.push(...renderEffects(receipt.effects));
  lines.push(renderStateSummary(receipt.state));

  return lines.join('\n');
}

export function renderWait(result: WaitResult): string {
  const lines: string[] = [];
  const converged = result.converged === true;
  const waited = typeof result.waitedMs === 'number' ? `${Math.round(result.waitedMs)}ms` : '-';
  lines.push(
    `${converged ? '✓' : '✗'} wait(until=${result.until ?? '?'}) ${converged ? 'converged' : 'not converged'} in ${waited} · seq=${result.atSeq ?? '-'}`,
  );
  lines.push(renderStateSummary(result.state));
  return lines.join('\n');
}

export function renderEvents(result: EventsResult): string {
  const events = Array.isArray(result.events) ? result.events : [];
  const lines: string[] = [];
  const bits = [`events(${events.length})`, `lastSeq=${result.lastSeq ?? '-'}`];
  if (result.more === true) {
    bits.push('more=true（本次被 limit 截断，lastSeq 只推进到已返回的最后一条）');
  }
  if (typeof result.evicted === 'number' && result.evicted > 0) {
    bits.push(`evicted=${result.evicted}（缓冲淘汰过事件，可能漏了，应重新 observe）`);
  }
  lines.push(bits.join(' · '));

  for (const event of events) {
    const seq = event.seq ?? '-';
    const type = event.type ?? '?';
    const data = event.data === undefined ? '' : ` ${compactJson(event.data, 80)}`;
    lines.push(clip(` ${seq} ${type}${data}`, EVENT_LINE_MAX));
  }
  if (events.length === 0) {
    lines.push(' （没有新事件）');
  }
  return lines.join('\n');
}

export function renderQuery(id: string, result: QueryResult): string {
  const lines = [`query ${id} · atSeq=${result.atSeq ?? '-'}`];
  lines.push(compactJson(result.data, 4000));
  lines.push(...renderTruncated(result.truncated));
  return lines.join('\n');
}

function renderManifestSection(title: string, entries: ManifestEntry[] | undefined): string[] {
  if (!Array.isArray(entries) || entries.length === 0) {
    return [];
  }
  const lines = [`${title}(${entries.length}):`];
  for (const entry of entries) {
    const id = entry.id ?? '(无 id)';
    const head = typeof entry.title === 'string' && entry.title !== '' ? `「${clip(entry.title, 24)}」` : '';
    const extra: string[] = [];
    if (typeof entry['risk'] === 'string') {
      extra.push(`risk=${entry['risk']}`);
    }
    if (typeof entry['execKind'] === 'string') {
      extra.push(`exec=${entry['execKind']}`);
    }
    if (typeof entry['nodeId'] === 'string') {
      extra.push(`→ ${entry['nodeId']}`);
    }
    if (entry['params'] && typeof entry['params'] === 'object') {
      extra.push(`params=${compactJson(entry['params'], 120)}`);
    }
    const summary = typeof entry.summary === 'string' && entry.summary !== '' ? ` — ${clip(entry.summary, 60)}` : '';
    lines.push(clip(` ${id}${head}${extra.length > 0 ? ' ' + extra.join(' ') : ''}${summary}`, CONTROL_LINE_MAX + 40));
  }
  return lines;
}

export function renderManifest(result: ManifestResult): string {
  const game = result.game ?? {};
  const lines = [`manifest · game=${game.title ?? game.id ?? 'unknown'}${game.version ? ' v' + game.version : ''}`];
  lines.push(...renderManifestSection('queries', result.queries));
  lines.push(...renderManifestSection('actions', result.actions));
  lines.push(...renderManifestSection('playbooks', result.playbooks));
  lines.push(...renderManifestSection('states', result.states));
  lines.push(...renderManifestSection('events', result.events));
  lines.push(...renderManifestSection('aliases', result.aliases));
  return lines.join('\n');
}

function renderSchemaFields(params: unknown): string[] {
  if (!params || typeof params !== 'object') {
    return [];
  }
  const entries = Object.entries(params as Record<string, unknown>);
  if (entries.length === 0) {
    return ['params: （无）'];
  }
  const lines = [`params(${entries.length}):`];
  for (const [name, raw] of entries) {
    const field = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>;
    const bits: string[] = [];
    if (typeof field['type'] === 'string') {
      bits.push(String(field['type']));
    }
    if (field['required'] === true) {
      bits.push('必填');
    }
    if (field['default'] !== undefined) {
      bits.push(`默认=${compactJson(field['default'], 30)}`);
    }
    if (Array.isArray(field['values'])) {
      bits.push(`取值=${field['values'].map(String).join('|')}`);
    }
    if (typeof field['min'] === 'number' || typeof field['max'] === 'number') {
      bits.push(`范围=${String(field['min'] ?? '-')}..${String(field['max'] ?? '-')}`);
    }
    const desc = typeof field['desc'] === 'string' ? ` — ${clip(field['desc'], 60)}` : '';
    lines.push(clip(` ${name}: ${bits.join(' ')}${desc}`, CONTROL_LINE_MAX + 20));
  }
  return lines;
}

export function renderDescribe(kind: string, id: string, result: Record<string, unknown>): string {
  const lines = [`describe ${kind} ${id}`];
  const title = result['title'];
  const summary = result['summary'];
  if (typeof title === 'string' && title !== '') {
    lines.push(`title: ${title}`);
  }
  if (typeof summary === 'string' && summary !== '') {
    lines.push(`summary: ${clip(summary, 200)}`);
  }

  const meta: string[] = [];
  for (const key of ['risk', 'execKind', 'bypassUi', 'availableIn', 'cost', 'nodeId', 'kind']) {
    const value = result[key];
    if (value !== undefined && value !== null && value !== '') {
      meta.push(`${key}=${typeof value === 'object' ? compactJson(value, 60) : String(value)}`);
    }
  }
  if (meta.length > 0) {
    lines.push(meta.join(' · '));
  }

  lines.push(...renderSchemaFields(result['params']));

  const steps = result['steps'];
  if (Array.isArray(steps) && steps.length > 0) {
    lines.push(`steps(${steps.length}):`);
    steps.forEach((step, index) => {
      lines.push(clip(` ${index + 1}. ${compactJson(step, 100)}`, CONTROL_LINE_MAX));
    });
  }

  const examples = result['examples'];
  if (Array.isArray(examples) && examples.length > 0) {
    lines.push('examples:');
    for (const example of examples) {
      lines.push(clip(` ${compactJson(example, 100)}`, CONTROL_LINE_MAX));
    }
  }

  return lines.join('\n');
}

/** 玩法介绍：text 已是完整可读正文，渲染只补来源与元信息，不重复堆结构化字段。 */
const WIDGET_MAP_MAX = 60;

/** Widget Map 文本通道：按窗口分组列出全局控件、用途与跳转，只吃 text 的客户端也能掌握拓扑。 */
function renderWidgetMap(result: IntroResult): string[] {
  const widgets = Array.isArray(result.widgets) ? result.widgets : [];
  const source = result.widgetsSource === 'pack' ? 'pack' : 'framework';
  const lines = [`widget map (source=${source}, ${widgets.length} entries):`];
  if (widgets.length === 0) {
    lines.push('  （暂无控件地图）');
    return lines;
  }

  const groups = new Map<string, WidgetMapEntry[]>();
  for (const widget of widgets.slice(0, WIDGET_MAP_MAX)) {
    if (!widget || typeof widget.id !== 'string' || widget.id === '') {
      continue;
    }
    const windowName =
      typeof widget.window === 'string' && widget.window !== '' ? widget.window : '(全局)';
    const bucket = groups.get(windowName);
    if (bucket) {
      bucket.push(widget);
    } else {
      groups.set(windowName, [widget]);
    }
  }

  for (const [windowName, entries] of groups) {
    lines.push(`  ${windowName}:`);
    for (const widget of entries) {
      const title = typeof widget.title === 'string' && widget.title !== '' ? ` ${clip(widget.title, 80)}` : '';
      const meta = [
        typeof widget.kind === 'string' && widget.kind !== '' ? `kind=${widget.kind}` : '',
        typeof widget.target === 'string' && widget.target !== '' ? `-> ${widget.target}` : '',
        typeof widget.when === 'string' && widget.when !== '' ? `when ${widget.when}` : '',
      ].filter(Boolean).join(' ');
      lines.push(`    - ${widget.id}${title}${meta ? ` [${meta}]` : ''}`);
    }
  }
  if (widgets.length > WIDGET_MAP_MAX) {
    lines.push(`  ... 另有 ${widgets.length - WIDGET_MAP_MAX} 项，见 structuredContent.widgets`);
  }
  return lines;
}

export function renderIntro(result: IntroResult): string {
  const lines: string[] = [];
  const source = result.source === 'pack' ? 'pack' : 'framework';
  const available = result.available === true ? 'true' : 'false';
  lines.push(`intro · ${result.title ?? '玩法介绍'} · source=${source} · available=${available}`);
  if (typeof result.summary === 'string' && result.summary !== '') {
    lines.push(`summary: ${clip(result.summary, 200)}`);
  }
  lines.push(typeof result.text === 'string' && result.text !== '' ? result.text : '（未提供玩法说明文本）');
  lines.push(...renderWidgetMap(result));
  if (typeof result.note === 'string' && result.note !== '') {
    lines.push(`note: ${clip(result.note, 200)}`);
  }
  return lines.join('\n');
}

// ------------------------------------------------------------------
// 错误 / 帮助
// ------------------------------------------------------------------

/** 错误文本：首行 `✗ <code> <message>`，次行 hint；带快照时附 level-0 现场。 */
export function renderError(error: BridgeErrorPayload): string {
  const lines = [`✗ ${error.code} ${error.message}`];
  if (error.hint) {
    lines.push(`hint: ${error.hint}`);
  }
  if (error.retryable) {
    lines.push('retryable: true');
  }
  const snapshot = error.snapshot as Snapshot | undefined;
  if (snapshot && typeof snapshot === 'object') {
    lines.push(renderSnapshot(snapshot, { budgetTokens: 400 }));
  }
  return lines.join('\n');
}

export interface HelpInput {
  rulesText: string;
  manifest: ManifestResult | null;
  manifestError: string | null;
  topic: string;
}

export function renderHelp(input: HelpInput): string {
  const lines: string[] = [];
  // topic=rules 只要守则，quickstart 只要目录，缺省（all）两者都给。
  const wantRules = input.topic !== 'quickstart';
  const wantManifest = input.topic !== 'rules';

  if (wantRules) {
    lines.push(input.rulesText);
  }

  if (!wantManifest) {
    return lines.join('\n');
  }

  if (input.manifestError) {
    lines.push('');
    lines.push(`本游戏能力目录不可用：${input.manifestError}`);
    lines.push('（桥未连上时属正常：先让用户在 Unity 里进入 Play 模式，再调 game_manifest）');
    return lines.join('\n');
  }

  if (input.manifest) {
    lines.push('');
    lines.push('本游戏最短上手：');
    lines.push(renderManifest(input.manifest));
    lines.push('');
    lines.push('自定义动作用法：game_manifest(section=actions) → game_describe(kind=action, id=…) → game_invoke(id, params)。');
    lines.push('观察用 game_observe(view=screen)；落定用 game_wait(until=stable)；异步结果查 game_events。');
  }

  return lines.join('\n');
}
