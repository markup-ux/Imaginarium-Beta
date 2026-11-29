-- Ball node only. The anchor, the light, and the end animation stay as they are
-- in the original Magic Light. This offsets the same ball toward the nearest
-- enemy that is fighting you, then applies lightning's own shock.
-- Electric is the shock. A drenched enemy gets WetElectric instead.

local SEEK = 30
local SHOCK = 2.5
local FLY = 18
local ELECTRIC = 13
local ELECTRIC_FLAG = 8192
local WET_FLAG = 16
local WET_ELECTRIC = 14
local WET_ELECTRIC_FLAG = 16384

if hk.check_hotkey("Use Skill " .. Skill.idx, true) and GameTime - Skill.og_start > 1 then
	Stop()
	if Shell then Shell:set_RequestKill(true) end
	return
end

if Node.smnode.summon_scale ~= 66 then
	pcall(function() Player:get_WwiseContainer():call("trigger(System.UInt32)", 3995771163) end)
	Node.smnode.summon_scale = 66
end

local function against_wall()
	local wall = false
	pcall(function()
		local ctrl = Player["<CharaController>k__BackingField"]
		wall = ctrl:get_Wall() == true or ctrl:get_Ceiling() == true
	end)
	return wall
end

local function idle_offset()
	if against_wall() then return { -0.5, 0, -0.1 } end
	return { 0, 0, 0 }
end

local st = Skill.ml
if st == nil then
	st = { clock = os.clock(), shock = {} }
	Skill.ml = st
end

local function vec(x, y, z)
	return Vector3f.new(x, y, z)
end

local function add(a, b)
	return vec(a.x + b.x, a.y + b.y, a.z + b.z)
end

local function sub(a, b)
	return vec(a.x - b.x, a.y - b.y, a.z - b.z)
end

local function dist2(a, b)
	local d = sub(a, b)
	return d.x * d.x + d.y * d.y + d.z * d.z
end

local function rotate(v, q)
	if st.transform == nil then
		local td = sdk.find_type_definition("via.MathEx")
		st.transform = td and td:get_method("transform(via.vec3, via.Quaternion)")
	end
	if st.transform == nil or q == nil then return nil end
	local out = nil
	pcall(function() out = st.transform:call(nil, v, q) end)
	return out
end

local function inverse_rot(q)
	local inv = nil
	pcall(function() inv = q:conjugate() end)
	if inv == nil then
		pcall(function() inv = Quaternion.new(-q.x, -q.y, -q.z, q.w) end)
	end
	return inv
end

local function alive_hostile(chara)
	if chara == nil or chara == Player or chara == Owner then return false end
	local ok = false
	pcall(function()
		if not chara:get_Valid() then return end
		local ctrl = chara.EnemyCtrl
		if not (ctrl and ctrl.Ch2) then return end
		local hp = chara:get_Hp()
		if type(hp) == "number" and hp <= 0 then return end
		ok = true
	end)
	return ok
end

local function fighting_us(chara)
	local yes = false
	pcall(function()
		local tc = chara.EnemyCtrl.Ch2._TargetController
		if tc == nil then return end
		local targ = nil
		pcall(function() targ = tc:getTarget(9) end)
		if targ == nil then pcall(function() targ = tc:getTarget(tc._TargetType) end) end
		local who = targ and targ.get_Character and targ:get_Character()
		if who == nil or not who:get_Valid() then return end
		if who == Player or who == Owner then yes = true; return end
		local ctrl = who.EnemyCtrl
		if not (ctrl and ctrl.Ch2) then yes = true end
	end)
	return yes
end

local function char_pos(chara)
	local pos = nil
	pcall(function()
		pos = chara:get_Transform():get_Position()
		if chara.Hip and chara.Hip.get_Position then
			local hip = chara.Hip:get_Position()
			if hip then pos = hip end
		end
	end)
	return pos
end

