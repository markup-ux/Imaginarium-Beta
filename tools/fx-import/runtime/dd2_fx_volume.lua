local imported_audio_headroom = 0.5

return function()
    local sound = sdk.get_managed_singleton("app.SoundManagerApp")
    if not sound then return 0 end
    local master = sound:call("get_VolumeMaster")
    local effects = sound:call("get_VolumeSe")
    return math.max(0, math.min(1, master)) * math.max(0, math.min(1, effects)) * imported_audio_headroom
end
