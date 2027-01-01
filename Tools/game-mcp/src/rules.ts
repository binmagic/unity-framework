/**
 * [INPUT]: 无
 * [OUTPUT]: 对外提供 RULES_TEXT（12 条守则 + 反模式）、SERVER_INSTRUCTIONS、SHORT_STUB、CLAUDE_MD_BLOCK
 * [POS]: T7.7 的单一真源。server instructions / game_help / 根 CLAUDE.md 短桩三处都从这里取，
 *        改守则只改这一个文件——三处不同源就一定会漂
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 文本与 Docs/game-agent-mcp-design.md §6 一致（12 条 + 反模式），措辞可微调但条数与语义不能少。
 */

/** 12 条守则正文（不含反模式）。 */
export const RULES = [
  '先看后动：新会话或每次状态明显变化后先 game_observe，不凭记忆猜界面。',
  '只认 id，不猜坐标：控件用 observe 返回的 nodeId / @alias 指定；坐标仅最后手段。',
  '一动作一确认：每次操作读回执；ok=false 按 code / hint 处理，同一失败最多重试 1 次。',
  '用 wait 不用 sleep：用 game_wait（stable / node / event）等落定，不靠盲等。',
  '异步结果看 events：回执没体现的变化（到账、匹配成功、报错 toast）查 game_events。',
  '只调清单里的动作：自定义动作只调 manifest 里声明过的 id；参数按 game_describe 的 schema。',
  '风险确认：irreversible / external 先征得用户明确同意；gm.* 默认不用，除非用户明说在调试环境。',
  '有界执行：单任务有步数与时长上限；连续两次卡住即停，交现场（快照摘要 + 错误码 + actionId）。',
  '以最新快照为准：动作带 expectSeq；NODE_STALE 就重新 observe，不合并过期信息。',
  '不越权不顺手：只做被要求的事——不顺手领奖励、清红点、关无关弹窗、点广告或活动入口。',
  '可追溯汇报：结论带 nodeId / actionId / seq / 错误码，让用户能复核。',
  '未知即问：找不到控件或能力时，扩范围 observe → game_describe → 仍无则报告「该游戏未暴露此能力」，不硬点、不编造。',
] as const;

/** 常见反模式（供模型自检）。 */
export const ANTI_PATTERNS = [
  '拿旧快照套新界面连点；背坐标硬点；吞掉 ok=false 继续往下做。',
  '用 gm.* 改数据冒充「操作验证通过」；把「点过了」当「成功了」。',
  '任务外的点击（关弹窗、领奖励）改变游戏状态。',
  '把 BRIDGE_UNREACHABLE / GAME_PAUSED 当游戏 bug 反复重试——这是 Editor 状态问题（没进 Play、已暂停、域重载中），先告知用户处理。',
] as const;

/** 守则全文（game_help 返回它）。 */
export const RULES_TEXT = [
  '操作守则（12 条）：',
  ...RULES.map((rule, index) => `${index + 1}. ${rule}`),
  '',
  '常见反模式（自检）：',
  ...ANTI_PATTERNS.map((item) => `- ${item}`),
].join('\n');

/**
 * MCP initialize 的 server instructions。
 *
 * 前 512 字符必须自成一段——部分客户端（Codex）只把开头喂给模型做「要不要用这个 server」的判断。
 */
export const SERVER_INSTRUCTIONS = [
  'game-mcp 让你操作 Unity Editor 里正在运行的游戏（Play 模式）：观察界面、点击/输入/拖拽控件、读玩法数据、调游戏自定义动作。',
  '首次连接按固定顺序完成认知：game_help() → game_intro(detail=true) 读玩法介绍与 Widget Map → game_manifest(section=all) 列能力 → game_observe(view=screen) 看当前界面；没走完这四步就动界面属于违规。',
  '核心循环：game_observe 看界面 → 用 nodeId 或 @alias 指定控件 → game_click / game_input / game_set / game_drag → 读回执（ok / code / hint / effects）→ 需要落定时用 game_wait。',
  '自定义能力先 game_manifest 列目录、game_describe 看参数，再 game_invoke 调用；game_intro 只读，不操作界面、不触发引导。',
  '动作带 expectSeq（observe 的 seq），回 NODE_STALE 就重新 observe。',
  'BRIDGE_UNREACHABLE / BRIDGE_BUSY / GAME_PAUSED 是 Editor 状态问题（没进 Play、桥被占用、已暂停），告知用户处理，不要重试硬闯。',
  '',
  RULES_TEXT,
].join('\n');

/** 根 CLAUDE.md 短桩正文（3–5 行，指向 game_help）。 */
export const SHORT_STUB = [
  '本仓库带 game-mcp（Unity Editor Play 模式下的游戏操作 MCP）。',
  '要操作游戏界面、读玩法数据或调游戏自定义动作时，**先按 `game_help` → `game_intro(detail=true)` → `game_manifest` → `game_observe` 完成认知**，再动界面。',
  '不要凭记忆猜界面：先 `game_observe`，用返回的 nodeId / @alias 指定控件；`game_intro` 的 Widget Map 列出全局控件与界面拓扑。',
  '没进 Play 模式时所有游戏工具回 `BRIDGE_UNREACHABLE`——先告知用户进入 Play，不要重试硬闯。',
].join('\n');

/** 根 CLAUDE.md 的带标记块（幂等替换 / --remove 的锚点）。 */
export const CLAUDE_MD_BLOCK = [
  '<!-- game-agent:begin -->',
  SHORT_STUB,
  '<!-- game-agent:end -->',
].join('\n');

export const CLAUDE_MD_BEGIN = '<!-- game-agent:begin -->';
export const CLAUDE_MD_END = '<!-- game-agent:end -->';
