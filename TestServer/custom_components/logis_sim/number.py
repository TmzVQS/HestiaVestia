from homeassistant.components.number import NumberEntity

from . import device


async def async_setup_entry(hass, entry, add):
    add([FineSpeed()])


class FineSpeed(NumberEntity):
    """Vitesse fine du purificateur (0 à 14), utilisée en mode « Manuel »."""
    _attr_should_poll = False
    _attr_name, _attr_unique_id = "Mi Air Purifier 3H favorite-fan-level", "sim_favorite_fan_level"
    _attr_native_min_value, _attr_native_max_value, _attr_native_step, _attr_native_value = 0, 14, 1, 5
    _attr_device_info = device("sim_favorite_fan_level")

    async def async_set_native_value(self, value):
        self._attr_native_value = int(value)
        self.async_write_ha_state()
