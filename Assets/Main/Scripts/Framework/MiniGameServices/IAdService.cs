/**
 * [INPUT]: 无外部依赖（纯契约）；回调统一用 System.Action<AdResult>，由 MiniGameServices 路由器消费
 * [OUTPUT]: 对外提供 IAdService 广告服务接口 + AdCaps 能力声明 + AdResult 归一化结果 + MiniGameServiceError 错误码常量
 * [POS]: MiniGameServices 统一服务层（Docs/minigame_services_design.md）的广告契约。D11：本期只接广告，
 *        云存档/排行榜/成就预留（MG_CLOUD_* / MG_RANK_* / MG_ACHV_* 调用回 UNSUPPORTED）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；契约字段与 services_design §3 保持一致，改契约先改文档
 */

using System;

/// <summary>
/// 广告服务统一接口。平台适配器实现本接口，把平台回调翻译成 AdResult；
/// 禁止向上暴露平台类型/字段名（分层纪律见 services_design §2）。
/// 未实现的能力统一回 MiniGameServiceError.Unsupported，caps 如实声明。
/// </summary>
public interface IAdService
{
    /// <summary>平台标识（"taptap"/"wechat"/"douyin"/"4399"/"mock"），只进 caps 与日志，Lua 不按它分支</summary>
    string Platform { get; }

    /// <summary>能力声明，路由器据此生成 MG_CAPS 并做前置拦截</summary>
    AdCaps Caps { get; }

    /// <summary>激励视频：创建+加载（幂等；4399 全局单例在适配器内复用）。结果 ready 写 MG_AD_REWARD_READY</summary>
    void RewardPrepare(string unitId, Action<AdResult> onDone);

    /// <summary>激励视频：展示。ended==true 才发奖（D6：TapTap/微信/抖音 isEnded，4399 onComplete）</summary>
    void RewardShow(string unitId, string sceneTag, Action<AdResult> onDone);

    /// <summary>Banner：创建，style 为屏幕坐标（Lua 传入），adId 由适配器分配</summary>
    void BannerCreate(string unitId, float left, float top, float width, float height, Action<AdResult> onDone);

    void BannerShow(string adId, Action<AdResult> onDone);

    void BannerHide(string adId, Action<AdResult> onDone);

    void BannerDestroy(string adId, Action<AdResult> onDone);

    /// <summary>插屏：一次性展示，closed 表示已关闭</summary>
    void InterstitialShow(string unitId, Action<AdResult> onDone);

    /// <summary>帧驱动（WebGL 无线程）：jslib 队列轮询 / mock 延迟队列用；无轮询需求的适配器空实现</summary>
    void Tick();

    /// <summary>释放广告实例与回调，SDKManager.Shutdown 时经路由器调用</summary>
    void Shutdown();
}

/// <summary>
/// 广告能力声明（MG_CAPS 的 ad 段）。Lua 按 caps 决定入口显隐与降级提示，绝不按平台名分支。
/// </summary>
public class AdCaps
{
    public bool reward;
    public bool banner;
    public bool interstitial;

    /// <summary>激励视频是否全局单例（4399=true：适配器内只创建一次并复用，PREPARE 幂等）</summary>
    public bool rewardSingleton;

    /// <summary>可选：能力未开通原因（如微信广告主 UV≤1000），UI 可提示「广告未开通」</summary>
    public string pendingReason;
}

/// <summary>
/// 归一化广告结果。适配器只填与本次 action 相关的字段，路由器按 action 序列化进 payload.data。
/// platformCode/platformMsg 保留平台原始错误供诊断（凭据类字段禁止填入）。
/// </summary>
public class AdResult
{
    public int errCode;
    public string platformCode;
    public string platformMsg;

    public bool ended;      // rewardShow：是否看完（发奖依据）
    public bool ready;      // rewardPrepare：是否加载就绪
    public bool ok;         // bannerShow/Hide/Destroy：操作成功
    public bool closed;     // interstitialShow：已关闭
    public string adId;     // bannerCreate：分配的广告实例 id
    public string unitId;
    public string sceneTag;

    public static AdResult Ok()
    {
        return new AdResult { errCode = MiniGameServiceError.Ok };
    }

    public static AdResult Error(int errCode, string platformCode = null, string platformMsg = null)
    {
        return new AdResult { errCode = errCode, platformCode = platformCode, platformMsg = platformMsg };
    }
}

/// <summary>
/// 统一错误码（services_design §3.4）。路由器不认平台码，平台原始码→统一码的映射在各适配器内。
/// </summary>
public static class MiniGameServiceError
{
    public const int Ok = 0;
    public const int Unsupported = 1;   // caps 为 false/none 仍调用（含预留命令 MG_CLOUD_*/MG_RANK_*/MG_ACHV_*）
    public const int NotLogin = 2;      // 未登录/会话失效（预留；广告不强制登录，S1 不做登录前置拦截）
    public const int Network = 3;
    public const int Cancel = 4;        // 用户取消（广告中途关闭，ended=false）
    public const int NoFill = 5;        // 广告无库存
    public const int Limit = 6;         // 频率超限（预留：容量/个数超限）
    public const int Config = 7;        // 广告位 id 未配置或后台未审核
    public const int Server = 8;        // 服务端错误（预留：T5 发奖风控）
    public const int Unknown = 9;
}