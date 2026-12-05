-- 公共池 BP 的「主帅分配」miniGame（服务端协议）
-- Ban/Pick 完成后，由本方主帅从己方私域池按座次给每名队员挑首发武将。
-- 两名主帅串行操作（先 cool 后 warm），每次 miniGame 只发给一名主帅。
-- 客户端提交 PushRequest("updateminiassign,<general>")，选择顺序即座位顺序。
-- 每次操作回传本方 state 给该主帅（UpdateMiniGame "sync,<json>"）。

local json = require "json"

local function broadcast(room, state)
  local sync = "sync," .. json.encode({
    type = "assign",
    state = {
      pool = state.pool,
      seats = state.seats,          -- {{id, seat, screenName, general}, ...}
      nextIndex = state.nextIndex,  -- 当前正在为第几个座位选将
      onstage = state.onstage,
    },
  })
  for _, p in ipairs(room.players) do
    if p.id == state.marshalId then
      p:doNotify("UpdateMiniGame", sync)
    end
  end
end

Fk:addMiniGame {
  name = "ol__bp_assign",
  qml_path = "packages/advancedpackages/qml/ol__bp_assign",
  default_choice = function(player, data)
    return "__ol_bp_assign_timeout__"
  end,
  update_func = function(player, data)
    local room = player.room
    if type(data) ~= "table" then return end
    local general = data[1]
    if type(general) ~= "string" then return end

    local state = room:getTag("ol_bp_assign_state")
    if type(state) ~= "table" then return end
    if player.id ~= state.marshalId then return end
    if state.nextIndex > #state.seats then return end
    if not table.contains(state.pool, general) then return end

    local seatData = state.seats[state.nextIndex]
    seatData.general = general
    table.removeOne(state.pool, general)
    state.nextIndex = state.nextIndex + 1

    room:setTag("ol_bp_assign_state", state)
    if state.nextIndex > #state.seats then
      -- 本方分配完成，通知该主帅结束
      for _, p in ipairs(room.players) do
        if p.id == state.marshalId then
          p:doNotify("UpdateMiniGame", "assign-done")
        end
      end
    else
      broadcast(room, state)
    end
  end,
}

Fk:loadTranslationTable {
  ["ol__bp_assign"] = "主帅分配首发",
}
