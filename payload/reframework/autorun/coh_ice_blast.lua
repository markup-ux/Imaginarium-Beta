-- Source IDs, launch ticks, motion banks and DD2 test damage for the first Ice Blast projectiles.
return {
    ice_bolt = {
        label = "Ice Bolt", source_id = "Ice_Bolt", effect = "icebolt", continuation = "icehitcontinuing",
        resource = "animation/ddon_reborn/coh_ice_control/ice_blast_palmcast.motlist",
        release = 38, end_frame = 124, feet_per_tick = 3, damage_fraction = 0.05,
    },
    freeze_ray = {
        label = "Freeze Ray", source_id = "Freeze_Ray", effect = "freezeray", continuation = "coldmistcontinuing",
        resource = "animation/ddon_reborn/coh_ice_control/ice_blast_palmcast.motlist",
        release = 34, end_frame = 124, feet_per_tick = 3, damage_fraction = 0.03, freeze = true,
    },
    ice_blast = {
        label = "Ice Blast", source_id = "Ice_Blast", effect = "iceblast", continuation = "icehitcontinuing",
        resource = "animation/ddon_reborn/coh_ice_control/ice_blast_throw.motlist",
        release = 34, end_frame = 96, feet_per_tick = 2, damage_fraction = 0.10,
    },
    bitter_ice_blast = {
        label = "Bitter Ice Blast", source_id = "Bitter_Ice_Blast", effect = "bitterfreezeray",
        continuation = "coldmistcontinuing", left_hand = true,
        resource = "animation/ddon_reborn/coh_ice_control/ice_blast_disc.motlist",
        release = 34, end_frame = 138, feet_per_tick = 3, damage_fraction = 0.14,
    },
}
