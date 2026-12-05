-- 公共池 BP 模式专用规则：复用血战 rule 的换将/胜负/记牌/统计机制，
-- 剥离血战自带的起手补偿，改按 ol_bp_core.START_RULES 精确补偿。
local rule = fk.CreateSkill {
  name = "#ol__bp_rule&",
}

local HX = require "packages.bloodybattle.hxfs"

Fk:addQmlMark {
  name = "bloodybattle_record",
  how_to_show = function(name, value)
    if not value then return " " end
    if type(value) ~= "table" then return " " end
    local room = Fk:currentRoom()
    local draw_pile = room.draw_pile
    local discard_pile = room.discard_pile
    return tostring(#draw_pile) .. "+" .. tostring(#discard_pile)
  end,
  qml = function(name, value, p)
    return {
      url = "packages/bloodybattle/qml/RecordCardsBox.qml",
      prop = {
        name = name,
        value = value,
      },
    }
  end,
}



--记牌器
rule:addEffect(fk.AfterCardsMove, {
  priority = 0.001,
  can_refresh = function(self, event, target, player, data)
    return player.seat == 1 and player.room:getSettings("canRecord")
  end,
  on_refresh = function(self, event, target, player, data)
    local room = player.room
    local draw_pile = table.simpleClone(room.draw_pile) or {}
    local discard_pile = table.simpleClone(room.discard_pile) or {}
    room:setBanner("@[bloodybattle_record]tools", { draw_pile, discard_pile })
  end,
})

rule:addEffect(fk.TurnStart, {
  priority = 100,
  can_trigger = function(self, event, target, player, data)
    return target == player and player.room:getSettings("3v3anjiang")
  end,
  on_trigger = function(self, event, target, player, data)
    HX.askToRevealGenerals(player, {
      skill_name = rule.name,
    })
  end
})
rule:addEffect(fk.GameOverJudge, {
  priority = 0,
  can_trigger = function(self, event, target, player, data)
    return target == player and player.room:getSettings("3v3anjiang")
  end,
  on_trigger = function(self, event, target, player, data)
    player:revealGeneral(false)
    player:revealGeneral(true)
  end
})
rule:addEffect(fk.GameStart, {
  priority = 0,
  can_trigger = function(self, event, target, player, data)
    return target == player and player.room:getSettings("3v3anjiang")
  end,
  on_trigger = function(self, event, target, player, data)
    for _, p in ipairs(player.room.players) do
      p:setMark("@seat", 0)
      p:doNotify("SetPlayerMark", { p.id, "@seat", 0 })
    end
  end
})


rule:addEffect(fk.GameOverJudge, {
  priority = 10,
  can_refresh = function(self, event, target, player, data)
    if player.seat == 1 and (player.room:getSettings("3v3anjiang") or player.room:getSettings("3v3roletoaaa")) then
      local room = Fk:currentRoom()
      local cool = room:getBanner("@[private]&hx__cool_generals") or { value = {}, players = {} }
      local warm = room:getBanner("@[private]&hx__warm_generals") or { value = {}, players = {} }
      if room:getSettings("3v3competition") then
        cool.value = room:getBanner("@&hx__cool_generals") or {}
        warm.value = room:getBanner("@&hx__warm_generals") or {}
      end
      local judge = room:getSettings("3v3roletoaaa") and data.who.role:startsWith("re") or
      data.who.role:startsWith("cool")
      return (#cool.value == 0 and judge) or (#warm.value == 0 and not judge)
    end
  end,
  on_refresh = function(self, event, target, player, data)
    local room = player.room
    if room:getSettings("3v3roletoaaa") then
      for _, p in ipairs(room.players) do
        if p.role == "lord" then
          p.role = "warm_marshal"
        elseif p.role == "renegade" then
          p.role = "cool_marshal"
        elseif p.role == "rebel" then
          p.role = "cool_vanguard"
        elseif p.role == "loyalist" then
          p.role = "warm_vanguard"
        end
        room:broadcastProperty(p, "role")
      end
    end
    if room:getSettings("3v3anjiang") then
      for _, p in ipairs(room.players) do
        if p.general == "anjiang" then
          room:setPlayerProperty(p, "general", p:getMark("__heg_general"))
        end
      end
    end
  end
})

rule:addEffect(fk.BuryVictim, {
  can_refresh = function(self, event, target, player, data)
    return target == player
  end,
  on_refresh = function(self, event, target, player, data)
    local room = player.room
    room:setTag("SkipGameRule", true)
    local judge = room:getSettings("3v3roletoaaa") and player.role:startsWith("re") or player.role:startsWith("cool")
    local name = judge and "@[private]&hx__cool_generals" or "@[private]&hx__warm_generals"
    if room:getSettings("3v3competition") then
      name = judge and "@&hx__cool_generals" or "@&hx__warm_generals"
    end
    local banner = room:getBanner(name) or { value = {}, players = {} }
    local generals = room:getSettings("3v3competition") and banner or banner.value
    if #generals == 0 then return end
    if room:getSettings("3v3competition") then
      player:onAllSkillLose()
      -- player:setCardUseHistory("") 不重置杀次数
      player:setSkillUseHistory("")
      player:throwAllCards()
      player:throwAllMarks()
      player:clearPiles()
      player:reset()
    else
      player:bury()
    end
    if player.rest > 0 then return end
    local current = room.logic:getCurrentEvent()
    local last_event = nil
    if room.current.dead then
      last_event = current:findParent(GameEvent.Turn, true)
    end
    if room:getSettings("3v3competition") then -- 继承阶段，不触发换将后的卖血技能
      last_event = current:findParent(GameEvent.Death, true).parent
      if data.damage then
        last_event = current:findParent(GameEvent.Damage, true)
      else
        last_event = current:findParent(GameEvent.LoseHp, true)
      end
    end
    if last_event == nil then
      last_event = current
      if last_event.parent then
        repeat
          if table.contains({ GameEvent.Round, GameEvent.Turn, GameEvent.Phase }, last_event.parent.event) then break end
          last_event = last_event.parent
        until (not last_event.parent)
      end
    end
    last_event:addCleaner(function()
      HX.DoBloodyBattleSwap(player, event)
    end)
  end,
})

---@class HXbattleGeneralGameData
---@field team "cool"|"warm" @ 阵营，冷或暖，存档内1为冷，2为暖
---@field ontype integer @ 本局的选取方式，0为未选取，1为首发，2为备选
---@field intype integer @ 本局的登场的方式，0为被弃置，1为首发，2为备选
---@field order integer @ 登场顺序，分阵营，依次递增。0为未登场（1则意味着是首发，再大的数字则意味着是备选）
---@field seat integer @ 登场时的座位（0则意味着未登场）
---@field finish_type integer @ 本局结束时的状态，0为不在场上，1为首发，2为备选
---@field result integer @ 本局的胜负，0为平局，1为胜，2为负
---@field mode integer @ 是否为比赛规则，0不是，1是
---@field pool integer @ 本局将池与比赛将池的综合匹配度
---@field id integer @ 对局唯一id
---@field control integer @ 是否开启了统率模式，0不是，1是
---@field pid integer @ 该武将信息对应的玩家id

rule:addEffect(fk.GameFinished, {
  can_refresh = function(self, event, target, player, data)
    return player.seat == 1 and player.room:getBanner("hx__1v3_gamefinish") == nil
  end,
  on_refresh = function(self, event, target, player, data)
    local room = player.room
    room:setBanner("hx__1v3_gamefinish", true)
    local time = os.time() - room.start_time
    local noai_num = #table.filter(room.players, function (p) return p.id > 0 end)
    if room:getSettings("enableFreeAssign") or room:getSettings("enableDeputy") or time < 60 then return end
    if not room:getSettings("3v3competition") or not (noai_num == 6 or (noai_num == 2 and room:getSettings("changeto1v1"))) then return end

    local generalsData = room:getBanner("hx_bloodybattle_generalsData") or {} ---@type table<string, HXbattleGeneralGameData>
    local winrole = "平"
    if #data.players > 0 then
      winrole = data.players[1].role:startsWith("cool") and "cool" or "warm"
    end
    local noais = table.filter(room.players, function (p) return p.id > 0 end)

    local matchRate = HX.checkPool()
    local ids = room:getGlobalSaveState("bloodybattle_ID") or {}
    ids[1] = (ids[1] or 0) + 1
    room:saveGlobalState("bloodybattle_ID", ids)
    local id = ids[1]

    local control = room:getSettings("changeto1v1") and 1 or 0
    local circle = room:getBanner("hx_bloodybattle_circleData")
    if circle then
      local circleData = room:getGlobalSaveState("BBcircle1_"..circle) or {}
      local i = 1
      while #circleData >= 100 do
        i = i + 1
        circleData = room:getGlobalSaveState("BBcircle"..i.."_"..circle) or {}
      end
      local tosave = {} -- id, 真人数，时间，时长，胜者，匹配度，是否统率（1或0），本局玩家的id
      tosave[1] = id
      tosave[2] = noai_num
      tosave[3] = os.date("%Y-%m-%d %H:%M")
      tosave[4] = time
      tosave[5] = winrole
      tosave[6] = matchRate
      tosave[7] = control
      tosave[8] = table.concat(table.map(room.players, Util.IdMapper), ",")
      table.insert(circleData, tosave)
      room:saveGlobalState("BBcircle"..i.."_"..circle, circleData)
      for _, p in ipairs(noais) do
        local pdata = p:getGlobalSaveState("BBPcircle1_"..circle) or {}
        local pi = 1
        while #pdata >= 100 do
          pi = pi + 1
          pdata = p:getGlobalSaveState("BBPcircle"..pi.."_"..circle) or {}
        end
        local psave = {} -- 本局id，玩家阵营，玩家座位
        psave[1] = tostring(id)
        psave[2] = p.role:startsWith("cool") and "cool" or "warm"
        psave[3] = tostring(p.seat)
        table.insert(pdata, psave)
        p:saveGlobalState("BBPcircle"..pi.."_"..circle, pdata)
      end
    end
    local mode = room:getSettings("3v3competition") and 1 or 0
    for g, gdata in pairs(generalsData) do
      -- 未登场的武将
      if not gdata.order then gdata.order = 0 end
      if not gdata.seat then gdata.seat = 0 end
      if gdata.ontype ~= 0 and gdata.intype ~= 0 then -- 未选取或被弃置的武将不计算胜率
        if winrole == "平" then
          gdata.result = 0
        elseif gdata.team == winrole then
          gdata.result = 1
        else
          gdata.result = 2
        end
      end
      local onhej = table.find(room.players, function (p) return p.general == g end)
      if onhej then
        if gdata.order == 1 then
          gdata.finish_type = 1
        elseif gdata.order > 1 then
          gdata.finish_type = 2
        end
      else
        gdata.finish_type = 0
      end
      local tosave = {}
      if gdata.team == "cool" then
        tosave[1] = "1"
      elseif gdata.team == "warm" then
        tosave[1] = "2"
      else
        tosave[1] = ""
      end
      tosave[2] = tostring(gdata.ontype) or ""
      tosave[3] = tostring(gdata.intype) or ""
      tosave[4] = tostring(gdata.order) or ""
      tosave[5] = tostring(gdata.seat) or ""
      tosave[6] = tostring(gdata.finish_type) or ""
      tosave[7] = tostring(gdata.result) or ""
      tosave[8] = tostring(mode) or ""
      tosave[9] = tostring(matchRate) or ""
      tosave[10] = tostring(id) or ""
      tosave[11] = tostring(control) or ""
      tosave[12] = tostring(gdata.pid) or ""
      local general = Fk.generals[g]
      if general and general.package then
        local name = Fk:translate(g).."["..Fk:translate(general.package.name).."]"
        local saveData = room:getGlobalSaveState("BloodyBattle1_"..name) or {}
        local i = 1
        while #saveData >= 100 do
          i = i + 1
          saveData = room:getGlobalSaveState("BloodyBattle"..i.."_"..name) or {}
        end
        table.insert(saveData, tosave)
        room:saveGlobalState("BloodyBattle"..i.."_"..name, saveData)
      end
    end
  end,
})

rule:addEffect("visibility", {
  card_visible = function (self, player, card, toChoose)
    local p = Fk:currentRoom():getCardOwner(card)
    local area = Fk:currentRoom():getCardArea(card)
    local buddy_type = Fk:currentRoom():getSettings("hxBuddyType")
    if p and p ~= player and area == Card.PlayerHand and p:isBuddy(player) and buddy_type == "hx_buddy_view" and toChoose then
      return false
    end
  end,
})


-- ===== 公共池 BP 起手补偿（按人数/座位）=====
local BP = require "packages.advancedpackages.ol_bp_core"

-- 起手摸牌数：drawDelta / pickN（6选5 = 发6弃1）
rule:addEffect(fk.DrawInitialCards, {
  priority = 0.001,
  can_refresh = function(self, event, target, player, data)
    return target == player
  end,
  on_refresh = function(self, event, target, player, data)
    local n = #player.room.players
    local r = BP.startRule(n, player.seat)
    local delta = r.drawDelta or 0
    if r.pickN then delta = delta + math.max(0, r.pickN - 4) end
    if delta ~= 0 then data.num = math.max(1, data.num + delta) end
  end,
})

-- 起手后 6选5 弃牌：弃到 pickN 张
rule:addEffect(fk.AfterDrawInitialCards, {
  priority = 0.001,
  can_refresh = function(self, event, target, player, data)
    return target == player
  end,
  on_refresh = function(self, event, target, player, data)
    local r = BP.startRule(#player.room.players, player.seat)
    if not r.pickN then return end
    local room = player.room
    local hand = player:getCardIds(Player.Hand)
    if #hand <= r.pickN then return end
    local drop = room:askToCards(player, {
      min_num = #hand - r.pickN, max_num = #hand - r.pickN,
      skill_name = rule.name, cancelable = false,
      prompt = "#ol_bp_pick_to_keep:::" .. r.pickN,
    })
    if #drop > 0 then room:throwCard(drop, rule.name, player, player) end
  end,
})

-- 起手后换牌一次（7号位 / 8号位）
rule:addEffect(fk.AfterDrawInitialCards, {
  priority = 0.002,
  can_refresh = function(self, event, target, player, data)
    return target == player
  end,
  on_refresh = function(self, event, target, player, data)
    local r = BP.startRule(#player.room.players, player.seat)
    if not r.swapOnce then return end
    local room = player.room
    local hand = player:getCardIds(Player.Hand)
    if #hand == 0 then return end
    local toSwap = room:askToCards(player, {
      min_num = 0, max_num = #hand, skill_name = rule.name,
      prompt = "#ol_bp_swap_hand", cancelable = true,
    })
    if #toSwap == 0 then return end
    room:throwCard(toSwap, rule.name, player, player)
    room:drawCards(player, #toSwap, rule.name)
  end,
})

-- 首回合摸牌阶段额定摸牌数（1号位 -1）
rule:addEffect(fk.DrawNCards, {
  priority = 0.001,
  can_refresh = function(self, event, target, player, data)
    return target == player and player:getMark(rule.name .. "_draw") == 0
  end,
  on_refresh = function(self, event, target, player, data)
    local turnevents = player.room.logic.event_recorder[GameEvent.Turn] or Util.DummyTable
    if #turnevents ~= 1 then return end
    local r = BP.startRule(#player.room.players, player.seat)
    if not r.firstTurnDrawDelta then return end
    player.room:setPlayerMark(player, rule.name .. "_draw", 1)
    data.n = math.max(0, data.n + r.firstTurnDrawDelta)
  end,
})

Fk:loadTranslationTable {
  ["#ol__bp_rule&"] = "公共池BP规则",
  ["#ol_bp_pick_to_keep"] = "起手补偿：请弃置牌，保留 %1 张手牌",
  ["#ol_bp_swap_hand"] = "起手补偿：可选择任意张手牌换牌（可取消）",
}


return rule
