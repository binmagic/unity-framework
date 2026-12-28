# 无自研后端的小游戏账号与云存档方案（CloudBase 云函数）

> 状态：设计定稿（2026-12-28，待评审）· 选型已拍板：**方案 A（云函数 + BaaS）**，统一入口选**腾讯云开发 CloudBase HTTP 云函数** · 本期不落地代码，排期在 T5 / C1–C3
> 依据：微信开放文档《后端服务指引》与云开发文档、抖音开放平台《云函数开发指南》/《抖音云》FAQ、TapTap 开发者中心 TDS 文档与 `developer.taptap.cn/minigameapidoc`、4399 开放平台文档（2026-12-28 核实）；上游 [minigame_plan.md](./minigame_plan.md) §登录账号契约、[minigame_technical_design.md](./minigame_technical_design.md) §5、[minigame_services_design.md](./minigame_services_design.md) §7/§10、[taptap_implementation_plan.md](./taptap_implementation_plan.md) §1.1
> 台账：[minigame_progress.md](./minigame_progress.md) §3 决策记录（2026-12-28 行）

---

## 0. 前提与结论

**「没有自研后端」≠「不能有账号」，但「完全零服务端代码」不能做安全登录。**

四端登录都只给客户端一个一次性、短时效凭据（微信/抖音/TapTap 是 `code`，TapTap code 有效期 5 分钟；4399 是 `openId + token + sign`）。要把它换成稳定的平台身份 `openid`，必须调用服务端接口并携带 AppSecret / Master Key —— **Secret 不能进 WebGL 客户端包**（可反编译、可抓包，审核也卡）。

所以最低限度需要一个**托管的可信执行环境**：云函数 / BaaS。不招后端、不买服务器、不运维，写几个 Node.js 函数即可。

**选型结论（D-A1）**：不用任何一家小游戏平台的内建云函数作为主后端，统一用**腾讯云开发 CloudBase 的 HTTP 云函数 + 文档型数据库**作为四端共用入口。微信端可按需叠加 `wx.cloud.callFunction`（CloudBase 与微信云开发同源，且微信云开发控制台可直接复用腾讯云环境），但客户端主协议仍是统一 HTTPS，避免四端四套 SDK。

---

## 1. 四家平台云能力核实矩阵（2026-12-28）

| 平台 | 内建云函数 / 云开发 | 门槛与实情 | 本方案用法 |
|---|---|---|---|
| **微信小游戏** | ✅ **微信云开发**（`wx.cloud.callFunction` / 云数据库 / 云存储 / 云托管） | 官方《后端服务指引》明确列出「自建后端 / 云开发 / 混合」三种模式；有免费基础套餐；腾讯云控制台创建的云开发环境可在微信云开发控制台「使用已有腾讯云环境」绑定 | 统一走 HTTPS 调 CloudBase HTTP 云函数；可选在微信端切 `wx.cloud.callFunction` 免鉴权拿 OPENID |
| **抖音小游戏** | ✅ **抖音云**（云函数 / 云托管 + 云数据库 + 对象存储） | 云函数**白名单开放**（需在控制台申请体验）；运行时 Node.js 14；小游戏用 `tt.createCloud({envID,serviceID}).callContainer()`，基础库 ≥ 2.88.0.0；单服务 QPS 500、响应包 ≤ 1MB；官方 FAQ 明说抖音云 SDK 只服务抖音端，**多端一套代码应统一用自定义域名 HTTP 请求云托管服务** | 与官方多端口径一致，走统一 HTTPS 入口；不接抖音云 SDK |
| **TapTap 小游戏** | 🟡 小游戏侧无内建「云函数」入口；平台另有 **TDS（TapTap 开发者服务）** 云引擎 + 云函数 + 内建账户 + 云存档 | TDS 需**工单申请开通**，主要面向 App 游戏（Unity/Android/iOS/UE4）；小游戏侧提供 `Tap.Login`（拿 code）、`Tap.CheckSession`、`TapCloudSave`（云存档），服务端 `GET https://cloud-miniapp.tapapis.cn/auth/v1/jscode2session` 仍需自己执行；TDS 云存档文档明确要求**绑定 API/文件域名 + 开通 TDS 内建账户** | 统一 HTTPS 入口；`code2session` 在云函数里执行；云存档一期走统一后端，TapTap 原生 `TapCloudSave` 作为可选增强 |
| **4399 小游戏** | ❌ 无云函数 / 云开发 | H5 侧 `h5api.login` 回 `uId/userName`，排行榜 API 等；正式身份需服务端 `Check_Login_DH_V2.aspx` 验签（`MD5(accountId+areaId+orderPrice+orderId+orderTimestamp+itemId+channelId+appkey)`）；游戏盒小游戏工具配「域名白名单」 | **当前口径只做架构、不实际对接**；接口契约按 `platform=4399` 预留 |