local function each_enemy(fn)
	local em = sdk.get_managed_singleton("app.EnemyManager")
	if not em then return end
	local seen = {}
	local function one(enemy)
		if enemy == nil or seen[enemy] then return end
		seen[enemy] = true
		local chara = nil
		pcall(function() chara = enemy._Chara end)
		if chara == nil then pcall(function() chara = enemy.get_Chara and enemy:get_Chara() end) end
		if chara == nil then pcall(function() chara = enemy.get_TargetCharacter and enemy:get_TargetCharacter() end) end
		if chara == nil and enemy.get_Transform then chara = enemy end
		if chara then fn(chara) end
	end
	pcall(function()
		local items = em._EnemyList and em._EnemyList._items
		if items then
			for _, enemy in pairs(items) do one(enemy) end
		end
	end)
	pcall(function()
		local all = em:call("getAllEnemies()")
		local items = all and (all._items or all)
		if items then
			for _, enemy in pairs(items) do one(enemy) end
		end
	end)
end

local function has_flag(flag, bit)
	return type(flag) == "number" and (flag | bit) == flag
end

local function shock(chara)
	local key = tostring(chara)
	pcall(function() key = string.format("%X", chara:get_address()) end)
	local now = os.clock()
	if st.shock[key] and now - st.shock[key] < 0.45 then return end
	local applied = false
	pcall(function()
		local status = chara["<StatusConditionCtrl>k__BackingField"]
		if status == nil then return end
		local flag = status.ActiveStatusConditionFlag
		local id, bit = ELECTRIC, ELECTRIC_FLAG
		if has_flag(flag, WET_FLAG) then id, bit = WET_ELECTRIC, WET_ELECTRIC_FLAG end
		if has_flag(flag, bit) then
			applied = true
			return
		end
		local ok = pcall(function() status:reqStatusConditionApply(id, false) end)
		if not ok then pcall(function() status:reqStatusConditionApplyCore(id, nil, nil, false) end) end
		applied = true
	end)
	if applied then st.shock[key] = now end
end

local anchor = Node.p_instance_pos
local anchor_rot = Node.p_instance_rot
if anchor == nil and Skill[1] then
	anchor = Skill[1].instance_pos
	anchor_rot = Skill[1].instance_rot
end

local player_pos = nil
pcall(function() player_pos = Player:get_Transform():get_Position() end)

local mode = 0
pcall(function() mode = sdk.get_managed_singleton("app.BattleManager")._BattleMode end)
local in_fight = mode == 1 or mode == 2

local hostiles = {}
if player_pos then
	each_enemy(function(chara)
		if not alive_hostile(chara) then return end
		local pos = char_pos(chara)
		if pos == nil then return end
		local d2 = dist2(pos, player_pos)
		if d2 > SEEK * SEEK then return end
		hostiles[#hostiles + 1] = { chara = chara, pos = pos, d2 = d2, engaged = fighting_us(chara) }
	end)
end

local any_engaged = false
for i = 1, #hostiles do
	if hostiles[i].engaged then any_engaged = true; break end
end

local best, best_d2 = nil, SEEK * SEEK
for i = 1, #hostiles do
	local entry = hostiles[i]
	local counts = (any_engaged and entry.engaged) or (not any_engaged and in_fight)
	if counts and entry.d2 < best_d2 then
		best, best_d2 = entry, entry.d2
	end
end

if best == nil or anchor == nil or anchor_rot == nil then
	Node.smnode.attach_pos = idle_offset()
	return
end

local now = os.clock()
local dt = now - (st.clock or now)
st.clock = now
if dt <= 0 or dt > 0.1 then dt = 1 / 60 end

local bob = math.sin(GameTime * math.pi) * 0.08
local dest = add(best.pos, vec(0, 0.45 + bob, 0))
local ap = Node.smnode.attach_pos or { 0, 0, 0 }
local turned = rotate(vec(ap[1] or 0, ap[2] or 0, ap[3] or 0), anchor_rot)
local cur = turned and add(anchor, turned) or anchor
local delta = sub(dest, cur)
local gap = math.sqrt(delta.x * delta.x + delta.y * delta.y + delta.z * delta.z)
local step = FLY * dt
local next_pos = dest
if gap > step and gap > 0.02 then
	next_pos = add(cur, vec(delta.x * step / gap, delta.y * step / gap, delta.z * step / gap))
end

local local_off = rotate(sub(next_pos, anchor), inverse_rot(anchor_rot))
if local_off then
	Node.smnode.attach_pos = { local_off.x, local_off.y, local_off.z }
end

if dist2(best.pos, next_pos) <= SHOCK * SHOCK then shock(best.chara) end
