import voluptuous as vol
from homeassistant.config_entries import ConfigFlow
from homeassistant.helpers.selector import SelectSelector, SelectSelectorConfig, TextSelector, TextSelectorConfig


class Flow(ConfigFlow, domain="logis_sim"):
    VERSION = 1

    async def async_step_user(self, user_input=None):
        errors = {}
        if user_input is not None:
            if user_input["token"] == "bon":
                return self.async_create_entry(title="Maison simulée", data=user_input)
            errors["token"] = "invalid_auth"
        return self.async_show_form(step_id="user", errors=errors, data_schema=vol.Schema({
            vol.Required("host", default="192.168.1.50"): str,
            vol.Required("token"): TextSelector(TextSelectorConfig(type="password")),
            vol.Optional("region", default="de"): SelectSelector(SelectSelectorConfig(options=["cn", "de", "us"])),
            vol.Optional("local", default=True): bool,
        }))
