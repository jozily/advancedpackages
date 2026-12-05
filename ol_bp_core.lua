-- 老 OL 公共池 BP 模式：纯规则算法模块（无引擎依赖，可离线单测）
-- 规格：
--   人数 4=2v2 / 6=3v3 / 8=4v4
--   公共池 24 / 30 / 36（从房间当前可用将池随机抽）
--   Ban：后手先禁
--     2v2: 1-2-1（共 4）
--     3v3: 1-2-2-1（共 6）
--     4v4: 1-2-2-2-1（共 8）
--   Pick：先手先，蛇形各 5 / 7 / 9
--     2v2: 1-2-2-2-2-1
--     3v3: 1-2-2-2-2-2-2-1
--     4v4: 1-2-2-2-2-2-2-2-2-1
--   暗扣上阵：各出 2 / 3 / 4
--   双将禁玩：全场单将
-- 先后手每局随机：firstSide = "warm" 或 "cool"

local M = {}

-- 每个规格的配置
M.CONFIG = {
  [4] = { pool = 24, ban = { 1, 2, 1 },       pick = 5, onstage = 2, name = "2v2" },
  [6] = { pool = 30, ban = { 1, 2, 2, 1 },    pick = 7, onstage = 3, name = "3v3" },
  [8] = { pool = 36, ban = { 1, 2, 2, 2, 1 }, pick = 9, onstage = 4, name = "4v4" },
}

function M.getConfig(playerNum)
  return M.CONFIG[playerNum]
end

local function other(side)
  return side == "warm" and "cool" or "warm"
end
M.other = other

-- 生成 Ban 轮次序列。返回按操作先后排列的 { side, count } 列表。
-- 规则：后手先禁。secondSide 是后手方。
function M.banRounds(playerNum, secondSide)
  local cfg = M.CONFIG[playerNum]
  if not cfg or (secondSide ~= "warm" and secondSide ~= "cool") then return {} end
  local firstSide = other(secondSide)
  local rounds = {}
  for i, n in ipairs(cfg.ban) do
    -- 第 1 段后手先，之后交替
    local side = (i % 2 == 1) and secondSide or firstSide
    table.insert(rounds, { side = side, count = n })
  end
  return rounds
end

-- 生成 Ban 的逐次操作序列（展开 count），返回 { side, side, ... }，长度 = ban 总数
function M.banSteps(playerNum, secondSide)
  local steps = {}
  for _, r in ipairs(M.banRounds(playerNum, secondSide)) do
    for _ = 1, r.count do table.insert(steps, r.side) end
  end
  return steps
end

-- 房间设置「禁将强度」：每方在正常基础上各多禁 extraPerSide 个（0/2/4）。
-- 保留原有的 1-2-1 / 1-2-2-1 / 1-2-2-2-1 段式蛇形不变，只在末尾交替追加，
-- 从后手方开始，双方各追加 extraPerSide 个，从而每方总量 = 正常配额 + extraPerSide。
function M.banStepsEx(playerNum, secondSide, extraPerSide)
  local steps = M.banSteps(playerNum, secondSide)
  extraPerSide = extraPerSide or 0
  local firstSide = other(secondSide)
  for _ = 1, extraPerSide do
    table.insert(steps, secondSide)
    table.insert(steps, firstSide)
  end
  return steps
end

-- 房间设置「公共池大小」：仅允许调大。
-- chosen 为 30/36/40（或 nil=按人数默认）；base 为按人数默认 24/30/36。
-- 取 max(base, chosen)，因此选小于默认值的档不会把池子调小。
function M.poolSizeFor(playerNum, chosen)
  local cfg = M.CONFIG[playerNum]
  local base = cfg and cfg.pool or 30
  if type(chosen) == "number" and chosen > base then return chosen end
  return base
end

