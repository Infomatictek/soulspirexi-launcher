"""Cross-check the actual VanaCore guide index, native labels and unlock tables."""
import json
from pathlib import Path
import shutil
import subprocess
import unittest


CORE = Path(__file__).resolve().parents[1] / "channels/testing/payload/addons/vanacore/soulspire_core"


def rows(name):
    for line in (CORE / "data" / name).read_text(encoding="utf8").splitlines():
        if line.strip() and not line.startswith("#"):
            yield line.split("\t")


class TestingKits(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.souls = json.loads((CORE / "cache/souls.json").read_bytes())["souls"]
        cls.entries = json.loads((CORE / "cache/abilities.json").read_bytes())["entries"]
        cls.ids = {s["id"] for s in cls.souls}

    def test_level_30_menu_and_chain(self):
        try:
            from lupa.luajit21 import LuaRuntime
        except ImportError:
            self.skipTest("LuaJIT via lupa required")
        lua = LuaRuntime()
        lua.globals().core = CORE.as_posix()
        visible, chain = lua.execute("""
            local identity = {active=function() return {known=true,job=3,branch=3} end}
            local actions = dofile(core..'/core/actions.lua').new('', identity)
            local hud = dofile(core..'/soulhud/soulhud_layout.lua')
            return function(id, level) return actions:check_visibility(2, id, level) end,
                   function(level, stage)
                       return hud.build('astromancer', {level=level,element=1,stage=stage,continuation=0}).pips
                   end
        """)
        intercessor = {e["actionId"]: e["unlockLevel"] for e in self.entries
                       if e["soulId"] == "whm_support" and e["kind"] == "ability"}
        self.assertEqual(intercessor[551], 30)
        for action, level in intercessor.items():
            self.assertEqual(visible(action, level - 1), "hide", action)
            self.assertEqual(visible(action, level), "show", action)
        self.assertEqual(chain(29, 4).max, 4)
        self.assertIn("NEXT Supernova", chain(29, 4).right)
        for level in range(30, 36):
            self.assertEqual(visible(551, level), "show")
            self.assertEqual(chain(level, 4).max, 5)
            self.assertIn("NEXT Solar Flare", chain(level, 4).right)
            self.assertEqual(chain(level, 5).cur, 5)

    def test_milestone_help(self):
        highlights = {s["id"]: " ".join(s["highlights"]) for s in self.souls}
        self.assertIn("Stage V spells join the chain at level 30", highlights["blm_dps"])
        self.assertIn("Starfall unlocks at 60", highlights["blm_dps"])
        self.assertIn("Ni @ Lv30", highlights["nin_dps"])
        self.assertIn("Runic Sever (Lv50", highlights["run_dps"])
        tips = (CORE / "soulhud/soulhud_tips.lua").read_text(encoding="utf8")
        self.assertIn("Ni (Lv30, 3 clones)", tips)
        self.assertIn("Ni at Lv30", tips)
        guides = (CORE / "data/soul_guides.lua").read_text(encoding="utf8")
        for key in ("war_support", "war_dps", "war_tank"):
            guide = guides.split(f'key = "{key}"', 1)[1].split("} },", 1)[0]
            if key == "war_support":
                self.assertIn("from Lv. 10", guide)
                self.assertIn("levels 20, 40, 50 and 75", guide)
            else:
                self.assertIn("Lv. 10, 20, 40, 50, and 75", guide)

    def test_every_character_reference_is_current_and_scoped(self):
        self.assertEqual(len({s["id"] for s in self.souls}), 66)
        self.assertEqual(len({e["id"] for e in self.entries}), len(self.entries))
        self.assertEqual({s["id"] for s in self.souls}, {e["soulId"] for e in self.entries})
        for soul in self.souls:
            sid = soul["id"]
            owned = [e for e in self.entries if e["soulId"] == sid]
            with self.subTest(soul=sid):
                self.assertEqual(len({(e["kind"], e["name"]) for e in owned}), len(owned))
                for e in owned:
                    self.assertEqual(e["jobKey"], soul["jobKey"], e["id"])
                    self.assertGreaterEqual(e["unlockLevel"], soul["reqLevel"], e["id"])
                    self.assertIn(e["unlockLevel"], (10, 20, 30, 40, 50, 60, 70, 75), e["id"])
                    self.assertTrue(e["name"].strip() and e["description"].strip())
                for kind in ("ability", "spell", "trait"):
                    self.assertEqual(soul[kind + "Ids"], [e["id"] for e in owned if e["kind"] == kind])

    def test_native_rows_match_guide_and_server_level_policy(self):
        index = {}
        for e in self.entries:
            if "actionId" in e:
                kind = "ability" if e["kind"] == "trait" else e["kind"]
                key = (e["soulId"], kind, e["actionId"])
                self.assertNotIn(key, index)
                index[key] = e
        levels = {}
        for alias, kind, number, level, rule in rows("visibility.tsv"):
            self.assertIn(alias, self.ids)
            key = (alias, kind, int(number))
            self.assertNotIn(key, levels)
            if rule == "unlock" and 10 <= int(level) < 75:
                self.assertEqual(int(level) % 10, 0, key)
            levels[key] = int(level) if rule == "unlock" else None
        seen = set()
        for alias, kind, number, name, help_text, *_ in rows("soul_actions.tsv"):
            self.assertIn(alias, self.ids)
            key = (alias, kind, int(number))
            self.assertNotIn(key, seen)
            seen.add(key)
            self.assertEqual(index[key]["name"], name, key)
            self.assertTrue(help_text.strip(), key)
            # Intercessor projects its unlocked ability carriers on the server.
            if key[:2] == ("dnc_dps", "weaponskill") and 241 <= key[2] <= 252:
                self.assertNotIn(key, levels)
                self.assertIn("Main chakram", help_text)
                self.assertNotIn("talent", help_text.lower())
                self.assertEqual(index[key]["description"], help_text)
            elif key not in levels:
                self.assertEqual(key[:2], ("whm_support", "ability"))
                self.assertLess(key[2], 1536)
            else:
                self.assertEqual(index[key]["unlockLevel"], levels[key], key)

        self.assertEqual({n for sid, kind, n in seen if sid == "dnc_dps" and kind == "weaponskill"},
                         set(range(241, 253)))

    def test_spellbooks_and_reworked_kits(self):
        books = json.loads((CORE / "data/soul-dynamic-spellbooks.json").read_bytes())["spellbooks"]
        for book in books:
            spells = [(e["actionId"], e["name"], e["unlockLevel"]) for e in self.entries
                      if e["soulId"] == book["soulId"] and e["kind"] == "spell"]
            self.assertEqual(spells, [(x["spellId"], x["name"], x["unlockLevel"]) for x in book["spells"]])
        abilities = {e["name"] for e in self.entries if e["soulId"] == "blm_tank" and e["kind"] == "ability"}
        self.assertEqual(abilities, {"Fight", "Heel", "Leave", "Sic", "Stay"})
        goe = {e["name"]: e["unlockLevel"] for e in self.entries
               if e["soulId"] == "blm_dps" and e["kind"] == "spell"}
        self.assertEqual(len(goe), 56)
        self.assertEqual([goe[x] for x in ("Supernova", "Solar Flare", "Starfall", "World Ender")], [10, 30, 60, 75])
        for sid, obsolete in (("war_support", "Battle Cadence"), ("blm_dps", "Ancient Invocation"),
                              ("blm_support", "Conduit Link"), ("war_tank", "Impaling Thrust")):
            self.assertNotIn(obsolete, str(next(s for s in self.souls if s["id"] == sid)))

    def test_thorn_guide_fallback_only_when_spellbook_missing(self):
        lua = shutil.which("luajit") or shutil.which("lua")
        if not lua:
            self.skipTest("Lua interpreter unavailable")
        subprocess.run([lua, "-e", """
            local guide = require('modules.soul_guide').open('rdm_tank', 'RDM')
            guide.reference = true
            assert(table.concat(guide:paragraphs(), ' '):find('Thorn Magic by level'))
            guide.service = { get_abilities_for_soul = function() return {
                {kind='spell', name='Briar Mantle', description='Ready', unlockLevel=10}
            } end }
            local lines = guide:paragraphs()
            assert(#lines == 2 and lines[1]:find('Briar Mantle'))
        """], cwd=CORE, check=True)

    def test_hud_aliases_expanded_decks_and_compact_updates(self):
        lua = shutil.which("luajit") or shutil.which("lua")
        if not lua:
            self.skipTest("Lua interpreter unavailable")
        subprocess.run([lua, "-e", """
            local tips = dofile('soulhud/soulhud_tips.lua')
            local layout = dofile('soulhud/soulhud_layout.lua')
            local roster = require('data.soul_guides')
            local guide = require('modules.soul_guide')
            local registry = require('core.soul_registry_generated')
            assert(#roster == 66)
            for i, row in ipairs(roster) do
                assert(guide.open(row.id).index == i)
                assert(guide.open(row.key).index == i)
                assert(layout.hasBespoke(registry.resolve(row.id).internalKey), row.key)
                for _, part in ipairs({'bar', 'pips'}) do
                    assert(tips.element(registry.resolve(row.id).internalKey, part, {kv={}}), row.key)
                end
            end
            assert(roster[guide.open('pld_tank').index].name == 'Martyr')
            local defs = {}
            for _, file in ipairs({'cor_flintlock','cor_gambler','dnc_mirage_sentinel','ox_effect_souls'}) do
                dofile('soulhud/souls/' .. file .. '.lua')({registerSoul=function(d) defs[d.key]=d end})
            end
            assert(defs.miragesentinel.branchId==3 and defs.miragesentinel.jobId==19)
            assert(defs.spartan.resources[1].timerKey=='brace_rem')
            local shot = defs.flintlock.resources[2]
            assert(shot.type=='timer' and shot.recastId==195 and shot.duration==10)
            local byId = {}
            for i, res in ipairs(defs.gambler.resources) do
                byId[res.id] = res
                if i <= 3 then
                    assert(res.visibleWhen and not res.visibleWhen(res, {remaining=0}))
                    assert(res.visibleWhen(res, {remaining=7}))
                end
            end
            assert(byId.advantage_active.timerKey=='adv_rem' and byId.advantage_active.duration==30)
            assert(byId.house_debt.timerKey=='debt_rem' and byId.deck_manip.duration==10)
            assert(byId.deck_manip.format({current=1, remaining=8}):find('3-6',1,true))
            assert(byId.quick_draw.chargeTime==12 and byId.quick_draw.maxCharges==2)
            assert(byId.snake_eye.duration==20 and byId.random_deal.duration==35)
            assert(defs.flintlock.resources[3].timerKey=='chamber_rem')
            local bridge = require('core.soulhud_bridge').new('', '')
            local function decode(key, fields)
                bridge:_apply_hud_payload(key,registry.resolve(key).jobId,true,{h1=fields,eq1='v'},1)
                assert(bridge.state.kv.eq1=='v')
                return bridge.state.kv
            end
            local c=decode('blm_support','1,crisis,2,3,hostile_cast,4,5,6,7,15,8,9,1')
            assert(c.trans_rem=='15' and c.enemy_kind=='hostile_cast')
            local a=decode('blm_dps','30,2,-50,200,1200,1080,1200,6,10,22,4,7,90')
            assert(a.rb_granted=='1080' and a.we_bonus=='22' and a.aether_cd=='90')
            assert(decode('war_dps','2,3,4,1,6,7,8,9,10,11,12,13').due_rem=='13')
            assert(decode('blm_tank','1,wight,,90,0,0,0,1,2,3,4').thrall_hpp=='90')
            bridge:_apply_hud_payload('blm_support',4,true,{trans_rem='5'},2)
            assert(bridge.state.kv.trans_rem=='5' and not bridge.state.kv.enemy_kind)
        """], cwd=CORE, check=True)
