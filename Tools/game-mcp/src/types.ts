/**
 * [INPUT]: 依赖 Tools/game-mcp/protocol/gap-v1.json（契约 models 段）
 * [OUTPUT]: 对外提供 Snapshot / Control / WindowEntry / Hint / Receipt / StepReceipt / WaitResult / EventEntry / QueryResult 等类型
 * [POS]: 网关侧的契约形状。所有字段都写成可选 + 索引签名：契约「只增不改」，网关不能因为桥多回一个字段就崩
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 约定：以下划线开头的键（_diff / _chain / _stats …）是桥侧扩展字段，不在契约里，
 * 网关原样透传但渲染时按需使用。
 */

export interface ControlState {
  visible?: boolean;
  enabled?: boolean;
  selected?: boolean;
  checked?: boolean;
  editable?: boolean;
  focus?: boolean;
}

export interface ControlCell {
  list?: string;
  index?: number;
  key?: string;
}

export interface Control {
  id: string;
  alias?: string | null;
  kind?: string;
  label?: string | null;
  state?: ControlState;
  actions?: string[];
  rect?: number[];
  window?: string;
  layer?: string;
  cell?: ControlCell;
  value?: unknown;
  tags?: string[];
  hint?: string | null;
  [key: string]: unknown;
}

export interface WindowEntry {
  id: string;
  title?: string | null;
  layer?: string;
  modal?: boolean;
  focus?: boolean;
  closable?: boolean;
  state?: string | null;
  transitioning?: boolean;
  [key: string]: unknown;
}

export interface Hint {
  kind?: string;
  text?: string;
  target?: string | null;
  [key: string]: unknown;
}

export interface Truncated {
  more?: string | null;
  shown?: number;
  total?: number;
}

export interface FlowInfo {
  state?: string | null;
  sinceSeq?: number | null;
  machine?: string | null;
}

export interface Snapshot {
  schema?: string;
  game?: { id?: string; title?: string; version?: string };
  session?: { id?: string; mode?: string; paused?: boolean; readOnly?: boolean };
  seq?: number;
  timeMs?: number;
  digest?: string;
  scene?: { unity?: string };
  flow?: FlowInfo;
  windows?: WindowEntry[];
  controls?: Control[];
  gameplay?: Record<string, unknown> | null;
  hints?: Hint[];
  flags?: Record<string, boolean>;
  truncated?: Truncated | null;
  cached?: boolean;
  [key: string]: unknown;
}

export interface StateSummary {
  flow?: string | null;
  windows?: string[];
  transitioning?: string[];
  flags?: Record<string, boolean>;
  [key: string]: unknown;
}

export interface ReceiptError {
  code?: string;
  message?: string;
  hint?: string | null;
  retryable?: boolean;
  snapshot?: Snapshot;
}

export interface StepReceipt {
  stepIndex?: number;
  kind?: string;
  nodeId?: string | null;
  ok?: boolean;
  code?: string | null;
  hint?: string | null;
  [key: string]: unknown;
}

export interface Receipt {
  ok?: boolean;
  actionId?: string;
  tool?: string;
  target?: { node?: string | null; label?: string | null; alias?: string | null };
  executed?: boolean;
  dryRun?: boolean;
  risk?: string;
  bypassUi?: boolean;
  hitPoint?: number[];
  pointAdjusted?: boolean;
  atSeq?: number;
  digestBefore?: string;
  digestAfter?: string;
  effects?: Array<Record<string, unknown>>;
  state?: StateSummary;
  elapsedMs?: number;
  replayed?: boolean;
  noop?: boolean;
  valueAfter?: unknown;
  mode?: string;
  dryRunPlan?: string;
  steps?: StepReceipt[];
  error?: ReceiptError;
  [key: string]: unknown;
}

export interface WaitResult {
  converged?: boolean;
  waitedMs?: number;
  state?: StateSummary;
  until?: string;
  atSeq?: number;
  [key: string]: unknown;
}

export interface WidgetMapEntry {
  id: string;
  window?: string | null;
  title?: string;
  kind?: string | null;
  target?: string | null;
  when?: string | null;
  [key: string]: unknown;
}

export interface IntroResult {
  available?: boolean;
  source?: 'pack' | 'framework';
  title?: string;
  summary?: string | null;
  text?: string;
  highlights?: string[] | null;
  steps?: string[] | null;
  widgets?: WidgetMapEntry[];
  widgetsSource?: 'pack' | 'framework';
  note?: string | null;
  [key: string]: unknown;
}

export interface EventEntry {
  seq?: number;
  t?: number;
  type?: string;
  data?: Record<string, unknown>;
  [key: string]: unknown;
}

export interface EventsResult {
  events?: EventEntry[];
  lastSeq?: number;
  more?: boolean;
  evicted?: number;
  [key: string]: unknown;
}

export interface QueryResult {
  atSeq?: number;
  data?: unknown;
  truncated?: Truncated | null;
  [key: string]: unknown;
}

export interface ManifestEntry {
  id?: string;
  kind?: string;
  title?: string;
  summary?: string | null;
  [key: string]: unknown;
}

export interface ManifestResult {
  schema?: string;
  game?: { id?: string; title?: string; version?: string };
  queries?: ManifestEntry[];
  actions?: ManifestEntry[];
  playbooks?: ManifestEntry[];
  states?: ManifestEntry[];
  events?: ManifestEntry[];
  aliases?: ManifestEntry[];
  [key: string]: unknown;
}

/** 通用「桥回的对象」，渲染器按需取字段。 */
export type BridgeObject = Record<string, unknown>;
