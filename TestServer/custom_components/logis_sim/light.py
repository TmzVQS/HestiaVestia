from homeassistant.components.light import ColorMode, LightEntity

from . import device


async def async_setup_entry(hass, entry, add):
    items = [Bulb("Ampoule salon", "salon"), Bulb("Ampoule chambre", "chambre")]
    for i in items:
        i._attr_device_info = device(i._attr_unique_id)
    add(items)


class Bulb(LightEntity):
    _attr_should_poll = False
    _attr_supported_color_modes = {ColorMode.RGB, ColorMode.COLOR_TEMP}  # comme l'extension Xiaomi Home
    _attr_min_color_temp_kelvin = 1700
    _attr_max_color_temp_kelvin = 6500

    def __init__(self, name, uid):
        self._attr_name = name
        self._attr_unique_id = f"sim_bulb_{uid}"
        self._attr_is_on = False
        self._attr_brightness = 200
        self._attr_color_mode = ColorMode.COLOR_TEMP
        self._attr_color_temp_kelvin = 3000
        self._attr_rgb_color = None

    async def async_turn_on(self, **kw):
        self._attr_is_on = True
        if "brightness" in kw:
            self._attr_brightness = kw["brightness"]
        if "color_temp_kelvin" in kw:
            self._attr_color_mode, self._attr_color_temp_kelvin = ColorMode.COLOR_TEMP, kw["color_temp_kelvin"]
        if "rgb_color" in kw:
            self._attr_color_mode, self._attr_rgb_color = ColorMode.RGB, kw["rgb_color"]
        self.async_write_ha_state()

    async def async_turn_off(self, **kw):
        self._attr_is_on = False
        self.async_write_ha_state()
