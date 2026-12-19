"""Exercise the Testing spell name bridge in VanaCore's Lua dialect."""
import json
from pathlib import Path
import struct
import unittest

try:
    from lupa.luajit21 import LuaRuntime
except ImportError:
    LuaRuntime = None

CORE = Path(__file__).resolve().parents[1] / "channels/testing/payload/addons/vanacore/soulspire_core"


@unittest.skipUnless(LuaRuntime, "LuaJIT 2.1 via lupa required")
class SpellNamesTests(unittest.TestCase):
    def setUp(self):
        lua = LuaRuntime(encoding="latin-1")
        self.lua = lua
        self.g = lua.globals()
        lua.execute("""
            enabled,echoes,character = true,true,"Qagalka"
            handlers = {}
            actions, hidden, spells = {},{[166]=true},{}
            package.loaded['windower.res.spells'] = spells
            active = {known=true, job=3, branch=3, effective_level=10}
            labels = {}
            package.loaded['windower.res.job_abilities'] = {
                [31]={en="Berserk"}, [83]={en="Convert"}, [84]={en="Accomplice"},
                [249]={en="Innin"}, [255]={en="Divine Emblem"},
            }
            vana = {
                events={on=function(name,fn) handlers[name]=fn end},
                soulspire = {
                    enabled=function() return enabled end,
                    companions_enabled=function() return echoes end,
                    identity=function() return active end,
                    lookup_action=function(k,id)
                        if k==2 then return labels[id] and {name=labels[id]} end
                        assert(k==1)
                        if actions[id] and (id<896 or echoes) then return {name=actions[id]} end
                    end,
                    decide_visibility=function(_,id) return hidden[id] and 'hide' or 'show' end,
                    search_actions=function(query)
                        local list = {}
                        for id in pairs(actions) do
                            if id<896 and actions[id]:lower():find(query:lower(),1,true) then
                                table.insert(list,{kind=1,id=id})
                            end
                        end
                        return list
                    end,
                },
                game = {
                    self=function() return 5,102 end,
                    entity_by_id=function(id) assert(id==5); return {name=character} end,
                },
            }
        """)
        for line in (CORE / 'data/soul_actions.tsv').read_text().splitlines():
            if line.startswith('valkyrie\tability\t'):
                _, _, action_id, name, *_ = line.split('\t')
                self.g.labels[int(action_id)] = name
            if line.startswith('channeler\tspell\t'):
                _, _, spell_id, name, *_ = line.split('\t')
                self.g.actions[int(spell_id)] = name
        rows = json.loads((CORE / 'data/soul-companions.json').read_text())['companions']
        for row in rows:
            self.g.actions[row['spellId']] = row['displayName'].replace('ū', ' ')  # native sanitize_ascii
        # Use the actual English name slots shipped by the launcher for
        # the resource-table fixture (including punctuation and spaces).
        dat = (CORE.parents[5] / 'dat-overlay/ROM/181/73.DAT').read_bytes()
        header, _, stride, _, count = struct.unpack_from('<5I', dat, 24)
        for spell_id in range(count):
            pos = header + spell_id * stride
            offset = struct.unpack_from('<I', dat, pos+4)[0]
            name = dat[pos+offset+28:pos+stride].split(b'\0')[0].decode('latin-1')
            self.g.spells[spell_id] = lua.table(en=name)
        self.names = lua.execute((CORE / 'core/spell_names.lua').read_bytes())
        self.names.register()

    def transform(self, fn, text, mode=56, **flags):
        event = self.lua.table(message_modified=text, mode=mode, **flags)
        self.assertIsNone(fn(event))
        return event.message_modified

    def test_intercessor_menu_actions_use_local_names_in_combat(self):
        incoming = self.g.handlers.text_in
        for donor, label in [('Convert', 'Offer 30%'), ('Berserk', 'Divine Covenant'),
                             ('Divine Emblem', 'Return to Actions'), ('Innin', 'Establish')]:
            self.assertEqual(self.transform(incoming, f'Qagalka uses {donor}.'), f'Qagalka uses {label}.')
        self.assertEqual(self.transform(incoming, 'You use Accomplice on Ally.'),
                         'You use Confirm Pledge on Ally.')
        prefix, suffix = '\x7f\xfcQagalka\x7f\xfb uses \x1e\x03', '\x1e\x01.'
        self.assertEqual(self.transform(incoming, prefix+'Convert'+suffix), prefix+'Offer 30%'+suffix)

    def test_rewrite_only_the_ability_in_a_multiline_log_entry(self):
        incoming = self.g.handlers.text_in
        self.g.character = 'Convert'
        for sep in (' ', '\n', '\r\n'):
            tail = '.' + sep + 'No effect on Convert.'
            self.assertEqual(self.transform(incoming, 'Convert uses Convert'+tail, mode=101),
                             'Convert uses Offer 30%'+tail)
        self.g.enabled = False
        text = 'Convert uses Convert.'
        self.assertEqual(self.transform(incoming, text, mode=101), text)

    def test_ability_names_do_not_cross_jobs_or_actors(self):
        incoming = self.names.incoming
        msg = 'Qagalka uses Convert.'
        for text in ('Party uses Convert.', 'Qagalka uses Provoke.', 'Qagalka says Qagalka uses Convert.'):
            self.assertEqual(self.transform(incoming, text), text)
        for kw in ({'mode': 1}, {'mode': 200}, {'mode': 212}, {'mode': 214}, {'injected': True}, {'blocked': True}):
            self.assertEqual(self.transform(incoming, msg, **kw), msg)
        for key, wrong in [('job', 5), ('branch', 1), ('effective_level', 9), ('known', False)]:
            prev = self.g.active[key]
            self.g.active[key] = wrong
            self.assertEqual(self.transform(incoming, msg), msg)
            self.g.active[key] = prev
        self.lua.execute('vana.soulspire.identity = nil')
        self.assertEqual(self.transform(incoming, msg), msg)

    def test_registered_callbacks_and_partial_client(self):
        self.assertEqual(self.transform(self.g.handlers.text_out, '/ma "Martyr" <me>', mode=2),
                         '/ma "Shikaree Z" <me>')
        self.assertEqual(self.transform(self.g.handlers.text_in, 'Qagalka casts Thunder II.'),
                         'Qagalka casts Arcane Torrent.')
        self.lua.execute('handlers = {}; vana.soulspire.lookup_action = nil')
        self.names.register()
        self.assertEqual(list(self.g.handlers), [])

    def test_hidden_spell_and_actor_name_collision(self):
        hidden = 'Qagalka cannot cast Thunder III.'
        self.assertEqual(self.transform(self.names.incoming, hidden), hidden)
        self.g.hidden[166] = False
        self.assertEqual(self.transform(self.names.incoming, hidden), 'Qagalka cannot cast Arcane Cascade.')
        self.g.character = 'Aspir'
        prefix = "\x1e\x02\x1f\x01\x7f\xfcAspir\x7f\xfb's \x1e\x03"
        suffix = "\x1e\x01 has no effect on the hare."
        self.assertEqual(self.transform(self.names.incoming, prefix + 'Aspir' + suffix),
                         prefix + 'Aether Siphon' + suffix)

    def test_party_echo_casts_resolve_against_the_caster_only(self):
        self.lua.execute("""
            roster = {
                {active=true, name="Onyx", id=15728641},
                {active=true, name="Devereaux", id=15728642},
                {active=true, name="Player", id=542},
            }
            vana.game.party=function() return {members=roster} end
            vana.soulspire.echo_spell_name=function(id,spell,name)
                if id==15728641 and name=="Onyx" and spell==205 then return "Supernova" end
                if id==15728643 and name=="Onyx2" and spell==205 then return "Supernova" end
                if id==15728642 and name=="Devereaux" then
                    return ({[577]="Razor Heel", [597]="Briar Hammer"})[spell]
                end
            end
        """)
        for caster, spell, label in (("Onyx", 205, "Supernova"), ("Devereaux", 577, "Razor Heel"),
                                     ("Devereaux", 597, "Briar Hammer")):
            retail = self.g.spells[spell].en
            for line in (f"{caster} starts casting {retail} on the Goblin.",
                         f"{caster} casts {retail}.",
                         f"{caster}'s {retail} has no effect on the Goblin."):
                self.assertEqual(self.transform(self.names.incoming, line), line.replace(retail, label))
        for who in ("Player", "Onyx", "The Goblin"):
            line = f"{who} casts Thunder."
            self.assertEqual(self.transform(self.names.incoming, line), line)
        line = "Onyx casts Flare II."
        self.lua.execute('roster[4]={active=true, name="Onyx", id=99}')
        self.assertEqual(self.transform(self.names.incoming, line), line)
        self.lua.execute('roster[4]={active=true, name="Onyx2", id=15728643}')
        self.assertEqual(self.transform(self.names.incoming, "Onyx2 casts Flare II."), "Onyx2 casts Supernova.")
        self.assertEqual(self.transform(self.names.incoming, "Onyx3 casts Flare II."), "Onyx3 casts Flare II.")
        self.lua.execute('roster[4]=nil; roster[1].active=false')
        self.assertEqual(self.transform(self.names.incoming, line), line)

    def test_echo_and_static_spell_macros(self):
        for cmd, expected in (
            ('/ma "Martyr" <me>', '/ma "Shikaree Z" <me>'),
            ('/magic Bishop <me> <wait 5>', '/magic "Curilla" <me> <wait 5>'),
            (' /MA  "arcane torrent" <stnpc>', ' /MA  "Thunder II" <stnpc>'),
            ('/ma "Aether Siphon" <t>', '/ma "Aspir" <t>'),
        ):
            self.assertEqual(self.transform(self.names.outgoing, cmd, injected=True), expected)
        self.g.echoes = False
        cmd = '/ma "Bishop" <me>'
        self.assertEqual(self.transform(self.names.outgoing, cmd), cmd)

    def test_all_echo_ids_round_trip_through_menu(self):
        for spell_id in range(896, 962):
            name = self.g.actions[spell_id]
            self.assertTrue(name)
            retail = self.g.spells[spell_id].en
            self.assertEqual(self.transform(self.names.outgoing, f'/ma "{name}" <me>'),
                             f'/ma "{retail}" <me>')
            self.assertEqual(self.transform(self.names.incoming, f'Qagalka casts {retail}.'),
                             f'Qagalka casts {name}.')

    def test_preserve_retail_locked_ambiguous_unrelated_and_malformed_commands(self):
        for cmd in ('/ma "Thunder" <t>', '/ma "Curilla" <me>', '/ma "Arcane Cascade" <t>',
                    '/ma "Martyr <me>', '/ja "Martyr" <me>', '/ma "Martyr"X <me>',
                    '/p /ma Bishop <me>', '/ma "Unknown" <me>', '/ma "Mart" <me>'):
            self.assertEqual(self.transform(self.names.outgoing, cmd), cmd)
        cmd = '/ma "Bishop" <me>'
        self.assertEqual(self.transform(self.names.outgoing, cmd, blocked=True), cmd)
        self.g.actions[915] = "Bishop"
        self.assertEqual(self.transform(self.names.outgoing, cmd), cmd)

    def test_local_cast_field_only_and_live_soul_change(self):
        for before, after in (
            ('Qagalka casts Thunder. The hare takes 20 points of damage.',
             'Qagalka casts Conduit Bolt. The hare takes 20 points of damage.'),
            ('Qagalka starts casting Thunder II on the Steppe Hare.',
             'Qagalka starts casting Arcane Torrent on the Steppe Hare.'),
            ('\x7f\xfcQagalka\x7f\xfb casts \x1e\x02Haste\x1e\x01.\nQagalka gains the effect of Haste.',
             '\x7f\xfcQagalka\x7f\xfb casts \x1e\x02Accelerate\x1e\x01.\nQagalka gains the effect of Haste.'),
            ('Qagalka casts D. Shantotto.', f'Qagalka casts {self.g.actions[934]}.'),
            ('You cannot use Curilla in this area.', 'You cannot use Bishop in this area.'),
            ('Thunder II cannot be cast on the hare.', 'Arcane Torrent cannot be cast on the hare.'),
            ('Qagalka cannot cast Curilla.', 'Qagalka cannot cast Bishop.'),
            ("Qagalka's Aspir has no effect on the hare.", "Qagalka's Aether Siphon has no effect on the hare."),
        ):
            self.assertEqual(self.transform(self.names.incoming, before, mode=0x10038), after)
        self.g.actions[164] = 'Static Spark'
        self.assertEqual(self.transform(self.names.incoming, 'Qagalka casts Thunder.'),
                         'Qagalka casts Static Spark.')

    def test_range_error_preserves_native_line_break_or_split_line(self):
        for prefix in ('Hare is out of range.\n', 'Hare is out of range.\x07', ''):
            with self.subTest(prefix=prefix):
                self.assertEqual(self.transform(self.names.incoming, prefix + 'Unable to cast Aspir.', mode=123),
                                 prefix + 'Unable to cast Aether Siphon.')

    def test_exclude_other_casters_statuses_and_player_text(self):
        for msg in ('Dhira casts Haste.', 'The Orcish Mesmerizer casts Thunder.',
                    'Qagalka gains the effect of Haste.', 'Qagalka casts Thunder IV.'):
            self.assertEqual(self.transform(self.names.incoming, msg), msg)
        msg = 'Qagalka casts Haste.'
        for mode in (1, 4, 9, 11, 13, 14, 15, 211, 214, 222):
            self.assertEqual(self.transform(self.names.incoming, msg, mode), msg)
        self.assertEqual(self.transform(self.names.incoming, msg, injected=True), msg)
        self.g.enabled = False
        self.assertEqual(self.transform(self.names.incoming, msg), msg)
