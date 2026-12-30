"""Carte au format de l'intégration dreame_vacuum : image + rooms + calibration_points."""
import io
from PIL import Image, ImageDraw
from homeassistant.components.camera import Camera

ROOMS = {  # mm, repère du robot (y vers le haut)
    1: ("Living Room", 0, 0, 5200, 4200, (122, 178, 214)),
    2: ("Kitchen", 5200, 0, 8200, 2900, (240, 190, 120)),
    3: ("Bedroom", 0, 4200, 4000, 7600, (178, 160, 220)),
    4: ("Bathroom", 4000, 4200, 6000, 6400, (140, 205, 180)),
}
W, H, S = 900, 840, 0.1


def px(x, y):
    return x * S + 40, H - 40 - y * S

from . import device


async def async_setup_entry(hass, entry, add):
    items = [MapCam()]
    for i in items:
        i._attr_device_info = device(i._attr_unique_id)
    add(items)


class MapCam(Camera):
    _attr_name = "Robot Vacuum S10+ Map"
    _attr_unique_id = "sim_map"

    async def async_camera_image(self, width=None, height=None):
        im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        d = ImageDraw.Draw(im)
        for _, x0, y0, x1, y1, c in ROOMS.values():
            (a, b), (e, f) = px(x0, y1), px(x1, y0)
            d.rectangle([a, b, e, f], fill=c + (255,), outline=(70, 80, 95, 255), width=5)
        o = io.BytesIO()
        im.save(o, "PNG")
        return o.getvalue()

    def __init__(self):
        super().__init__()
        self.content_type = "image/png"

    @property
    def extra_state_attributes(self):
        return {
            "rooms": {i: {"x0": x0, "y0": y0, "x1": x1, "y1": y1, "room_id": i, "name": n, "x": (x0 + x1) // 2, "y": (y0 + y1) // 2}
                      for i, (n, x0, y0, x1, y1, _) in ROOMS.items()},
            "vacuum_position": {"x": 600, "y": 500, "a": 0},
            "charger_position": {"x": 300, "y": 300, "a": 90},
            "calibration_points": [{"vacuum": {"x": x, "y": y}, "map": dict(zip("xy", px(x, y)))} for x, y in ((0, 0), (1000, 0), (0, 1000))],
        }