**为什么不用「每家用每家的云」**：SDK 不同、鉴权不同、抖音要白名单审批、TapTap 要工单，四套后端等于四个项目。统一 CloudBase HTTP 入口是唯一一套代码覆盖四端的路径。

---

## 2. 总体架构

```
  微信 wx.login      抖音 tt.login      TapTap Tap.Login      4399 login(预留)
        │                  │                   │                    │
        └──────────────────┴───────────────────┴────────────────────┘
                                    一次性 code / 凭据（不落盘）
                                            ▼
                        ┌───────────────────────────────────┐
                        │  客户端 CloudAuthBackend : IAuthBackend │
                        │  BestHTTP/UnityWebRequest → HTTPS POST │
                        └───────────────────────────────────┘
                                            ▼
              ┌─────────────────────────────────────────────────────┐
              │  腾讯云开发 CloudBase · HTTP 云函数（AppSecret 在环境变量） │
              │  /auth/platform/login   code2session / 验签 → uid+token │
              │  /auth/session/verify   会话有效性校验                  │
              │  /save/get · /save/put  玩家存档（乐观锁）               │
              │  /mg/ad/grant           广告发奖权威校验 + 幂等           │
              └─────────────────────────────────────────────────────┘
                                            ▼
                   文档型数据库：platform_identity / player / player_save / ad_grant_log
```

**职责边界**
- 客户端 `IAuthProvider` / `SDKManager`：只负责调平台 SDK 拿 code，不换 openid、不落盘 code（沿用 [minigame_technical_design.md](./minigame_technical_design.md) §5.5 安全规则）
- 云函数：唯一持有 AppSecret、唯一签发游戏 `uid` 与 `token`、唯一裁决存档冲突与发奖
- `AuthService` / `LoginState` / 登录 UI：完全不动，只把 `IAuthBackend` 实现从 Mock 换成 Cloud

---

## 3. 云函数接口契约

统一 `POST https://<CLOUDBASE_HTTP_HOST>/<function>`，`Content-Type: application/json`，TLS 必选；所有响应 `{ code, message, data?, serverTime }`，`code=0` 为成功。

### 3.1 `/auth/platform/login`（身份兑换）

**请求**

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `platform` | string | 是 | `wechat` / `douyin` / `taptap` / `4399` |
| `appId` | string | 是 | 平台分配的 AppID，云端与环境变量白名单比对 |
| `authCode` | string | 是 | 一次性 code；4399 为拼接凭据或由服务端验签字段 |
| `sign` | string | 4399 | 4399 验签串 |
| `deviceId` | string | 否 | 设备指纹，仅风控记录 |
| `clientVersion` / `resVersion` | string | 否 | 版本判定与灰度 |
| `clientForm` | string | 否 | 与 `PlatformBuildInfo` 一致，用于会话恢复校验 |
| `nonce` / `ts` | string / long | 是 | 防重放（服务端校验时间窗 ±5min + nonce 去重） |

**服务端逻辑**
1. 校验 `appId` 属于本平台配置白名单、`ts/nonce` 有效。
2. 按 `platform` 分支换取身份：
   - 微信：`code2Session` 或云函数内 `cloud.getWXContext()` → `openid / unionid? / session_key`
   - 抖音：`code2Session` → `openid / unionid? / session_key`
   - TapTap：`GET https://cloud-miniapp.tapapis.cn/auth/v1/jscode2session?appid&secret&js_code&grant_type=authorization_code` → `openid / unionid? / session_key`；错误码 `1040029`（code 无效/过期）映射为 `1002` 让客户端重登，`-1` 视为服务端/配置错误不可重试
   - 4399（预留）：`Check_Login_DH_V2.aspx` + MD5 验签 → `accountId`
