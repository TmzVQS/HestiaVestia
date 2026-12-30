from homeassistant.components.vacuum import StateVacuumEntity, VacuumActivity as A, VacuumEntityFeature as F
from . import DOMAIN, device


async def async_setup_entry(hass, entry, add):
    v = Vac()
    hass.data[DOMAIN]["vacuum"] = v
    items = [v]
    for i in items:
        i._attr_device_info = device(i._attr_unique_id)
    add(items)


class Vac(StateVacuumEntity):
    _attr_should_poll = False
    _attr_name = "Robot Vacuum S10+"
    _attr_unique_id = "sim_vacuum"
    _attr_supported_features = F.START | F.PAUSE | F.STOP | F.RETURN_HOME | F.FAN_SPEED | F.LOCATE | F.STATE
    _attr_fan_speed_list = ["Silent", "Standard", "Strong", "Turbo"]
    _attr_fan_speed = "Standard"
    _attr_activity = A.DOCKED

    async def _set(self, a):
        self._attr_activity = a
        self.async_write_ha_state()

    async def async_start(self):
        await self._set(A.CLEANING)

    async def async_pause(self):
        await self._set(A.PAUSED)

    async def async_stop(self, **kw):
        await self._set(A.IDLE)

    async def async_return_to_base(self, **kw):
        await self._set(A.RETURNING)

    async def async_locate(self, **kw):
        pass

    async def async_set_fan_speed(self, fan_speed, **kw):
        self._attr_fan_speed = fan_speed
        self.async_write_ha_state()
