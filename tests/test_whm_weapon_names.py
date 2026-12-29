"""Run the same macro assertions as the packaged client check in launcher CI."""
from pathlib import Path
import unittest

try:
    from lupa.luajit21 import LuaRuntime
except ImportError:
    LuaRuntime = None


@unittest.skipUnless(LuaRuntime, "LuaJIT 2.1 via lupa required")
class WeaponNamesTests(unittest.TestCase):
    def test_fixed_technique_commands_and_logs(self):
        script = Path(__file__).with_name("whm_weapon_names.lua").resolve()
        core = script.parents[1] / "channels/testing/payload/addons/vanacore/soulspire_core"
        lua = LuaRuntime()
        lua.globals().arg = lua.table_from([".", core.as_posix() + "/"])
        lua.execute("""
            local resources = {}
            for id = 1, 216 do
                resources[id] = {en = 'Retail Strike ' .. id}
            end
            package.loaded['windower.res.weapon_skills'] = resources
            local spells = {}
            for id = 1, 895 do spells[id] = {en = 'Retail Spell ' .. id} end
            package.loaded['windower.res.spells'] = spells
        """)
        lua.execute(script.read_text(encoding="utf-8"))