3. `session_key` **只留云端或丢弃，绝不下发客户端、绝不进日志**。
4. 用 `(platform, openid)` 查 `platform_identity`；无则建 `uid`（如 `u_<nanoid>`）并建 `player` 文档。
5. 签发无状态 token（HMAC-SHA256，密钥在环境变量，载荷 `uid / platform / exp / jti`），有效期 7 天。

**响应**

```json
{
  "code": 0, "message": "ok", "serverTime": 1766900000,
  "data": {
    "uid": "u_8f2c...", "token": "<hmac-token>", "expireAtUnix": 1767504800,
    "isNew": false, "displayName": "玩家", "avatarUrl": "",
    "isGuest": false, "platform": "taptap", "clientForm": "taptap"
  }
}
```

**错误码**

| code | 语义 | 客户端行为 |
|---|---|---|
| 1001 | 参数非法 / appId 不匹配 | 阻断，上报 |
| 1002 | code 无效或过期（含 TapTap `1040029`、微信 `40029`） | 重新调 `IAuthProvider.Login()` 一次 |
| 1003 | 平台验签失败（4399） | 阻断，上报 |
| 1004 | 平台 Secret/配置错误 | 阻断，提示维护，不可重试 |
| 1005 | 频率限制 | 退避重试 |
| 1006 | 服务不可用 | 退避重试，超限回退游客 |
| 1007 | 客户端版本过低 | 提示升级 |
| 1008 | 账号封禁 / 风控拒绝 | 阻断 |

### 3.2 `/auth/session/verify`（会话恢复校验）

请求 `{ token, clientForm }` → 响应 `data: { uid, platform, expireAtUnix, valid }`。`AuthService.Restore()` 在本地 session 未过期时调用，校验失败清除 `minigame.auth.session.v1` 并回登录流程；断网时允许离线使用本地 session（游戏为弱联网单机向，见 §8）。

### 3.3 `/save/get` · `/save/put`（玩家存档）

- 请求：`{ token, slot, expectUpdatedAt?, data }`（`data` 为 JSON 字符串或对象，单档默认上限 256KB，与 [minigame_services_design.md](./minigame_services_design.md) §10 一致）
- `/save/put` 带 `expectUpdatedAt` 乐观锁：不匹配返回 `code=2001, data.conflict=true, data.serverUpdatedAt`，由 Lua 弹「覆盖 / 合并 / 取消」（D7）
- 存档内容云端不解析业务字段、不落日志

### 3.4 `/mg/ad/grant`（广告发奖权威接口，T5 启用）

请求 `{ token, reqId, sceneTag, adUnitId, platform }`；服务端校验 token、`sceneTag` 白名单、每日频次上限，并以 `reqId` 为唯一键做幂等（重复请求返回原结果，不重复发奖）；落 `ad_grant_log`。客户端纪律仍遵循 D6：**只有 `ended==true` 才发奖请求**，服务端是第二道防线。

### 3.5 `/auth/bind`（可选，跨端互通）

把第二平台的 `platform_identity` 绑定到已有 `uid`，需已登录 token + 短信/邮箱验证码二次确认；本期不做，留接口。

---

## 4. 数据模型（CloudBase 文档型数据库）

| 集合 | 主键 / 索引 | 字段 |
|---|---|---|
| `platform_identity` | `_id`；唯一索引 `(platform, openid)` | `platform, openid, unionid?, uid, createdAt, lastSeenAt` |
| `player` | `_id = uid` | `uid, displayName, avatarUrl, status, createdAt, lastLoginAt, bindPhone?` |
| `player_save` | `_id = uid_slot`；唯一索引 `(uid, slot)` | `uid, slot, data, updatedAt, version` |
| `ad_grant_log` | `_id = reqId` | `reqId, uid, sceneTag, adUnitId, reward, grantedAt, platform` |

Token 无状态、不落库；登出/封禁如需即时生效，增设 `session_blacklist`（按 `jti` 过期自动清理）。**所有集合禁止存 `code`、`session_key`、4399 `token/sign`。**

---

