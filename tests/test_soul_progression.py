"""Exercise the Testing-only Soul Sanctum extension without changing Stable."""
from pathlib import Path
import unittest

try:
    from lupa.luajit21 import LuaRuntime
except ImportError:
    LuaRuntime = None


class SoulProgressionTests(unittest.TestCase):
    @unittest.skipUnless(LuaRuntime, "requires LuaJIT via lupa")
    def test_progression_snapshot(self):
        root = Path(__file__).resolve().parents[1]
        module = root / "channels/testing/payload/addons/vanacore/soulspire_core/modules/character.lua"
        lua = LuaRuntime()
        lua.globals().Character = lua.execute(module.read_text(encoding="utf-8"))
        lua.execute("""
            local c = Character.new()
            c.player_info.main_job = 1
            c:observe_progression(1, '175175242575318942')
            assert(c.progression[1] == 'Lv.75 MAX')
            assert(c.progression[2] == 'Lv.42  |  5x EXP to Lv.75')
            assert(c.progression[3] == 'Lv.18  |  9x EXP to Lv.42')
            c:observe_progression(2, nil)
            assert(c.progression[1] == 'Lv.75 MAX')
            for _, raw in ipairs({'175','176175','110275','199999','a10x75','120110'}) do
                c:observe_progression(1, raw)
                assert(c.progression == nil)
            end
        """)
