-- 公共池 BP 的 miniGame 注册（服务端交互协议）
-- 客户端通过 PushRequest("updatemini,act,<doing>,<general>") 提交操作
--   doing = "ban" | "pick"
-- 服务端校验：是否轮到该玩家所在方、该将是否仍在池中、阶段是否正确
-- 每次操作后把 state 广播给所有玩家（UpdateMiniGame "sync,<json>"）
-- 全部步骤完成后广播空串，客户端 replyToServer 收尾

local BP = require "packages.advancedpackages.ol_bp_core"
local json = require "json"

local function broadcast(room, state)
  -- 去掉函数/循环引用，只留数据
  local sync = "sync," .. json.encode({
    type = "state",
    state = {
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
      message = state.message or "",
      messageTo = state.messageTo or 0,
      players = table.map(state.players or {}, function(p)
        return { id = p.id, role = p.role, screenName = p.screenName }
      end),
    },
  })
  for _, p in ipairs(room.players) do
    p:doNotify("UpdateMiniGame", sync)
  end
end

local function finish(room, state)
  state.phase = "done"
  for _, p in ipairs(room.players) do
    p:doNotify("UpdateMiniGame", "")
  end
end

local function currentSide(state)
  if state.step <= #state.banSteps then
    return state.banSteps[state.step], "ban"
  elseif state.step <= #state.banSteps + #state.pickSteps then
    return state.pickSteps[state.step - #state.banSteps], "pick"
  end
  return nil, nil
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