## 5. 客户端接线（对齐现有 `IAuthBackend` 契约）

[minigame_technical_design.md](./minigame_technical_design.md) §5.1 已定义替换点，无需改动上层：

```csharp
public interface IAuthBackend
{
    void Exchange(AuthCredential credential, Action<AuthExchangeResult> callback);
}
```

新增 `CloudAuthBackend : IAuthBackend`：

- 用 **BestHTTP**（工程已有）发 HTTPS POST；回调切回主线程，**不创建线程**（符合 `AuthService.Update` 主线程约束）
- `AuthCredential` 透传 `provider / code / sign / appId / deviceId / clientVersion / resVersion / clientForm`
- 成功后填 `AuthSession { uid, displayName, token, expireAtUnix, isGuest, provider, clientForm }`，沿用 `AuthService` 的 `minigame.auth.session.v1` 存储（§5.4；**不存 code、openid、session_key**）
- 兑换完成立即清空 `credential.code`；日志只打 `provider`、code 长度、耗时与 `code` 数值（沿用 `MaskSensitiveLogData`）
- 失败映射 §3.1 错误码到 `AuthExchangeResult.errorCode`，`1002` 触发上层重登一次

**唯一装配替换**：`PlatformServices` 中 `new MockAuthBackend()` → `new CloudAuthBackend(endpoint, buildInfo)`；Editor 下仍用 Mock（可通过配置切换真实云函数做联调）。UI、状态机、各平台 Provider 零改动。

**当前代码差距（需在 C2 补）**：`Assets/Main/LuaScripts/Loading/AppStartupLoading.lua` 的 `LoginState:OnEnter` 现为 `_loginDone = true` 简化版，`Loading/LoadingState/LoginState.lua` 完整版逻辑全被注释；接 `AuthService` 时要恢复该状态机并让 `LoginState` 等 `AuthService` 回调，而不是 `GameOnConnectOK`。

---

## 6. 四端域名与安全配置清单

| 平台 | 需配置项 | 位置 |
|---|---|---|
| **微信** | `request` 合法域名填 CloudBase HTTP 域名；若用 `wx.cloud.callFunction` 则开通云开发并绑定同一 CloudBase 环境 | 微信公众平台 → 开发管理 → 开发设置 → 服务器域名；微信开发者工具「云开发」 |
| **抖音** | 合法域名 / 云托管自定义域名；如要用抖音云函数需**申请白名单**；基础库 ≥ 2.88.0.0 | 抖音开放平台 → 抖音云控制台 → 服务列表 / 域名管理 |
| **TapTap** | 绑定 **API 域名 + 文件域名**（TDS 云存档文档明确要求）；正式 AppID/Secret 入云函数环境变量；如需 TDS 云引擎/云函数另提工单 | TapTap 开发者中心 → 游戏服务；小游戏文档 |
| **4399**（仅架构） | 域名白名单设置；正式对接时配验签 appkey | 4399 游戏盒小游戏工具 → 域名白名单设置 |

**通用硬约束**
- HTTPS + TLS，不能使用 IP / localhost / 通配符（四端均禁），国内平台通常要求域名 ICP 备案
- 各平台 AppID / AppSecret / 4399 appkey **只存云函数环境变量**，不进代码仓库、不进 `TapTapBuildInfo`、不进日志
- 日志脱敏继续走 `SDKManager.MaskSensitiveLogData`（`code/token/sign/session_key/sessionKey/payCode` + TapTap `uid` 打码）；云函数侧同样禁止打印原始请求体中的凭据字段
- 凭据类字段禁入埋点、崩溃日志、`PlayerPrefs`

---

## 7. 云存档策略与平台原生能力的关系

- **一期统一走 CloudBase `/save/get` + `/save/put`**：一套存档格式四端通用，配合乐观锁与字段级合并（防离线覆盖），不依赖任何平台私有 API；对应 [minigame_services_design.md](./minigame_services_design.md) §10 的 `server` Provider
- **TapTap 原生 `TapCloudSave` 作为可选增强**（D11 暂不接）：其文档明确依赖「绑定域名 + 开通 TDS 内建账户」，且存档绑定 `TDSUser`；若启用，则与 CloudBase 存档需明确主副关系（建议 CloudBase 为主、TapTap 云存档做备份/迁移），避免双写冲突
- **微信 / 抖音好友榜**：开放数据域数据不可出域（D10 硬约束），排行榜如需好友维度走 `nativeView`；全局榜可走 CloudBase
- 离线优先：本地先落一份存档兜底，联网后按 `expectUpdatedAt` 合并上传

