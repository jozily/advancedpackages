-- BP竞技：完全独立注册的游戏模式（不是血战 3v3 的开关）
-- 房间设置独立：基础三项（出牌时长走建房全局项、选将时长、手气卡）
--                + 对局三项（统帅模式、选择队伍、票选主帅）
-- 规则沿用血战：胜负/换将/计分/牌堆/阵营判定；座次从几种对阵安排随机选一种后固定
-- 选将改为公共池 Ban/Pick + 主帅按座次分配首发
--
-- 依赖（放在 packages/advancedpackages/ 下）：
--   ol_bp_core.lua                纯规则算法
--   ol__bp_minigame.lua          Ban/Pick miniGame 协议
--   ol__bp_assign_minigame.lua   主帅分配 miniGame 协议
--   ol__bp_rule.lua              模式专用规则技能（注册名为 #ol__bp_rule&）
--   qml/ol__bp_pick.qml
--   qml/ol__bp_assign.qml
-- 血战本体只读引用，不修改：packages/bloodybattle/pkg/gamemodes/hx__3v3_mode.lua

local BP = require "packages.advancedpackages.ol_bp_core"
local BloodMode = require "packages.bloodybattle.pkg.gamemodes.hx__3v3_mode"

-- 确保规则技能已注册（mode.rule 按名引用）
require "packages.advancedpackages.ol__bp_rule"

-- 房间设置直读（settings 可能在 _mode/_game/顶层任一处，与血战 rawSetting 同源）
local function bpSetting(room, key)
  local t = type(room) == "table" and room.settings or nil
  if type(t) ~= "table" then return nil end
  if type(t._mode) == "table" and t._mode[key] ~= nil then return t._mode[key] end
  if type(t._game) == "table" and t._game[key] ~= nil then return t._game[key] end
  return t[key]
end

-- ComboRow 存翻译 key；映射到算法数值
local POOL_KEYS = { bp_pool_30 = 30, bp_pool_36 = 36, bp_pool_40 = 40 }
-- 禁将档位直接按数字下拉：每方额外禁 0/1/2/3/4 个
local BAN_KEYS = { bp_ban_n_0 = 0, bp_ban_n_1 = 1, bp_ban_n_2 = 2, bp_ban_n_3 = 3, bp_ban_n_4 = 4 }