-- 生成 Pick 轮次序列。先手先选，蛇形。
-- 2v2: 1-2-2-2-2-1  3v3: 1-2-2-2-2-2-2-1  4v4: 1-2-2-2-2-2-2-2-2-1
-- 段序列为：先手1，之后交替各2（第2段后手），最后后手收尾1。
-- 总段数 = pick + 1；先手段 1+2·((pick-1)/2) = pick，后手段 2·((pick-1)/2)+1 = pick。
function M.pickRounds(playerNum, firstSide)
  local cfg = M.CONFIG[playerNum]
  if not cfg or (firstSide ~= "warm" and firstSide ~= "cool") then return {} end
  local secondSide = other(firstSide)
  local rounds = {}
  table.insert(rounds, { side = firstSide, count = 1 })
  -- 中间段：段 2 .. 段 pick，共 pick-1 段，交替各 2
  for _ = 2, cfg.pick do
    local side = (#rounds % 2 == 1) and secondSide or firstSide
    table.insert(rounds, { side = side, count = 2 })
  end
  -- 尾段：后手收尾 1
  table.insert(rounds, { side = secondSide, count = 1 })
  return rounds
end

-- 展开 Pick 逐次操作序列
function M.pickSteps(playerNum, firstSide)
  local steps = {}
  for _, r in ipairs(M.pickRounds(playerNum, firstSide)) do
    for _ = 1, r.count do table.insert(steps, r.side) end
  end
  return steps
end

-- 把逐次操作分配给具体玩家（按座次轮流），返回 { {pid, side, seat}, ... }。
-- sideSteps 是阵营序列（cool/warm 交替的蛇形），players 是 room.players。
-- 每次轮到某阵营，取该阵营按座次排序后的下一位玩家，实现"逐个玩家轮流"，
-- 而不是一方由一名代表连续操作。返回项携带 pid，供服务端 turnId 精确校验。
function M.playerTurns(sideSteps, players, firstSide)
  local bySide = { cool = {}, warm = {} }
  for _, p in ipairs(players) do
    local side = p.role and p.role:startsWith("cool") and "cool" or "warm"
    table.insert(bySide[side], p)
  end
  for _, list in pairs(bySide) do
    table.sort(list, function(a, b) return (a.seat or 0) < (b.seat or 0) end)
  end
  local cursor = { cool = 1, warm = 1 }
  local turns = {}
  for _, side in ipairs(sideSteps) do
    local list = bySide[side]
    if #list > 0 then
      local p = list[cursor[side]]
      table.insert(turns, { pid = p.id, side = side, seat = p.seat or 0 })
      cursor[side] = cursor[side] % #list + 1
    end
  end
  return turns
end

-- 校验：Ban 总数 / Pick 每方数量 / 各段合计
function M.verify(playerNum, secondSide, extraPerSide)
  local cfg = M.CONFIG[playerNum]
  if not cfg then return false, "unsupported playerNum " .. tostring(playerNum) end
  local banSteps = M.banStepsEx(playerNum, secondSide, extraPerSide)
  local banTotal = 0
  for _, n in ipairs(cfg.ban) do banTotal = banTotal + n end
  banTotal = banTotal + 2 * (extraPerSide or 0)
  if #banSteps ~= banTotal then return false, "ban steps mismatch" end

  local firstSide = other(secondSide)
  local pickSteps = M.pickSteps(playerNum, firstSide)
  local nFirst, nSecond = 0, 0
  for _, s in ipairs(pickSteps) do
    if s == firstSide then nFirst = nFirst + 1 else nSecond = nSecond + 1 end
  end
  if nFirst ~= cfg.pick or nSecond ~= cfg.pick then
    return false, ("pick count mismatch %d/%d expect %d"):format(nFirst, nSecond, cfg.pick)
  end
  if #pickSteps > cfg.pool - banTotal then
    return false, "pick exceeds remaining pool"
  end
  return true
end

-- 从可用将池随机抽 pool 张公共池（不修改输入）
-- rng(n) 返回 1..n 的随机整数，便于离线注入确定性随机
function M.drawPool(available, poolSize, rng)
  rng = rng or function(n) return math.random(n) end
  local src = {}
  for i, g in ipairs(available) do src[i] = g end
  -- Fisher-Yates
  for i = #src, 2, -1 do
    local j = rng(i)
    src[i], src[j] = src[j], src[i]
  end
  local pool = {}
  for i = 1, math.min(poolSize, #src) do table.insert(pool, src[i]) end
  return pool
end

-- 起手补偿规则表（按人数 / 座位号）。seat 为 1..playerNum。
--   drawDelta: 起始手牌张数增减（标准 4 张）
--   firstTurnDrawDelta: 第一个回合摸牌阶段额定摸牌数增减
--   swapOnce: 起手后允许换牌一次
--   pickN: 起手发 N 张后择一弃置（如 6 选 5 表示发 6 弃 1）
M.START_RULES = {
  [4] = {
    [1] = { firstTurnDrawDelta = -1 },
    [4] = { drawDelta = 1, pickN = 5 },  -- 4 号位 6 选 5：先发 6（4+2）再弃 1 留 5
  },
  [6] = {
    [6] = { drawDelta = 1 },             -- 末位起手 5 牌
  },
  [8] = {
    [7] = { swapOnce = true },           -- 7 号位换牌 1 次
    [8] = { drawDelta = 1, swapOnce = true },  -- 8 号位起手 5 牌且换牌 1 次
  },
}

-- 取某人数某座位的起手补偿；无则返回空表
function M.startRule(playerNum, seat)
  local bySeat = M.START_RULES[playerNum]
  return bySeat and bySeat[seat] or {}
end

-- 起手应发牌数（标准 4 + drawDelta + pickN 额外张）
function M.initialDrawNum(playerNum, seat, base)
  base = base or 4
  local r = M.startRule(playerNum, seat)
  local extra = r.pickN and (r.pickN - base) or 0
  return base + (r.drawDelta or 0) + math.max(0, extra)
end

-- 按 Ban 序列从公共池移除武将（模拟用；真实交互由客户端提交被禁武将）
function M.applyBans(pool, banList)
  local rest = {}
  local banned = {}
  for _, g in ipairs(banList) do banned[g] = true end
  for _, g in ipairs(pool) do
    if not banned[g] then table.insert(rest, g) end
  end
  return rest
end

-- 一控多判定（照官方 gamemode/2v2.lua 范式）：
-- 真人操控的电脑席位虽然 id < 0，但其 serverplayer 是在线真人，仍可由玩家操作。
-- 只有「无人操控」的座位（serverplayer 不在线 / 等于自身 AI）才算真正 AI，需服务端代选。

--- 同一真人控制的所有席位 id。players 为 room.players，player 为其中任一席位。
--- 每个席位对象需带 serverplayer（控制器）字段。
function M.controlledIds(players, player)
  if not player or not player.serverplayer then return { player and player.id or -1 } end
  return table.map(table.filter(players, function(p)
    return p.serverplayer == player.serverplayer
  end), function(p) return p.id end)
end

--- player 的控制器是否正操控 playerId 这个席位（一控多时关键）。
function M.controlsPlayer(players, player, playerId)
  local target = table.find(players, function(p) return p.id == playerId end)
  if not target or not player then return false end
  if player.serverplayer and target.serverplayer then
    return player.serverplayer == target.serverplayer
  end
  return player.id == target.id
end

--- 席位是否真正无人操控（AI/掉线），需要服务端代选。
--- 照官方 2v2.lua m_2v2_bpIsOnline：只看控制器是否 Player_Online。
--- 真人操控的电脑席位，其 serverplayer 是在线真人 → 返回 false（由人操作，不代选）。
--- isOnline(player) 由调用方注入 room 判定：player.serverplayer:getState() == fk.Player_Online。
function M.needsAutoPlay(player, isOnline)
  if not player then return true end
  return not isOnline(player)
end

return M
