from pathlib import Path
import shutil
import subprocess
import unittest


class ProvocateurHUD(unittest.TestCase):
    def test_native_and_legacy_payloads(self):
        root = Path(__file__).resolve().parents[1] / 'tools/eight_souls/soulhud'
        script = """
            local hud = dofile(root .. '/soulhud_layout.lua')
            local tips = dofile(root .. '/soulhud_tips.lua')
            local function show(data) return hud.build('minstrel', data) end
            assert(show({minne=1}).pips.label == 'Hymns')
            local v = {notes='4', iron_aria_rem='8'}
            local panel = show(v)
            assert(panel.pips.cur == 4 and panel.pips.max == 4 and panel.bar.cur == 8)
            v.notes, v.guard_rem, v.min_cd = '0', '6', '9'
            panel = show(v)
            assert(panel.pips.right == 'PAEON' and panel.bar.label == 'Captive Audience')
            v.pae_cd = 15
            assert(show(v).pips.right == 'RECHARGING')
            v.mambo = 1
            assert(show(v).pips.right == 'MAMBO')
            assert(#tips.element('minstrel', 'pips', {kv=v}) >= 5)
            assert(#tips.element('minstrel', 'bar', {kv=v}) >= 5)
            v.shadows = 3
            assert(show(v).pips.right == 'SHADOWS')
            for _, part in ipairs({'pips', 'bar'}) do
                assert(#tips.element('minstrel', part, {kv={minne=1}}) >= 5)
                assert(#tips.element('huntsman', part, {kv={pet_id=1}}) >= 5)
            end
        """
        if shutil.which('luajit'):
            subprocess.run(['luajit', '-e', f"root = '{root}'", '-'], input=script, text=True, check=True)
        else:
            try:
                from lupa.luajit21 import LuaRuntime
            except ImportError:
                self.skipTest('Needs LuaJIT or lupa')
            lua = LuaRuntime()
            lua.globals().root = str(root)
            lua.execute(script)