local bp_getLogic = function()
  -- 继承血战逻辑类：assignRoles（含选择队伍/统帅模式/票选主帅）、
  -- broadcastGeneral、attachSkillToPlayers 等直接复用；只覆写需要的部分。
  local logic = BloodMode.logic():subclass("bp__competition_logic")

  local function isCool(p) return p.role:startsWith("cool") end
  local function sideOf(players, cool)
    local out = {}
    for _, p in ipairs(players) do
      if isCool(p) == cool then table.insert(out, p) end
    end
    return out
  end

  -- 覆写座次：主帅位置从几种对阵座次安排里随机选一种，选定后本局固定。
  -- 票选开时血战 assignRoles 已把当选者换成主帅并调整 players 顺序，
  -- 这里的 p 即是该主帅所在位置；没开票选时先 shuffle 再按角色表分座，
  -- 被分到 marshal 角色的玩家即为主帅。
  function logic:adjustSeats()
    local room = self.room
    local n = #room.players
    local p = 1
    local role = (room:getSettings("3v3competition") or n == 8) and "cool_marshal" or "warm_marshal"
    for i = 1, n do
      if room.players[i].role == role then
        p = i
        break
      end
    end

    -- 4 人局（2v2，真 4 人）：血战原生只给 6/8 人座次表，这里单独给 4 人安排
    if n == 4 then
      local marshal = room.players[p]
      local otherMarshal = role == "warm_marshal" and "cool_marshal" or "warm_marshal"
      local other = table.filter(room.players, function(pr) return pr.role == otherMarshal end)[1] or room.players[1]
      local vanguards = table.filter(room.players, function(pr) return pr.role:endsWith("vanguard") end)
      room:shuffleTable(vanguards)
      local v1, v2 = vanguards[1], vanguards[2]
      local circles = {
        { marshal, v1, other, v2 },
        { marshal, other, v1, v2 },
        { marshal, v1, v2, other },
        { marshal, v2, other, v1 },
      }
      local player_circle = room:tableRandomPick(circles)
      local circleData = {}
      for _, t in ipairs(player_circle) do
        table.insert(circleData, t.role:startsWith("cool") and "1" or "2")
      end
      room:setBanner("hx_bloodybattle_circleData", table.concat(circleData))
      room:arrangeSeats(player_circle)
      return
    end

    -- 6/8 人：沿用血战的几种对阵座次，改成总是随机选一种（不再依赖随机座位开关）
    local cools = table.filter(room.players, function(pr) return pr.role:startsWith("cool") and pr.role ~= role end)
    local warms = table.filter(room.players, function(pr) return pr.role:startsWith("warm") and pr.role ~= role end)
    room:shuffleTable(cools)
    room:shuffleTable(warms)
    local player_circles = { -- 主反+ 反忠忠反/反忠反忠/忠忠反反/忠反反忠
      { room.players[p], cools[1], cools[2], warms[1], warms[2], cools[3] },
      { room.players[p], cools[1], cools[2], warms[1], cools[3], warms[2] },
      { room.players[p], cools[1], warms[1], warms[2], cools[2], cools[3] },
      { room.players[p], cools[1], warms[1], cools[2], cools[3], warms[2] },
    }
    if n == 8 then -- 冷暖位置互换的几套安排
      player_circles = {
        { room.players[p], warms[1], warms[2], cools[1], cools[2], warms[3] },
        { room.players[p], warms[1], warms[2], cools[1], warms[3], cools[2] },
        { room.players[p], warms[1], cools[1], warms[2], cools[2], warms[3] },
        { room.players[p], warms[1], cools[1], warms[2], warms[3], cools[2] },
      }
      for i = 1, #player_circles do
        if i == 1 or i == 4 then
          table.insert(player_circles[i], warms[4])
          table.insert(player_circles[i], cools[3])
        else
          table.insert(player_circles[i], cools[3])
          table.insert(player_circles[i], warms[4])
        end
      end
      table.insert(player_circles, { room.players[p], warms[1], warms[2], cools[1], warms[3], cools[2], warms[4], cools[3] })
    end
    local player_circle = room:tableRandomPick(player_circles)
    local circleData = {}
    for _, t in ipairs(player_circle) do
      table.insert(circleData, t.role:startsWith("cool") and "1" or "2")
    end
    room:setBanner("hx_bloodybattle_circleData", table.concat(circleData))
    room:arrangeSeats(player_circle)
  end

  -- 覆写选将：公共池 → Ban → 蛇形 Pick → 暗扣首发 → 主帅按座次分配 → 写入双方备选池
  function logic:chooseGenerals()
    local room = self.room

    -- 血战同款「真操作时长 / 真选将时长」：高于官方默认值才生效，最多半小时。
    -- 搬运自 bloodbattle/hx__3v3_mode.lua，让 BP 房间可单独调大时长。
    local moreTimeout = room:getSettings("MoreTimeout")
    local moreGeneralTimeout = room:getSettings("MoreGeneralTimeout")
    if type(moreTimeout) == "number" and moreTimeout > room.timeout then
      room.timeout = math.min(moreTimeout, 1800)
    end
    if type(moreGeneralTimeout) == "number" then
      local cur = tonumber(room:getSettings("generalTimeout")) or room.timeout
      if moreGeneralTimeout > cur then
        room.settings._game.generalTimeout = math.min(moreGeneralTimeout, 1800)
      end
    end

    local n = #room.players
    local cfg = BP.getConfig(n)
    if fk and fk.qInfo then
      fk.qInfo("[BP-diag] chooseGenerals n=" .. tostring(n) .. " cfg=" .. tostring(cfg and cfg.name or "NIL"))
    end
    if not cfg then
      -- 人数与 2v2/3v3/4v4 不符时不再直接平局解散，降级到最接近的受支持配置，
      -- 让对局能继续（座次/分队按实际人数裁剪），避免因建房人数误设导致开局即结束。
      local fallback = n <= 4 and 4 or (n <= 6 and 6 or 8)
      cfg = BP.getConfig(fallback)
      n = fallback
      if fk and fk.qInfo then fk.qInfo("[BP-diag] cfg fallback -> " .. tostring(fallback)) end
    end

    -- 房间设置：公共池大小和禁将强度（仅允许调大 / 每方各多禁）
    local chosenPool = POOL_KEYS[bpSetting(room, "bpPoolSize")]
    local poolSize = BP.poolSizeFor(n, chosenPool)
    local banExtra = BAN_KEYS[bpSetting(room, "bpBanLevel")] or 0
    if fk and fk.qInfo then
      fk.qInfo("[BP-diag] settings poolSize=" .. tostring(poolSize) .. " banExtra=" .. tostring(banExtra))
    end

    -- 1) 抽公共池
    -- room.general_pile 由引擎 Room:makeGeneralPile 构造，元素已是武将名字字符串。
    -- 不能再套 Util.NameMapper（实现为 return e.name），否则字符串取 .name 得到 nil，
    -- table.map 产出全 nil 数组，#available 为 0，整个公共池为空。
    local available = room.general_pile
    local pool = BP.drawPool(available, poolSize, function(m) return room:random(m) end)
    if fk and fk.qInfo then
      fk.qInfo("[BP-diag] available=" .. tostring(#available) .. " first=" .. tostring(available[1]) .. " pool=" .. tostring(#pool) .. " need=" .. tostring(poolSize))
    end
    -- 将池不足（如全局禁将禁掉过多）时不再直接平局解散，用现有将池继续；
    -- 后续 ban/pick 步骤自带空池保护，不会越界。
    -- 保留提示，但不阻断对局。
    if #pool < poolSize then
      room:sendLog { type = "#NoGeneralDraw", toast = true }
    end
    if #pool == 0 then
      -- 极端情况：将池真的为空，才以全量武将兜底重建一次
      -- Fk.generals 是 name -> general 字典，table.map 走 ipairs 会得到空数组，
      -- 必须用 pairs 逐个收集名字。
      local all = {}
      for name, _ in pairs(Fk.generals) do
        table.insert(all, name)
      end
      pool = BP.drawPool(all, poolSize, function(m) return room:random(m) end)
      if fk and fk.qInfo then fk.qInfo("[BP-diag] pool rebuilt -> " .. tostring(#pool)) end
    end

    -- 2) 每局随机决定先后手：先手方先 Pick，后手方先 Ban
    local firstSide = room:random(2) == 1 and "warm" or "cool"
    local secondSide = BP.other(firstSide)
    local banSteps = BP.banStepsEx(n, secondSide, banExtra)
    local pickSteps = BP.pickSteps(n, firstSide)
    -- 逐玩家轮流：把阵营序列分配给具体玩家（按座次轮转），每步精确到一个 pid。
    local banTurns = BP.playerTurns(banSteps, room.players, firstSide)
    local pickTurns = BP.playerTurns(pickSteps, room.players, firstSide)
    local turns = {}
    for _, t in ipairs(banTurns) do t.phase = "ban"; table.insert(turns, t) end
    for _, t in ipairs(pickTurns) do t.phase = "pick"; table.insert(turns, t) end

    -- 3) 共享 state 存入 tag
    local state = {
      phase = "ban",
      pool = pool,
      -- displayPool 是完整武将池快照（ban/pick 都不删它），供客户端显示
      -- 被禁/已选武将并叠加「已禁用」字样；pool 仍是可选池，逻辑不变。
      displayPool = table.simpleClone(pool),
      banSteps = banSteps,
      pickSteps = pickSteps,
      turns = turns,
      step = 1,
      -- 初始 turnId 指向第一位操作玩家，否则客户端 loadData 时 myTurn=false 第一步选不了
      turnId = turns[1] and turns[1].pid or -1,
      turnSide = turns[1] and turns[1].side or "",
      turnSeat = turns[1] and turns[1].seat or 0,
      turnPhase = turns[1] and turns[1].phase or "ban",
      totalBan = #banSteps,
      timeout = math.max(10, math.min(tonumber(room:getSettings("generalTimeout")) or tonumber(room.timeout) or 20, 60)),
      banned = {},
      picked = { warm = {}, cool = {} },
      firstSide = firstSide,
      secondSide = secondSide,
      onstage = cfg.onstage,
      configName = cfg.name,
      poolSize = poolSize,
      banExtra = banExtra,
      pickNum = cfg.pick,
      message = "",
      messageTo = 0,
      players = table.map(room.players, function(pp)
        return {
          id = pp.id,
          role = pp.role,
          screenName = pp._splayer and pp._splayer:getScreenName() or tostring(pp.id),
        }
      end),
    }
    -- 开头「无人操控」的座位（纯 AI / 掉线）服务端先替它们随机禁/选掉，
    -- 保证 miniGame 交到客户端的第一步一定是玩家或其操控的电脑席位。
    -- 注意：真人操控的电脑席位 id 虽为负，但控制器在线，绝不能跳过——
    -- 否则玩家一控多时轮到自己操控的席位会被自动禁掉，且禁将页面全灰。
    -- needsAutoPlay 的回调收到的是玩家对象，不是 pid；这里不能再调 getPlayerById，
    -- 否则 assert(type(id) == "number") 会让 BP 选将阶段直接异常结束。
    local function isOnline(player)
      return player ~= nil and player.serverplayer ~= nil
        and player.serverplayer:getState() == fk.Player_Online
    end
    local guard = 0
    while turns[state.step] do
      local t = turns[state.step]
      local seat = t.pid and room:getPlayerById(t.pid)
      if not BP.needsAutoPlay(seat, isOnline) then break end
      guard = guard + 1
      if guard > #turns + 1 then break end
      if #state.pool > 0 then
        local g = table.remove(state.pool, room:random(#state.pool))
        if t.phase == "ban" then
          table.insert(state.banned, g)
        else
          table.insert(state.picked[t.side], g)
        end
      end
      state.step = state.step + 1
    end
    -- 跳过 AI 后同步当前步字段，客户端 loadData 读的就是 state 里的值
    local nowTurn = turns[state.step]
    state.turnId = nowTurn and nowTurn.pid or -1
    state.turnSide = nowTurn and nowTurn.side or ""
    state.turnSeat = nowTurn and nowTurn.seat or 0
    state.turnPhase = nowTurn and nowTurn.phase or "ban"
    room:setTag("ol_bp_state", state)

    -- 4) Ban/Pick miniGame
    -- 初始 turnId：直接用当前步的真实 pid（已跳过 AI，必为真人），
    -- 客户端 loadData 据此判断"轮到我"。
    local firstTurnId = state.turnId
    local dataTable = {}
    for _, pp in ipairs(room.players) do
      -- selfId 由服务端下发（客户端 Self.id 在弹窗上下文不可靠）
      -- controlledIds：该真人操控的所有席位（一控多时 turnId 可能是被操控的电脑席位）
      -- 同 broadcast：QML 不能对 Lua 数组取方法，另发 isMyTurn 标量
      dataTable[pp.id] = {
        state = state, mode = "bp", turnId = firstTurnId, selfId = pp.id,
        controlledIds = BP.controlledIds(room.players, pp),
        isMyTurn = BP.controlsPlayer(room.players, pp, firstTurnId),
      }
    end
    room:askToMiniGame(room.players, {
      skill_name = "ol_bp_select",
      game_type = "ol__bp_pick",
      data_table = dataTable,
      -- 整体兜底超时给足（每步客户端独立倒计时，正常不会整体超时）
      timeout = (#turns * state.timeout) + 60,
    })

    -- 5) miniGame 返回后读取最新 state。逐步推进已由 miniGame 内部完成：
    --    每步由轮到的玩家确认/单步超时各走一步，不再在此一次性补齐全部。
    --    仅当还剩步骤（极端：全员掉线导致整体超时）才随机补齐，保证流程收尾。
    state = room:getTag("ol_bp_state") or state
    while state.turns and state.step <= #state.turns do
      if #state.pool == 0 then break end
      local turn = state.turns[state.step]
      local g = table.remove(state.pool, room:random(#state.pool))
      if turn.phase == "ban" then
        table.insert(state.banned, g)
      else
        table.insert(state.picked[turn.side], g)
      end
      state.step = state.step + 1
    end

    -- 6) 主帅按座次分配首发（串行：先 cool 后 warm）
    local generalsData = {}
    local function markData(g, team, pid, ontype, intype, order, seat)
      generalsData[g] = generalsData[g] or {}
      generalsData[g].team = team
      if pid then generalsData[g].pid = pid end
      if ontype then generalsData[g].ontype = ontype end
      if intype then generalsData[g].intype = intype end
      if order then generalsData[g].order = order end
      if seat then generalsData[g].seat = seat end
    end

    local coolPlayers = sideOf(room.players, true)
    local warmPlayers = sideOf(room.players, false)
    local coolPool, warmPool = {}, {}
    local starters = { cool = {}, warm = {} }

    local function assignSide(players, side, poolOut)
      local picked = table.simpleClone(state.picked[side])
      local marshal = table.filter(players, function(pp) return pp.role == side .. "_marshal" end)[1]
      if not marshal then
        for i, g in ipairs(picked) do
          if i <= state.onstage then
            starters[side][players[i].id] = g
          else
            table.insert(poolOut, g)
          end
        end
        return
      end
      local ordered = table.simpleClone(players)
      table.sort(ordered, function(a, b) return a.seat < b.seat end)
      local seats = table.map(ordered, function(pp)
        return {
          id = pp.id,
          seat = pp.seat,
          screenName = pp._splayer and pp._splayer:getScreenName() or tostring(pp.id),
          general = "",
        }
      end)
      room:setTag("ol_bp_assign_state", {
        marshalId = marshal.id,
        pool = picked,
        seats = seats,
        nextIndex = 1,
        onstage = state.onstage,
      })
      room:askToMiniGame({ marshal }, {
        skill_name = "ol_bp_assign",
        game_type = "ol__bp_assign",
        data_table = { [marshal.id] = { state = room:getTag("ol_bp_assign_state") } },
        timeout = room:getSettings("generalTimeout") or room.timeout,
      })
      local as = room:getTag("ol_bp_assign_state")
      for _, sd in ipairs(as.seats) do
        if sd.general and sd.general ~= "" then
          starters[side][sd.id] = sd.general
        end
      end
      for _, g in ipairs(as.pool) do
        table.insert(poolOut, g)
      end
    end

    assignSide(coolPlayers, "cool", coolPool)
    assignSide(warmPlayers, "warm", warmPool)

    for _, side in ipairs({ "cool", "warm" }) do
      for pid, g in pairs(starters[side]) do
        local owner = room:getPlayerById(pid)
        markData(g, side, pid, 1, 1, 1, owner.seat)
        room:prepareGeneral(owner, g)
      end
    end
    for _, g in ipairs(coolPool) do markData(g, "cool", nil, 2, 2) end
    for _, g in ipairs(warmPool) do markData(g, "warm", nil, 2, 2) end

    -- 备选池写 private banner（胜负判定读这里；新模式无比赛规则开关）
    local coolIds = table.map(coolPlayers, function(pp) return pp.id end)
    local warmIds = table.map(warmPlayers, function(pp) return pp.id end)
    room:setBanner("@[private]&hx__cool_generals", { value = coolPool, players = coolIds })
    room:setBanner("@[private]&hx__warm_generals", { value = warmPool, players = warmIds })

    -- 7) 选势力（沿用血战明将逻辑）
    room:askToChooseKingdom(room.players)
    for _, pp in ipairs(room.players) do
      room:broadcastProperty(pp, "general")
      room:broadcastProperty(pp, "deputyGeneral")
    end
    room:setBanner("hx_bloodybattle_generalsData", generalsData)
  end

  return logic
end

-- 模式注册：胜负/牌堆/阵营/投降沿用血战
local bp_mode = fk.CreateGameMode {
  name = "bp__competition_mode",
  playerNums = { 4, 6, 8 },
  logic = bp_getLogic,
  rule = "#ol__bp_rule&",
  feasible = function(self, settings)
    local n = settings.playerNum
    return n == 4 or n == 6 or n == 8
  end,
  surrender_func = BloodMode.surrenderFunc,
  friend_enemy_judge = BloodMode.friendEnemyJudge,
  winner_getter = BloodMode.getWinner,
  -- BP竞技使用全部启用牌堆，不继承血战的 3v3competition 过滤。
  -- 血战 buildDrawPile 在 3v3competition=true 且未启用血战专用牌包时会把牌堆清空；
  -- 本模式面板没有该开关，房间若残留该设置即导致开局无牌可摸。
  build_draw_pile = function(self)
    local pile, void = GameMode.buildDrawPile(self)
    local cnt = (type(pile) == "table") and #pile or 0
    if fk and fk.qInfo then fk.qInfo("[BP-diag] buildDrawPile -> " .. tostring(cnt) .. " cards") end
    -- 兜底：基类返回空牌堆时，直接取全部非衍生牌，确保有牌可摸
    if cnt == 0 then
      pile, void = {}, {}
      for _, id in ipairs(Fk:getAllCardIds()) do
        if Fk:getCardById(id).is_derived then
          table.insert(void, id)
        else
          table.insert(pile, id)
        end
      end
      if fk and fk.qInfo then fk.qInfo("[BP-diag] buildDrawPile rebuilt -> " .. tostring(#pile)) end
    end
    return pile, void
  end,
  get_adjusted = BloodMode.getAdjustedProperty,
}

local W = require "ui_emu.preferences"
bp_mode.ui_settings = {
  W.PreferenceGroup {
    title = "bp_competition_base",
    -- 手气卡次数（luckTime）仍由官方建房面板 Properties 组统一管理，不重复定义。
    -- 真操作/真选将时长：搬运自血战，高于官方默认值才生效，最多半小时。
    -- key 与标题沿用血战包已注册项，不重复定义翻译，避免全局覆盖。
    W.SpinRow {
      _settingsKey = "MoreTimeout",
      title = "hx_settings_more_timeout_title",
      from = 0,
      to = 1800,
    },
    W.SpinRow {
      _settingsKey = "MoreGeneralTimeout",
      title = "hx_settings_more_general_timeout_title",
      from = 0,
      to = 1800,
    },
    -- 公共池大小：仅允许调大（选 30/36/40，低于该人数默认值时仍用默认值）
    W.ComboRow {
      _settingsKey = "bpPoolSize",
      title = "bp_settings_pool_size",
      model = {
        "bp_pool_default",
        "bp_pool_30",
        "bp_pool_36",
        "bp_pool_40",
      },
      value = function(settings)
        local game = settings and settings._game or {}
        local modeCfg = settings and settings._mode or {}
        local v = modeCfg.bpPoolSize
        if v == nil then v = game.bpPoolSize end
        if v == "bp_pool_30" or v == "bp_pool_36" or v == "bp_pool_40" then return v end
        return "bp_pool_default"
      end,
    },
    -- 禁将数量：直接数字下拉，每方额外禁 0/1/2/3/4 个
    W.ComboRow {
      _settingsKey = "bpBanLevel",
      title = "bp_settings_ban_level",
      model = {
        "bp_ban_n_0",
        "bp_ban_n_1",
        "bp_ban_n_2",
        "bp_ban_n_3",
        "bp_ban_n_4",
      },
      value = function(settings)
        local game = settings and settings._game or {}
        local modeCfg = settings and settings._mode or {}
        local v = modeCfg.bpBanLevel
        if v == nil then v = game.bpBanLevel end
        -- 兼容旧档位键
        if v == "bp_ban_plus2" then return "bp_ban_n_2" end
        if v == "bp_ban_plus4" then return "bp_ban_n_4" end
        if v == "bp_ban_n_0" or v == "bp_ban_n_1" or v == "bp_ban_n_2"
           or v == "bp_ban_n_3" or v == "bp_ban_n_4" then return v end
        return "bp_ban_n_0"
      end,
    },
  },
  W.PreferenceGroup {
    title = "bp_competition_match",
    W.SwitchRow {
      _settingsKey = "changeto1v1",
      title = "hx_settings_change_to_1v1_title",
    },
    W.SwitchRow {
      _settingsKey = "3v3choosebuddy",
      title = "hx_settings_3v3_choose_buddy_title",
    },
    W.SwitchRow {
      _settingsKey = "3v3lordchange",
      title = "hx_settings_3v3_lord_change_title",
    },
  },
}

Fk:loadTranslationTable {
  ["bp__competition_mode"] = "BP竞技",
  [":bp__competition_mode"] = "公共池禁用与选将模式：全员共享将池，先后手随机，后手先禁、先手先选，主帅按座次分配首发。2v2/3v3/4v4。",
  ["bp_competition_base"] = "基础设置（出牌时长在建房面板调整）",
  ["bp_competition_match"] = "对局设置（沿用血战）",
  ["bp_settings_pool_size"] = "公共池大小（仅可调大）",
  ["bp_pool_default"] = "按人数默认",
  ["bp_pool_30"] = "30 张",
  ["bp_pool_36"] = "36 张",
  ["bp_pool_40"] = "40 张",
  ["bp_settings_ban_level"] = "额外禁将（每方）",
  ["bp_ban_n_0"] = "0",
  ["bp_ban_n_1"] = "1",
  ["bp_ban_n_2"] = "2",
  ["bp_ban_n_3"] = "3",
  ["bp_ban_n_4"] = "4",
  ["bp_ban_normal"] = "正常",
  ["bp_ban_plus2"] = "双方各多禁 2 个",
  ["bp_ban_plus4"] = "双方各多禁 4 个",
  -- 统帅模式/选择队伍/票选主帅 三项的标题与帮助沿用血战包内已注册的翻译，
  -- 不在本模式重复定义，以免全局覆盖血战面板的措辞。
  ["ol_bp_select"] = "公共池禁用与选将",
  ["ol__bp_pick"] = "公共池禁用与选将",
  ["ol_bp_ban_turn"] = "%1 禁用武将",
  ["ol_bp_pick_turn"] = "%1 选择武将",
  ["ol_bp_done"] = "选将完成",
  ["ol_bp_banned"] = "已禁用",
  ["ol_bp_picked"] = "已选",
  ["ol_bp_warm_picked"] = "暖方已选",
  ["ol_bp_cool_picked"] = "冷方已选",
  ["cool_side"] = "冷色方",
  ["warm_side"] = "暖色方",
  ["ol_bp_assign_tip"] = "请按己方座次顺序，为每名队员依次选择首发武将",
  ["ol_bp_assign_wait"] = "待分配",
}

return bp_mode
