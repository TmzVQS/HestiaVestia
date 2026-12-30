from homeassistant.components.switch import SwitchEntity

from . import device


async def async_setup_entry(hass, entry, add):
    items = [Lock()]
    for i in items:
        i._attr_device_info = device(i._attr_unique_id)
    add(items)


class Lock(SwitchEntity):
    _attr_should_poll = False
    _attr_name = "Mi Air Purifier 3H Child lock"
    _attr_unique_id = "sim_lock"
    _attr_is_on = False

    async def async_turn_on(self, **kw):
        self._attr_is_on = True
        self.async_write_ha_state()

    async def async_turn_off(self, **kw):
        self._attr_is_on = False
        self.async_write_ha_state()
