"""Appareils simulés pour tester HestiaVestia (mêmes entités et attributs que les vraies intégrations)."""
from homeassistant.helpers.device_registry import DeviceInfo

from .robot import register

DOMAIN = "logis_sim"
PLATFORMS = ["light", "fan", "vacuum", "sensor", "binary_sensor", "camera", "switch", "select", "number"]
DEVICES = {
    "salon": ("Ampoule salon", "Yeelight", "yeelink.light.color3"),
    "chambre": ("Ampoule chambre", "Yeelight", "yeelink.light.color3"),
    "purifier": ("Mi Air Purifier 3H", "Xiaomi", "zhimi.airpurifier.mb3"),
    "fan": ("Ventilateur", "Xiaomi", "dmaker.fan.p9"),
    "vacuum": ("Robot Vacuum S10+", "Dreame", "dreame.vacuum.r2211o"),
    "occ": ("Présence salon", "Test", "occupancy"),
}
OWNER = {"sim_bulb_salon": "salon", "sim_bulb_chambre": "chambre", "sim_fan": "fan", "sim_occ": "occ",
         "sim_vacuum": "vacuum", "sim_vbat": "vacuum", "sim_brush": "vacuum", "sim_map": "vacuum"}


def device(uid):
    k = OWNER.get(uid, "purifier")
    name, maker, model = DEVICES[k]
    return DeviceInfo(identifiers={(DOMAIN, k)}, name=name, manufacturer=maker, model=model)


async def async_setup_entry(hass, entry):
    hass.data[DOMAIN] = {}

    register(hass, DOMAIN)
    await hass.config_entries.async_forward_entry_setups(entry, PLATFORMS)
    return True


async def async_unload_entry(hass, entry):
    return await hass.config_entries.async_unload_platforms(entry, PLATFORMS)
