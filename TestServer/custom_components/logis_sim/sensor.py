from homeassistant.components.sensor import SensorDeviceClass as D, SensorEntity, SensorStateClass

from . import device


async def async_setup_entry(hass, entry, add):
    items = [
        S("Mi Air Purifier 3H PM2.5", "pm25", 9, "µg/m³", D.PM25),
        S("Mi Air Purifier 3H Humidity", "hum", 47, "%", D.HUMIDITY),
        S("Mi Air Purifier 3H Temperature", "temp", 20.6, "°C", D.TEMPERATURE),
        S("Mi Air Purifier 3H Filter life remaining", "filter", 12, "%", None),
        S("Robot Vacuum S10+ Battery", "vbat", 88, "%", D.BATTERY),
        S("Robot Vacuum S10+ Main brush left", "brush", 61, "%", None),
    ]
    for i in items:
        i._attr_device_info = device(i._attr_unique_id)
    add(items)


class S(SensorEntity):
    _attr_should_poll = False
    _attr_state_class = SensorStateClass.MEASUREMENT

    def __init__(self, name, uid, v, unit, dc):
        self._attr_name, self._attr_unique_id = name, f"sim_{uid}"
        self._attr_native_value, self._attr_native_unit_of_measurement, self._attr_device_class = v, unit, dc
