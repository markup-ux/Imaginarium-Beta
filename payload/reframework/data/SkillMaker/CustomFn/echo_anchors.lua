-- Echo Anchors SkillMaker CustomFn
if not Owner then return end
if type(_G.EchoAnchors_Plant) ~= "function" then
    error("EchoAnchors_Plant missing — enable echo_anchors.lua in autorun/")
end
local t = os.clock()
if type(Node) == "table" then
    if Node._echo_at and (t - Node._echo_at) < 1.2 then return end
    Node._echo_at = t
end
_G.EchoAnchors_Plant(Owner)
