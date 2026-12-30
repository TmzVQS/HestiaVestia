from homeassistant.components.binary_sensor import BinarySensorDeviceClass, BinarySensorEntity

from . import device


async def async_setup_entry(hass, entry, add):
    b = BinarySensorEntity()
    b._attr_name, b._attr_unique_id, b._attr_is_on = "Présence salon", "sim_occ", False
    b._attr_device_class = BinarySensorDeviceClass.OCCUPANCY
    b._attr_should_poll = False
    items = [b]
    for i in items:
        i._attr_device_info = device(i._attr_unique_id)
    add(items)
