from homeassistant.components.fan import FanEntity, FanEntityFeature as F

from . import device


async def async_setup_entry(hass, entry, add):
    items = [
        SimFan("Mi Air Purifier 3H", "purifier", ["Auto", "Nuit", "Manuel", "Mode"], F.PRESET_MODE | F.SET_SPEED, 3),
        SimFan("Ventilateur", "fan", ["Straight Wind", "Natural Wind"], F.PRESET_MODE | F.SET_SPEED | F.OSCILLATE, 4),
    ]
    for i in items:
        i._attr_device_info = device(i._attr_unique_id)
    add(items)


class SimFan(FanEntity):
    _attr_should_poll = False

    def __init__(self, name, uid, presets, feats, speeds):
        self._attr_name, self._attr_unique_id = name, f"sim_{uid}"
        self._attr_preset_modes = presets
        self._attr_supported_features = feats | F.TURN_ON | F.TURN_OFF
        self._attr_speed_count = speeds
        self._attr_percentage = 0
        self._attr_preset_mode = None
        if feats & F.OSCILLATE:
            self._attr_oscillating = False
        self._on = False

    @property
    def is_on(self):
        return self._on

    async def async_turn_on(self, percentage=None, preset_mode=None, **kw):
        self._on = True
        self._attr_percentage = percentage or self._attr_percentage or 33
        if preset_mode:
            self._attr_preset_mode = preset_mode
        self.async_write_ha_state()

    async def async_turn_off(self, **kw):
        self._on = False
        self.async_write_ha_state()

    async def async_set_percentage(self, percentage):
        # Le vrai purificateur quitte « Manuel » pour « Mode » (trois vitesses) dès qu'il reçoit un pourcentage.
        self._attr_percentage, self._on, self._attr_preset_mode = percentage, percentage > 0, "Mode" if "Mode" in self._attr_preset_modes else self._attr_preset_mode
        self.async_write_ha_state()

    async def async_set_preset_mode(self, preset_mode):
        self._attr_preset_mode = preset_mode  # comme le vrai : ne l'allume pas
        self.async_write_ha_state()

    async def async_oscillate(self, oscillating):
        self._attr_oscillating = oscillating
        self.async_write_ha_state()
