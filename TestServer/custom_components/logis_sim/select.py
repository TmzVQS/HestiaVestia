from homeassistant.components.select import SelectEntity

from . import device


async def async_setup_entry(hass, entry, add):
    items = [Led()]
    for i in items:
        i._attr_device_info = device(i._attr_unique_id)
    add(items)


class Led(SelectEntity):
    _attr_should_poll = False
    _attr_name = "Mi Air Purifier 3H LED brightness"
    _attr_unique_id = "sim_led"
    _attr_options = ["bright", "dim", "off"]
    _attr_current_option = "dim"

    async def async_select_option(self, option):
        self._attr_current_option = option
        self.async_write_ha_state()
