# Mahjong 星牌 · 遗留问题与待办记录

> 记录时间：2026-12-31
> 状态：星牌核心逻辑已实现（未提交）；以下为已知未做 / 待补齐项，暂不改动，后续统一处理。

## 已落地的口径（供后续改动对照）

- 星牌自成一类：棋盘与牌槽内整张显示星牌图（`mahjong_sprite` 的 `kind=star`，与暗牌整张显示牌背同理），原图案不再显示。
- **星牌只和星牌配对**（两张星牌相邻入槽即消，不看原 `spriteId`）；普通牌仍按 `spriteId` 相邻配对，星牌与普通牌即使原图案相同也不能配对。配对键统一走 `MahjongBoard.MatchKey`。
- 牌槽内每消掉一张星牌额外触发一次「从棋盘直接消一对」；星牌只成对消，所以消掉一对星牌 = 触发 2 次。
- 奖励消除的对必须满足与玩家手动配对完全一致的条件：**两张都已翻面（明牌）、都物理可选（`IsFreeToMatch`）、能配对（`CanMatch`：星牌对星牌，或同 `spriteId` 普通牌）**。
- 找不到合法对时奖励落空，静默结束（不降级为无视遮挡硬消、不替玩家翻暗牌）。
- 奖励消除不连锁；每对正常计分 / 累计连击；广播 `EventId.MahjongStarBonus`；星牌配对时 `match` 事件传 `0`（不归属任何图案成就）。
- 星牌不消耗图案：`FillSprites` / `ShuffleRemaining` / `ShuffleSprites` / `RefreshTopLayerSprites` 只重排普通牌的 `spriteId`；星牌数必须为偶数，`FillSprites` 遇到奇数张星牌会把最后一张退回普通牌。
- 已知局限：Debug「替换」一次只把一张最上层牌变星牌，单张替换会让星牌成单、原图案缺一张（Debug 不保证可解）；正式生成星牌时应成对给。
- 已知局限：`ShuffleRemaining` 改不了星牌位置，牌槽末尾是星牌而棋盘无自由星牌时，洗牌救援救不了（会正常走失败判定）。

## 待办 / 遗留问题

### 1. 星牌牌面图（已完成，2026-12-31）

状态：美术已补图并接入，本节保留口径备查，不再是待办。

- 图片：`Assets/_Art_Mahjong/Sprites/Game Screen/PNG/Special/StarBadge.png`（179×222，与牌面同比例，整张星牌面）。
- 配表：源表 `Assets/Resources/DataTables/mahjong_sprite.xlsx` 已追加 `[50001, star, common, 1, "Star Badge", 上述路径]`，导出后 `Assets/Main/DataTable/Lua/LuaDatatable/mahjong_sprite.lua` 有 `[50001]` 一行。
- 用法：`MahjongView:ApplyTileFace` 与 `MahjongTrayView` 在牌为星牌时整张加载星牌图（暗牌优先显示牌背）；配表缺 `kind=star` 时回退普通牌图案。

### 2. 棋盘清空但牌槽非空 → 死局

奖励消除可能把棋盘上最后两张牌清掉，而牌槽里还留着未配对的牌：无牌可点，既不满足胜利（棋盘空且牌槽空），也不触发牌槽满判负。普通玩法同样存在此路径，星牌提高触发概率。

待定方案（三选一 / 组合）：
- 棋盘空且牌槽非空：判负；
- 或强制把棋盘牌洗回重开；
- 或判定为平局 / 直接结算。
需先定产品口径，再改 `MahjongGame:OnTileClicked` 胜负判定段。

### 3. Unity Editor 实机验证未做

- 暗牌牌背、星牌整张星牌面、奖励消除动画（放大 + 淡出 0.32s）的观感；
- Debug 下拉（替换为星牌 / 暗牌）点击交互与中文渲染；
- 以上均只有静态/Lua 单测验证，未在 Play 模式看过（星牌已改为整张换面 + 只和星牌配对，需重新看效果）。

### 4. 小项

- `EventId.MahjongStarBonus` 目前无监听方：可接 Toast / 飘字 / 计数等反馈。
- `mahjong_sprite` 无 `kind=back` 行，牌背走内置回退（`Tile Classic/Simple Empty.png`）；美术正式牌背补图方式同第 1 项（加 `kind=back` 行即可）。
- 奖励消除的分数口径沿用 `GetMatchScore()`，是否要额外奖励分待定。
