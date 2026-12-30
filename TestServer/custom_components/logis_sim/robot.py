"""Commandes du robot, avec les mêmes contrôles que l'extension Dreame Vacuum 2.0.5."""
import voluptuous as vol
import homeassistant.helpers.config_validation as cv
from homeassistant.exceptions import HomeAssistantError

I = vol.Coerce(int)
BOX, TURNED = vol.ExactSequence([I] * 4), vol.ExactSequence([I] * 5)
MANY = vol.Any(I, [I])
AREAS = vol.Any(vol.All(list, [BOX]), vol.All(list, [TURNED]))
TUNE = {vol.Optional("repeats"): MANY, vol.Optional("suction_level"): MANY, vol.Optional("water_volume"): MANY}
SERVICES = {
    "vacuum_clean_segment": {vol.Required("segments"): MANY, **TUNE},
    "vacuum_clean_zone": {vol.Required("zone"): vol.Any([BOX], BOX), **TUNE},
    "vacuum_rename_segment": {vol.Required("segment_id"): cv.positive_int, vol.Required("segment_name"): cv.string},
    "vacuum_merge_segments": {vol.Optional("map_id"): cv.positive_int, vol.Required("segments"): vol.All([I])},
    "vacuum_split_segments": {vol.Optional("map_id"): cv.positive_int, vol.Required("segment"): vol.All(I), vol.Required("line"): vol.All(list, BOX)},
    "vacuum_set_restricted_zone": {vol.Optional("walls"): vol.All(list, [BOX]), vol.Optional("zones"): AREAS, vol.Optional("no_mops"): AREAS},
    "vacuum_set_cleaning_sequence": {vol.Required("cleaning_sequence"): cv.ensure_list},
    "vacuum_rename_map": {vol.Required("map_id"): cv.positive_int, vol.Required("map_name"): cv.string},
    "vacuum_delete_map": {vol.Optional("map_id"): cv.positive_int},
    "vacuum_restore_map": {vol.Required("recovery_map_index"): cv.positive_int, vol.Optional("map_id"): cv.positive_int},
    "vacuum_save_temporary_map": {}, "vacuum_discard_temporary_map": {}, "vacuum_replace_temporary_map": {vol.Optional("map_id"): cv.positive_int},
    "vacuum_remote_control_move_step": {vol.Required("velocity"): vol.All(I, vol.Clamp(min=-600, max=600)), vol.Required("rotation"): vol.All(I, vol.Clamp(min=-360, max=360)), vol.Optional("prompt"): cv.boolean},
}


def register(hass, domain):
    async def run(call):
        data = {k: v for k, v in call.data.items() if k != "entity_id"}
        store = hass.data[domain]
        cam, vac = store["map"], store["vacuum"]
        store.setdefault("calls", []).append(call.service)
        if call.service in ("vacuum_clean_segment", "vacuum_clean_zone"):
            for z in data.get("zone", []):
                if abs(z[0] - z[2]) <= 100 or abs(z[1] - z[3]) <= 100:
                    raise HomeAssistantError("Zone trop petite")
            await vac.async_start()
        elif call.service == "vacuum_rename_segment":
            cam.names[data["segment_id"]] = data["segment_name"]
        elif call.service == "vacuum_set_restricted_zone":
            cam.zones = data
        elif call.service == "vacuum_merge_segments":
            cam.gone.add(data["segments"][1])
        elif call.service == "vacuum_restore_map":
            cam.names, cam.gone, cam.zones = {}, set(), {"zones": [[6000, 500, 7000, 1500]]}
        cam.last = {"service": call.service, "data": {k: list(v) if isinstance(v, (list, tuple)) else v for k, v in data.items()}}
        cam.async_write_ha_state()

    for name, fields in SERVICES.items():
        hass.services.async_register("dreame_vacuum", name, run, vol.Schema({vol.Required("entity_id"): cv.entity_ids, **fields}))
