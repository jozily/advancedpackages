-- 公共池 BP 的 miniGame 注册（服务端交互协议）
-- 客户端通过 PushRequest("updatemini,act,<doing>,<general>") 提交操作
--   doing = "ban" | "pick"
-- 服务端校验：是否轮到该玩家所在方、该将是否仍在池中、阶段是否正确
-- 每次操作后把 state 广播给所有玩家（UpdateMiniGame "sync,<json>"）
-- 全部步骤完成后广播空串，客户端 replyToServer 收尾

local BP = require "packages.advancedpackages.ol_bp_core"
local json = require "json"

-- 当前该哪一方操作（1-based step），返回 side, phase
local function currentSide(state)
  if state.step <= #state.banSteps then
    return state.banSteps[state.step], "ban"
  elseif state.step <= #state.banSteps + #state.pickSteps then
    return state.pickSteps[state.step - #state.banSteps], "pick"
  end
  return nil, nil
end

-- 当前操作方里在线的一名玩家的 id（作为 turnId，供客户端判断"轮到我"）
local function currentTurnId(room, state)
  local side, phase = currentSide(state)
  if not side then return -1 end
  for _, p in ipairs(room.players) do
    if (p.role:startsWith(side)) and p.id > 0 then return p.id end
  end
  return -1
end

local function broadcast(room, state)
  -- 与官方 2v2_bp 一致：doNotify 传 table {"state", data}，客户端 QML 以 data[0] 判别
  local data = { "state", {
    phase = state.phase,
    pool = state.pool,
    banSteps = state.banSteps,
    pickSteps = state.pickSteps,
    step = state.step,
    banned = state.banned,
    picked = state.picked,
    firstSide = state.firstSide,
    secondSide = state.secondSide,
    onstage = state.onstage,
    poolSize = state.poolSize,
    pickNum = state.pickNum,
    configName = state.configName,
    turnId = currentTurnId(room, state),
    message = state.message or "",
    messageTo = state.messageTo or 0,
    players = table.map(state.players or {}, function(p)
      return { id = p.id, role = p.role, screenName = p.screenName }
    end),
  } }
  for _, p in ipairs(room.players) do
    p:doNotify("UpdateMiniGame", data)
  end
end

local function finish(room, state)
  state.phase = "done"
  room:doBroadcastNotify("UpdateMiniGame", { "finished" })
end

Fk:addMiniGame {
  name = "ol__bp_pick",
  qml_path = "packages/advancedpackages/qml/ol__bp_pick",
  -- 超时兜底：返回完整步骤数占位；真正补齐在 chooseGenerals 读 tag 后做
  default_choice = function(player, data)
    return "__ol_bp_timeout__"
  end,
  update_func = function(player, data)
    local room = player.room
    local state = room:getTag("ol_bp_state")
    if type(state) ~= "table" then return end
    if type(data) ~= "table" then return end

    local doing = data[1]
    local general = data[2]
    if doing ~= "ban" and doing ~= "pick" then return end
    if type(general) ~= "string" then return end

    -- 校验当前阶段与操作方
    local side, phase = currentSide(state)
    if not side or phase ~= doing then return end
    local pSide = player.role:startsWith("cool") and "cool" or "warm"
    if pSide ~= side then
      state.message = "还未轮到你操作"
      state.messageTo = player.id
      broadcast(room, state)
      return
    end
    -- 校验该将仍在池中
    if not table.contains(state.pool, general) then return end

    -- 执行操作
    table.removeOne(state.pool, general)
    if doing == "ban" then
      table.insert(state.banned, general)
    else
      table.insert(state.picked[side], general)
    end
    state.step = state.step + 1
    state.message = ""
    state.messageTo = 0

    room:setTag("ol_bp_state", state)

    -- 判断是否全部完成
    local nextSide = currentSide(state)
    if not nextSide then
      finish(room, state)
    else
      broadcast(room, state)
    end
  end,
}

Fk:loadTranslationTable {
  ["ol__bp_pick"] = "公共池禁用与选将",
}
