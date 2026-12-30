--[[
-- [INPUT]: 依赖 PangMenProfile 的设置/存档/统计接口、PangMenConfig 的职业/境界名称与存档数据
-- [OUTPUT]: 设置界面只读快照：首页摘要/统计、声音/体验状态、协议正文、反馈文本、GM 调试信息、导入导出提示
-- [POS]: P4 设置窗口模型层，对应 H5 ui/settingsPanel.js 与 ui/lobby.js openSettings/settingsPage 的派生逻辑
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenSettingsModel = {}

local PAGE_ORDER = { 'sound', 'feel', 'save', 'about' }
local PAGES = {
    sound = '声音',
    feel = '体验',
    save = '存档',
    about = '关于',
}

local LEGAL_DOCS = {
    terms = {
        title = '用户协议',
        updated = '2026-12-16',
        paragraphs = {
            '《旁门仙路》目前是本地运行的单机原型：所有对局与结算都在你自己的设备上完成，没有账号体系，也没有联网对战与充值。',
            '存档保存在本机存储中。清除应用数据、卸载重装或更换设备都会读不到原存档；设置里可以用「导出 / 导入」自行迁移。',
            'GM、关卡编辑等调试入口只在开发环境下出现，正式环境不会显示，也不接受来自客户端的修改请求。',
            '游戏内的美术、文字与数值仍在校对中，版本更新可能调整规则；因调试导致的存档异常，可「重置存档」重新开始。',
        },
    },
    privacy = {
        title = '隐私政策',
        updated = '2026-12-16',
        paragraphs = {
            '本作不收集手机号、身份证、位置、通讯录、相册等个人信息，也不接入第三方统计、广告或推送 SDK。',
            '唯一写入本机的内容是游戏存档（灵石、道行、职业境界、图鉴、挂机进度与设置项），只保存在本机，不会上传。',
            '导出存档会把 JSON 内容复制到系统剪贴板，由你自己保管；导入时只读取你主动粘贴的内容。',
            '当前原型不发起网络请求；后续若接入小游戏平台，将在调用相关接口前取得授权，并在本页同步更新说明。',
        },
    },
    rating = {
        title = '适龄提示',
        updated = '2026-12-16',
        paragraphs = {
            '适龄建议：12 岁以上。',
            '题材为东方民俗志怪，含暗色调场景、诡异音效与「失守」等紧张情节，但没有血腥、恐怖特写与性相关内容。',
            '玩法为多房间塔防与随机幻境，无抽卡、无付费点、无社交聊天功能。',
            '未成年玩家建议在监护人知情的情况下游玩；单局时长约 5~10 分钟，幻境内有暂停与退出。',
        },
    },
}

local function toNumber(v)
    if type(v) == 'number' then return v end
    if type(v) == 'string' then
        local s = v:match('^%s*(.-)%s*$')
        if s == '' then return 0 end
        return tonumber(s)
    end
    return nil
end

local function bool(v)
    return v == true
end

local function pct(v)
    local n = toNumber(v) or 0
    return math.floor(n * 100 + 0.5) .. '%'
end

local function rawNum(v)
    if type(v) ~= 'number' then return tostring(v) end
    if v == math.floor(v) then return string.format('%.0f', v) end
    return tostring(v)
end

local function statsOf(profile)
    local data = profile and profile.data or nil
    local stats = data and data.stats or nil
    return stats or {}
end

function PangMenSettingsModel.pages()
    local out = {}
    for _, key in ipairs(PAGE_ORDER) do
        out[#out + 1] = { key = key, title = PAGES[key] }
    end
    return out
end

function PangMenSettingsModel.pageTitle(key)
    return PAGES[key] or ''
end

function PangMenSettingsModel.switchText(on)
    return on and '已开启' or '已关闭'
end

function PangMenSettingsModel.qualityText(quality)
    return quality == 'low' and '流畅' or '精细'
end

function PangMenSettingsModel.qualityLabel(quality, key)
    local text = key == 'low' and '流畅' or '精细'
    if (quality == 'low' and key == 'low') or (quality ~= 'low' and key == 'high') then
        -- U+2713 不在 NotoSansSC 字库里会渲染成方块，用字库内的 √
        return '√ ' .. text
    end
    return text
end

function PangMenSettingsModel.sound(profile)
    local s = profile:settings() or {}
    return {
        musicOn = bool(s.musicOn),
        sfxOn = bool(s.sfxOn),
        musicVolume = toNumber(s.musicVolume) or 0,
        sfxVolume = toNumber(s.sfxVolume) or 0,
        musicPct = pct(s.musicVolume),
        sfxPct = pct(s.sfxVolume),
        musicSwitchText = PangMenSettingsModel.switchText(bool(s.musicOn)),
        sfxSwitchText = PangMenSettingsModel.switchText(bool(s.sfxOn)),
    }
end

function PangMenSettingsModel.feel(profile)
    local s = profile:settings() or {}
    local quality = s.quality == 'low' and 'low' or 'high'
    return {
        vibrateOn = bool(s.vibrateOn),
        quality = quality,
        guideOn = profile:guideOn(),
        vibrateSwitchText = PangMenSettingsModel.switchText(bool(s.vibrateOn)),
        guideSwitchText = PangMenSettingsModel.switchText(profile:guideOn()),
        highLabel = PangMenSettingsModel.qualityLabel(quality, 'high'),
        lowLabel = PangMenSettingsModel.qualityLabel(quality, 'low'),
    }
end

function PangMenSettingsModel.home(profile, version)
    local s = profile:settings() or {}
    local sound = (s.musicOn and pct(s.musicVolume) or '关')
        .. ' · 音效 ' .. (s.sfxOn and pct(s.sfxVolume) or '关')
    local feel = PangMenSettingsModel.qualityText(s.quality) .. ' · 震动'
        .. (s.vibrateOn and '开' or '关')
    local stats = statsOf(profile)
    return {
        cards = {
            { key = 'sound', name = '声音', value = '音乐 ' .. sound, summary = '音乐 ' .. sound },
            { key = 'feel', name = '体验', value = feel, summary = feel },
            { key = 'save', name = '存档', value = '导出 / 导入 / 重置', summary = '导出 / 导入 / 重置' },
            { key = 'about', name = '关于', value = 'v' .. tostring(version or ''), summary = 'v' .. tostring(version or '') },
        },
        statsText = '已通关 ' .. rawNum(toNumber(stats.wins) or 0)
            .. ' 场 · 失守 ' .. rawNum(toNumber(stats.losses) or 0) .. ' 场',
        versionText = 'v' .. tostring(version or ''),
    }
end

function PangMenSettingsModel.gmInfo(profile)
    if not profile then return '' end
    local data = profile.data or {}
    local jobId = data.currentJob or ''
    local jobDef = profile.cfg and profile.cfg:job(jobId) or nil
    local jobName = jobDef and jobDef.name or '未选择'
    local realm = toNumber(profile:realmOf(jobId)) or 0
    local realmName = profile:realmName(jobId) or '凡人'
    local ling = toNumber(profile:lingShi()) or 0
    local dao = toNumber(profile:daoXing()) or 0
    return '职业：' .. tostring(jobName) .. ' · 境界：' .. tostring(realmName) .. '（' .. rawNum(realm) .. '）'
        .. '\n灵石：' .. rawNum(ling) .. ' · 道行：' .. rawNum(dao)
end

function PangMenSettingsModel.docTitle(key)
    if key == 'feedback' then return '问题反馈' end
    local doc = LEGAL_DOCS[key]
    return doc and doc.title or ''
end

function PangMenSettingsModel.doc(key, profile, version, envText)
    if key == 'feedback' then
        local stats = statsOf(profile)
        local data = profile and profile.data or {}
        local cfg = profile and profile.cfg or nil
        local lingName = '灵石'
        if cfg and cfg.resourceName then lingName = cfg:resourceName('lingShi') end
        local ling = profile and profile:lingShi() or 0
        local dao = profile and profile:daoXing() or 0
        local job = data.currentJob or '未选'
        local lines = {
            '版本：v' .. tostring(version or ''),
            '环境：' .. tostring(envText or '未知环境'),
            '存档：' .. lingName .. ' ' .. rawNum(toNumber(ling) or 0)
                .. ' · 道行 ' .. rawNum(toNumber(dao) or 0)
                .. ' · 出战 ' .. tostring(job)
                .. ' · 胜 ' .. rawNum(toNumber(stats.wins) or 0)
                .. ' / 负 ' .. rawNum(toNumber(stats.losses) or 0),
        }
        local text = table.concat(lines, '\n')
        return {
            key = 'feedback',
            title = '问题反馈',
            updated = '',
            body = '原型阶段没有在线客服。反馈时把下面这段信息一起贴上，能省一半排查时间：\n\n' .. text,
            copyText = text,
            showCopy = true,
        }
    end
    local doc = LEGAL_DOCS[key]
    if not doc then return nil end
    local lines = { '更新于 ' .. doc.updated }
    for _, para in ipairs(doc.paragraphs) do lines[#lines + 1] = para end
    return {
        key = key,
        title = doc.title,
        updated = doc.updated,
        body = table.concat(lines, '\n\n'),
        copyText = '',
        showCopy = false,
    }
end

function PangMenSettingsModel.exportMessage()
    return '已复制存档到剪贴板，可粘贴到其他设备导入'
end

function PangMenSettingsModel.importEmptyMessage()
    return '请先粘贴存档 JSON 再导入'
end

function PangMenSettingsModel.importConfirmText()
    return '导入会覆盖当前存档（灵石、道行、各职业境界、图鉴、坊市与挂机进度），确定继续吗？'
end

function PangMenSettingsModel.importFailedMessage(reason)
    return '导入失败：' .. tostring(reason or '未知错误')
end

function PangMenSettingsModel.importSuccessMessage(res)
    if not res then return '' end
    local jobName = (res.jobName and res.jobName ~= '') and res.jobName or '未选职业'
    local realmName = (res.realmName and res.realmName ~= '') and res.realmName or '凡人'
    return '存档已导入：' .. jobName .. ' · ' .. realmName
end

function PangMenSettingsModel.importSuccessMessageFor(res, cfg)
    if not res then return '' end
    local jobName, realmName = '未选职业', '凡人'
    if cfg then
        local job = cfg:job(res.job)
        if job and job.name then jobName = job.name end
        local realm = cfg:realm(res.realm)
        if realm and realm.name then realmName = realm.name end
    end
    return PangMenSettingsModel.importSuccessMessage({
        jobName = jobName, realmName = realmName,
    })
end

function PangMenSettingsModel.resetConfirmText()
    return '确定要清空存档（灵石、道行经验、各职业等级、图鉴、坊市次数）吗？清空后会重新播放入门剧情。'
end

function PangMenSettingsModel.copyFeedbackMessage()
    return '已复制，可直接粘贴反馈'
end

function PangMenSettingsModel.copyFailedMessage()
    return '复制失败，请手动选中文本'
end

return PangMenSettingsModel
