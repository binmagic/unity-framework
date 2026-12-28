-- 小游戏统一服务层广告配置表（services_design §6 / S2）
-- 平台 × 广告类型 × unitId × 开关；业务禁止硬编码广告位 id，一律经 MiniGameManager 读本表。
-- platform 取值与 MG_CAPS.platform 一致（mock=Editor 开发环境）；ad_type 与 caps.ad 键一致。
-- 正式平台 unit_id 待后台申请（taptap IAA / 微信 UV>1000 开通 / 抖音广告位 / 4399 adPosition），
-- 申请下来后填 unit_id 并把 enabled 置 1；enabled=0 或 unit_id 为空 → IsAdEnabled=false，UI 降级。
local et = {}
local data_table =
 {
 ["index"] = {
["id"] = {1,"number"},
["platform"] = {2,"string"},
["ad_type"] = {3,"string"},
["unit_id"] = {4,"string"},
["enabled"] = {5,"number"},
["desc"] = {6,"string"},
},
["data"] = {
	[1]={1,"mock","reward","mock_reward_001",1,"Editor Mock 激励视频"},
	[2]={2,"mock","banner","mock_banner_001",1,"Editor Mock Banner"},
	[3]={3,"mock","interstitial","mock_interstitial_001",1,"Editor Mock 插屏"},
	[4]={4,"taptap","reward","",0,"激励视频：待 IAA 后台申请广告位"},
	[5]={5,"taptap","banner","",0,"Banner：待 IAA 后台申请广告位（PC 端 caps 关闭）"},
	[6]={6,"taptap","interstitial","",0,"插屏：待 IAA 后台申请广告位（PC 端 caps 关闭）"},
	[7]={7,"wechat","reward","",0,"激励视频：待广告主开通（UV>1000）并申请广告位"},
	[8]={8,"wechat","banner","",0,"Banner：待广告主开通并申请广告位"},
	[9]={9,"wechat","interstitial","",0,"插屏：待广告主开通并申请广告位"},
	[10]={10,"douyin","reward","",0,"激励视频：待广告位申请（TTSDK 装包后核实）"},
	[11]={11,"douyin","banner","",0,"Banner：待广告位申请"},
	[12]={12,"douyin","interstitial","",0,"插屏：待广告位申请"},
	[13]={13,"4399","reward","",0,"激励视频：仅架构预留（D11 口径不实接），adPosition 待申请"},
},

}
return data_table