---

## 8. 分期与验收（C1–C3，约 2~2.5 人日）

| 阶段 | 内容 | 依赖 | 验收标准 |
|---|---|---|---|
| **C1 云端** | CloudBase 环境 + 4 个 HTTP 云函数（login / verify / save / ad-grant）+ 4 张集合与索引 + 环境变量 + 错误码 | 四端正式 AppID/Secret（先可只配 TapTap/微信） | Postman/curl 用测试 code 跑通兑换、token 校验、存档乐观锁冲突、发奖幂等；日志 0 明文凭据 |
| **C2 客户端** | `CloudAuthBackend : IAuthBackend` + `AuthService` 接线 + `LoginState` 恢复 + 会话恢复校验 + Editor Mock 开关 | C1；P0/R1 不阻断 Editor 验证 | Editor/playmode 下 Mock 全流程绿；切真实 endpoint 后能完成 `code → uid+token → 存档读写`；`code` 兑换后内存置空 |
| **C3 四端联调** | 域名白名单配置 + 真机 code2session + 存档/发奖验收 | 正式 AppID、CLI 授权、测试账号、R1 解 | TapTap/微信/抖音真机各自完成登录→存档→重登恢复；错误码 `1002` 能触发自动重登；4399 仅验接口契约不联调 |

**不在本期**：跨端账号绑定与手机号/邮箱验证（`/auth/bind`）、TDS 云引擎与原生云存档、支付发货、防沉迷服务端上报（合规上线前需补，见 §9）。

---

## 9. 风险与开放问题

| 风险 | 说明 | 缓解 |
|---|---|---|
| **合规与防沉迷** | 微信/抖音小游戏涉及付费/登录通常要求实名认证与防沉迷时长上报；TapTap TDS 提供现成实名防沉迷系统（有版号自动对接中宣部），但需要工单开通 | C1 阶段预留 `/compliance/*` 云函数入口；上线前按各平台要求接入，不把它当可选项 |
| **跨端账号互通** | `openid` 在各平台独立，同一玩家在微信和 TapTap 是两个 uid | 本期不做互通；需要时走 `/auth/bind` + 二次验证 |
| **抖音云函数白名单** | 若将来改走抖音云，云函数为白名单开放且仅 Node.js 14 | 本方案不依赖抖音云，规避 |
| **TapTap TDS 工单** | 原生云存档依赖 TDS 内建账户与域名绑定 | 一期统一走 CloudBase，TDS 后置 |
| **P0 / R1** | WebGL 缺 XLua C 扩展（20+ undefined symbol），TapTap 靠 `ERROR_ON_UNDEFINED_SYMBOLS=0` 绕链接 | 真机 C3 前必须解 R1；否则 Lua 启动链与 `require "pb"` 会直接崩 |
| **CloudBase 厂商锁定** | 云函数与文档型 DB 绑定腾讯云 | 表结构与接口契约按通用 REST 设计，必要时可迁 Supabase / LeanCloud（国际版 TapTap 可考虑 Supabase） |

---

## 10. 决策记录

| 编号 | 决策 | 理由 |
|---|---|---|
| **D-A1** | 采用方案 A：云函数 + BaaS，不自建后端 | 无运维成本即可获得权威身份、存档与发奖风控 |
| **D-A2** | 统一用 **CloudBase HTTP 云函数**，不用各家平台内建云函数作主后端 | 微信同源最顺；HTTP 入口四端通用；规避抖音白名单/TapTap 工单/4399 无支持 |
| **D-A3** | 客户端唯一替换点为 `IAuthBackend` → `CloudAuthBackend` | 与 `minigame_technical_design.md` §5.6 预留完全一致，UI/状态机/Provider 零改动 |
| **D-A4** | 云存档一期统一走 CloudBase `server` Provider，TapTap 原生 `TapCloudSave` 后置 | D11 口径本期不接三能力；届时避免双写冲突 |
