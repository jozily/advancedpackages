-- 公共池 BP 的 miniGame 协议（逐玩家轮流版）
-- 服务端按 state.turns[state.step] 指定唯一操作玩家（pid），一次只走一步。
-- 客户端两段式：点卡片本地选中 -> 点"确认"提交 ban/pick -> 服务端校验并推进一步。
-- "取消"只在客户端清空选中，不发请求。每步独立超时：客户端倒计时到 0 发
-- "updatemini,timeout,<pid>"，服务端为该玩家随机选一个并推进一步；绝不一次补齐全部。
-- 广播统一用官方 table 协议 {"state", data} / {"finished"}。

local BP = require "packages.advancedpackages.ol_bp_core"

local function currentTurn(state)
  return state.turns and state.turns[state.step]
end

-- 席位控制器是否在线（官方 2v2.lua m_2v2_bpIsOnline 范式）。
-- 真人操控的电脑席位其 serverplayer 是在线真人 → true（不算 AI，不会被代选）。
local function isOnline(room, pid)
  local p = pid and room:getPlayerById(pid)
  return p ~= nil and p.serverplayer ~= nil and
    p.serverplayer:getState() == fk.Player_Online
end

local function broadcast(room, state)
  local turn = currentTurn(state)
  -- 逐控制器下发：controlledIds 是该真人操控的所有席位，客户端据此判断
  -- 「当前 turnId 是否由我操控」（一控多时 turnId 可能是被操控的电脑席位 id）。
  -- 同一控制器的席位共用一份 data，只通知一次，避免重复刷新。
  -- 关键：Lua 数组传 QML 后 .some/.includes/.length 不可靠，服务端另下发
  -- isMyTurn 标量，QML 只读标量决定按钮/卡片是否可点。
  local seen = {}
  for _, p in ipairs(room.players) do
    local ctrl = p.serverplayer or p
    if not seen[ctrl] then
      seen[ctrl] = true
      local turnId = turn and turn.pid or -1
      local isMyTurn = state.phase ~= "done" and
        BP.controlsPlayer(room.players, p, turnId) and turn.pid == turnId
      -- 禁用/已选集合拼成以逗号分隔的字符串下发：QML 里对 Lua 数组取方法不可靠，
      -- 但字符串 indexOf 稳定，用于在完整池上叠加「已禁用 / 已选」字样。
      local bannedSet = "," .. table.concat(state.banned or {}, ",") .. ","
      local pickedAll = {}
      for _, g in ipairs(state.picked and state.picked.warm or {}) do pickedAll[#pickedAll + 1] = g end
      for _, g in ipairs(state.picked and state.picked.cool or {}) do pickedAll[#pickedAll + 1] = g end
      local pickedSet = "," .. table.concat(pickedAll, ",") .. ","
      local data = { "state", {
        phase = state.phase,
        pool = state.pool,
        displayPool = state.displayPool or state.pool,
        bannedSet = bannedSet,
        pickedSet = pickedSet,
        banSteps = state.banSteps,
        pickSteps = state.pickSteps,
        turns = state.turns,
        step = state.step,
        totalSteps = state.turns and #state.turns or 0,
        totalBan = #state.banSteps,
        banned = state.banned,
        picked = state.picked,
        firstSide = state.firstSide,
        secondSide = state.secondSide,
        onstage = state.onstage,
        poolSize = state.poolSize,
        pickNum = state.pickNum,
        configName = state.configName,
        -- turnId 精确到席位；客户端能否操作读 isMyTurn 标量
        turnId = turnId,
        isMyTurn = isMyTurn,
        turnSide = turn and turn.side or "",
        turnSeat = turn and turn.seat or 0,
        -- 当前步是 ban 还是 pick：直接下发，避免客户端对 Lua 数组取 .length 失效
        turnPhase = turn and turn.phase or "ban",
        message = state.message or "",
        messageTo = state.messageTo or 0,
        timeout = state.timeout or 20,
        players = state.players or {},
        selfId = p.id,
        controlledIds = BP.controlledIds(room.players, p),
      } }
      p:doNotify("UpdateMiniGame", data)
    end
  end
end

local function finish(room, state)
  state.phase = "done"
  room:doBroadcastNotify("UpdateMiniGame", { "finished" })
end

-- 真正把某个将记入当前步并推进 state.step（不广播）。
local function applyGeneral(state, general)
  local turn = currentTurn(state)
  if not turn or type(general) ~= "string" then return false end
  if not table.contains(state.pool, general) then return false end

  table.removeOne(state.pool, general)
  if turn.phase == "ban" then
    table.insert(state.banned, general)
  else
    table.insert(state.picked[turn.side], general)
  end
  state.step = state.step + 1
  state.message = ""
  state.messageTo = 0
  return true
end

-- 推进到底：连续跳过「无人操控」的座位（纯 AI / 掉线），服务端替它们随机选，
-- 直到轮到在线玩家或其操控的电脑席位，或全部结束。
-- 注意：真人操控的电脑席位 id 虽为负，但控制器在线，必须当作真人回合交给玩家操作，
-- 不能因 id < 0 就自动跳过——否则玩家一控多时禁将页面全灰、按确定也无反应。
-- 返回 true 表示广播了 state（轮到玩家），false 表示已结束。
local function advanceAndBroadcast(room, state)
  local guard = 0
  while currentTurn(state) do
    guard = guard + 1
    if guard > #state.turns + 1 then break end  -- 防御：绝不无限循环
    local turn = currentTurn(state)
    local seat = turn.pid and room:getPlayerById(turn.pid)
    if BP.needsAutoPlay(seat, function(p) return isOnline(room, p.id) end) then
      -- 无人操控：随机选一个（有牌才选），立即推进一步，不广播中间态
      if #state.pool > 0 then
        applyGeneral(state, table.remove(state.pool, room:random(#state.pool)))
      else
        state.step = state.step + 1
      end
    else
      -- 在线玩家（或其操控的电脑席位）：广播当前 state，交给该玩家操作
      room:setTag("ol_bp_state", state)
      broadcast(room, state)
      return true
    end
  end
  room:setTag("ol_bp_state", state)
  finish(room, state)
  return false
end

-- 执行一步（ban 或 pick），推进一步；随后自动跳过 AI 回合再广播。
local function doStep(room, state, general)
  if not applyGeneral(state, general) then return false end
  advanceAndBroadcast(room, state)
  return true
end

Fk:addMiniGame {
  name = "ol__bp_pick",
  qml_path = "packages/advancedpackages/qml/ol__bp_pick",
  default_choice = function(player, data) return "" end,
  update_func = function(player, data)
    local room = player.room
    local state = room:getTag("ol_bp_state")
    if type(state) ~= "table" or type(data) ~= "table" then return end
    local turn = currentTurn(state)
    if not turn then return end

    local typ = data[1]
    -- 校验：客户端上报的操作席位 data[3] 必须由本控制器操控（一控多关键）。
    -- 照官方 2v2.lua：data[3] 是被操控席位的 turnId，用 serverplayer 判断归属，
    -- 不能要求 player.id == turn.pid（玩家从主帅席位发请求时两者必然不等）。
    local opId = tonumber(data[3]) or turn.pid
    local isTurn = BP.controlsPlayer(room.players, player, opId) and opId == turn.pid
    if not isTurn then
      state.message = "ol_bp_not_your_turn"
      state.messageTo = player.id
      broadcast(room, state)
      return
    end

    if typ == "ban" or typ == "pick" then
      -- 两段式：只有客户端点"确认"才提交；阶段必须匹配当前步
      if typ ~= turn.phase then return end
      doStep(room, state, data[2])
    elseif typ == "timeout" then
      -- 单步超时：替当前玩家随机选一个推进一步，随后自动跳过 AI 回合再广播。
      -- 真人超时只推进自己这一步，不会一次补齐后续真人步骤。
      if #state.pool > 0 then
        applyGeneral(state, table.remove(state.pool, room:random(#state.pool)))
        advanceAndBroadcast(room, state)
      end
    end
  end,
}

Fk:loadTranslationTable {
  ["ol__bp_pick"] = "公共池禁用与选将",
}
