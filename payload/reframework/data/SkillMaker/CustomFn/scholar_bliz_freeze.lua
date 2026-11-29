-- Freeze hostiles standing in this node's blizzard. Runs until the shell is gone.
local FREEZE_BIT = 9 -- app.StatusConditionDef.Flg_Freeze = 512
local FALLBACK_RADIUS = 8.0
local HEIGHT = 12.0

local state = Node.bliz_state
if state == nil then
	state = {
		shell = nil,
		center = nil,
		radius = FALLBACK_RADIUS,
		born = os.clock(),
	}
	Node.bliz_state = state
end

local function shell_pos(shell)
	local pos = nil
	pcall(function()
		if shell and shell:get_Valid() then
			pos = shell:get_GameObject():get_Transform():get_Position()
		end
	end)
	return pos
end

local function consider_number(name, value, best)
	if type(value) ~= "number" or value < 1.5 or value > 30 then return best end
	local n = name:lower()
	if n:find("radius", 1, true) or n:find("range", 1, true) or n == "size" then
		if not best or value > best then return value end
	end
	return best
end

local function scan_radius(obj, depth, best)
	if obj == nil or depth > 3 then return best end
	local td = nil
	pcall(function() td = obj:get_type_definition() end)
	if td == nil or td.get_fields == nil then return best end
	local fields = nil
	pcall(function() fields = td:get_fields() end)
	if not fields then return best end
	for _, field in ipairs(fields) do
		local name = nil
		pcall(function() name = field:get_name() end)
		if type(name) == "string" and not name:find("k__BackingField", 1, true) then
			local value = nil
			pcall(function() value = obj[name] end)
			if value == nil then pcall(function() value = obj:get_field(name) end) end
			best = consider_number(name, value, best)
			if depth < 3 and type(value) == "userdata" and (name:find("Param", 1, true) or name:find("Attack", 1, true) or name:find("Collision", 1, true) or name:find("Hit", 1, true)) then
				best = scan_radius(value, depth + 1, best)
			end
		end
	end
	return best
end

local function area_radius(shell)
	local scale = 1
	local sm = Node.smnode
	if sm and sm.scale then
		scale = math.max(tonumber(sm.scale[1]) or 1, tonumber(sm.scale[3]) or 1)
	end
	local measured = nil
	pcall(function() measured = scan_radius(shell:get_ShellParameter(), 0, nil) end)
	if measured == nil and Node.sparam then
		pcall(function() measured = scan_radius(Node.sparam, 0, nil) end)
	end
	local radius = (measured or FALLBACK_RADIUS) * scale
	if radius < 3 then radius = FALLBACK_RADIUS * scale end
	if radius > 24 then radius = 24 end
	return radius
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

local function freeze_at(center, radius)
	if center == nil then return end
	local r2 = radius * radius
	each_enemy(function(chara)
		pcall(function()
			if not chara:get_Valid() then return end
			if chara == Player or chara == Owner then return end
			local ctrl = chara.EnemyCtrl
			if not (ctrl and ctrl.Ch2) then return end
			local hp = chara:get_Hp()
			if type(hp) == "number" and hp <= 0 then return end
			local root = chara:get_Transform():get_Position()
			local hip = root
			pcall(function()
				if chara.Hip and chara.Hip.get_Position then hip = chara.Hip:get_Position() end
			end)
			local function inside(p)
				local dx, dy, dz = p.x - center.x, p.y - center.y, p.z - center.z
				return dx * dx + dz * dz <= r2 and math.abs(dy) <= HEIGHT
			end
			if not inside(root) and not inside(hip) then return end
			local st = chara["<StatusConditionCtrl>k__BackingField"]
			if st == nil then return end
			local flag = st.ActiveStatusConditionFlag
			if type(flag) == "number" and (flag | 512) == flag then return end
			local ok = pcall(function() st:reqStatusConditionApply(FREEZE_BIT, false) end)
			if not ok then
				pcall(function() st:reqStatusConditionApplyCore(FREEZE_BIT, nil, nil, false) end)
			end
		end)
	end)
end

if state.key == nil then
	state.key = "scholar_bliz_freeze_" .. tostring(state.born)
	Callbacks.OnUpdateBehavior[state.key] = function()
		local shell = state.shell
		if shell == nil then
			if os.clock() - state.born > 3 then
				Callbacks.OnUpdateBehavior[state.key] = nil
			end
			return
		end
		local alive = false
		pcall(function() alive = shell:get_Valid() end)
		if not alive then
			Callbacks.OnUpdateBehavior[state.key] = nil
			return
		end
		local live = shell_pos(shell)
		local center = state.center or live
		if live and center and (live - center):length() > 1.5 then
			center = live
		end
		state.center = center or live
		freeze_at(state.center, state.radius)
	end
end

-- Shell is only published while this function runs, so grab it here.
if state.shell == nil and Shell and Shell.get_Valid then
	local valid = false
	pcall(function() valid = Shell:get_Valid() end)
	if valid then
		pcall(function() Shell:add_ref() end)
		state.shell = Shell
		state.radius = area_radius(Shell)
		state.center = Node.pos or shell_pos(Shell)
	end
end
