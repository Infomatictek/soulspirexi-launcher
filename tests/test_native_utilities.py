"""Run each optional entry point alone with synthetic packets and game state."""
import json
from pathlib import Path
import struct
import unittest

try:
    from lupa.luajit21 import LuaRuntime
except ImportError:
    LuaRuntime = None

ROOT = Path(__file__).resolve().parents[1]
BASE = ROOT / "channels/testing/payload/addons/vanacore"
NAMES = ("check", "guide", "status", "meter", "loadouts")
MOB = 0x01003001

HOST = r"""
events, lines, sent, now, stance, soul, target, zoning = {}, {}, {}, 1, 0, 1, 42, false
function emit(name, ...) if events[name] then return events[name](...) end end
function chat(cmd) return emit('command',{command=cmd}) end
function packet(id, data, injected, blocked)
    return emit('packet_in',{id=id,data=data,size=#data,injected=injected,blocked=blocked})
end
function log(text) lines[#lines+1]=text end
function frame()
    lines={}
    emit('present')
    return table.concat(lines,'|')
end
eq, bag = {}, {capacity=5}
for i=0,15 do eq[i]={container=0,index=0} end
function item(id, augment) return {id=id,extra=string.rep(string.char(augment),24),count=1} end
eq[4].index=1
bag[1]=item(500,0)
bag[2]=item(500,1)
local function noop() end
local draw={AddText=function(_,p,c,s) log(s) end,AddRectFilled=noop}
local ui={SetNextWindowPos=noop, SetNextWindowSize=noop, Begin=function() return true end,
    End=noop,Text=log,TextWrapped=log,TextColored=function(c,s) log(s) end,
    GetBackgroundDrawList=function() return draw end, CalcTextSize=function(s) return #s*7,14 end,
    GetTextLineHeightWithSpacing=function() return 18 end, Button=noop,SmallButton=noop,
    InputText=noop,SameLine=noop,Separator=noop,ProgressBar=noop}
vana={
    imgui=ui, ui={screen=function() return 1920,1080 end},
    settings={register=function(o)
        store={data=o.defaults,ready=true,save=function() return true end}
        return store end},
    events={on=function(k,f) assert(not events[k],k) events[k]=f end},
    chat={write=log}, encoding={from_shift_jis=function(s) return s end},
    time={clock=function() return now end},
    packets={inject=function(incoming,id,data)
        assert(not incoming and id==0x051 and #data==72) sent[#sent+1]=data end},
    soulspire={identity=function() return {known=true,character_id=100,job=1,branch=soul} end},
    gamedata={status_effects={[2]={name='Sleep'}},item_stats=function(slot) return {mods={STR=5}} end},
    game={
        self=function() return 100,22,1,75,0,0,stance end,
        pet=function() return nil end,
        party=function() return {members={{id=100,name='A',active=true},{id=200,name='B',active=true}}} end,
        zoning=function() return zoning end,
        target=function() return {active=target>0,index=target,id=target==42 and 0x01003001 or 222} end,
        entity=function(i)
            if i==42 or i==43 then return {name='Crab',id=i==42 and 0x01003001 or 222,is_monster=true,
                hpp=73,valid_target=true,target_index=0,distance_yalms=5.2} end end,
        equipment=function() return eq end,
        item=function(id) return {name='Helmet',level=20,slots=16,jobs=2} end,
        container=function(id) if id==0 then return bag end end
    }
}
"""


def action(actor=100, seq=1, message=67):
    # Synthetic two-target action. The first result carries both extra and
    # reflected damage. The second target's heal must never count as damage.
    value = offset = 0

    def append(n, width):
        nonlocal offset, value
        value |= n << offset
        offset += width

    append(seq << 16, 40)
    append(actor, 32)
    append(2, 6)
    append(1 << 4, 72)
    for target, msg, amount in ((MOB, message, 91), (222, 7, 5000)):
        append(target, 32)
        append(1, 4)
        append(0, 27)
        append(amount, 17)
        append(msg, 10)
        append(0, 31)
        if target == MOB:
            append(1, 1)
            append(0, 10)
            append(9, 17)
            append(163, 10)
            append(1, 1)
            append(0, 10)
            append(20, 14)
            append(44, 10)
        else:
            append(0, 2)
    return value.to_bytes((offset+31)//32*4, "little")


class Packaging(unittest.TestCase):
    def test_separate_entries(self):
        manifest = json.loads((ROOT / "channels/testing/manifest.json").read_text())
        files = {e["targetPath"]: e for e in manifest["files"]}
        for name in NAMES:
            stem = "soulspire_" + name
            for file in [stem+".lua", "README.md"]:
                self.assertEqual(files[f"vanacore/{stem}/{file}"]["sourcePath"],
                                 (BASE / stem / file).relative_to(ROOT).as_posix())
            source = (BASE / stem / (stem+".lua")).read_text()
            for forbidden in ("AshitaCore", "ashita.", "require('ffi')", "d3d8", "addons/ashita", ".dll"):
                self.assertNotIn(forbidden, source)


@unittest.skipUnless(LuaRuntime, "Requires LuaJIT via lupa")
class Utilities(unittest.TestCase):
    def load(self, name):
        stem = "soulspire_" + name
        self.lua = LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute(HOST)
        self.g = self.lua.globals()
        self.g.addon = self.lua.table(path=str(BASE / stem))
        self.lua.execute((BASE / stem / (stem+".lua")).read_text())
        self.assertEqual(self.g.addon.name, stem)

    def test_check_own_results_and_hidden(self):
        self.load("check")
        for msg, actor, index in ((249,100,42),(170,200,42),(171,100,43),(174,100,42),(178,100,42)):
            data = struct.pack("<IIIIIIHH",0,actor,MOB,16,65,index << 16,msg,0)
            self.g.packet(0x029,data,True)
            self.g.packet(0x029,data[:-1])
            self.assertFalse(self.g.packet(0x029,data))
        self.assertEqual(len(self.g.lines),2)
        self.assertIn("Lv 16   EVA even   DEF even",self.g.lines[1])
        self.assertIn("EVA low   DEF low",self.g.lines[2])

    def test_guide_without_checker(self):
        self.load("guide")
        data=struct.pack("<I4sBBBBIBBH",0,b"SSFG",1,15,18,3,MOB,129,0,42)
        self.g.packet(0x1FE,data[:-1])
        self.assertNotIn("Links",self.g.frame())
        self.assertTrue(self.g.packet(0x1FE,data))
        self.assertIn("Aggressive  /  Links  /  Lv 15-18|Weak to Fire, Dark",self.g.frame())
        self.g.target=43
        self.assertNotIn("Links",self.g.frame())
        self.g.target=42
        self.g.packet(0x029,struct.pack("<IIIIIIHH",0,100,MOB,0,0,42<<16,249,0))
        self.assertIn("Impossible to gauge",self.g.frame())
        self.assertNotIn("Weak to",self.g.frame())
        self.g.emit("zone_change")
        self.assertIn("/check",self.g.frame())
        self.g.chat("/md")
        self.assertEqual(self.g.frame(),"")

    def test_status_counts_down_and_clears(self):
        self.load("status")
        for tag in (b"SSKE",b"OXKE"):
            packet=struct.pack("<I4sBBBBIHHIHHI",0,tag,1,1,2,0,MOB,2,2,2500,24,815,0xffffffff)
            self.g.packet(0x1FE,packet[:-2])
            self.assertNotIn("Sleep",self.g.frame())
            self.g.packet(0x1FE,packet)
            self.assertIn("HP  73%|Sleep 3s     Tactical Breach",self.g.frame())
            self.g.now+=3
            self.assertEqual(self.g.frame(),"HP  73%|Tactical Breach")
            self.g.packet(0x1FE,struct.pack("<I4sBBBBI",0,tag,1,2,0,0,MOB))
            self.assertEqual(self.g.frame(),"HP  73%")
        self.g.packet(0x1FE,packet)
        self.g.now+=8
        self.assertEqual(self.g.frame(),"HP  73%")
        self.g.chat("/ke")
        self.assertEqual(self.g.frame(),"")

    def test_party_damage_replay_and_reset(self):
        self.load("meter")
        for size in range(0,len(action())-4):
            self.g.packet(0x028,action()[:size])
        self.g.packet(0x028,action(999))
        self.g.packet(0x028,action(),False,True)
        self.assertIn("Waiting",self.g.frame())
        self.g.packet(0x028,action())
        self.g.packet(0x028,action())
        self.g.now=5
        self.g.packet(0x028,action(200,2,1))
        self.assertIn("200 damage   50.0 DPS",self.g.frame())
        self.assertIn("1 crits",self.g.frame())
        self.g.chat("/metrics pause")
        self.g.packet(0x028,action(200,3))
        self.assertIn("200 damage",self.g.frame())
        self.g.chat("/metrics resume")
        self.g.now=40
        self.g.packet(0x028,action(200,4))
        self.assertIn("100 damage",self.g.frame())
        self.g.emit("logout")
        self.assertIn("Waiting",self.g.frame())

    def test_loadouts_augment_identity_and_stance(self):
        self.load("loadouts")
        self.lua.execute("""
            assert(chat('/og save idle'))
            eq[4].index=2
            bag[1]=nil
            chat('/og equip idle')
            assert(#sent==0 and lines[#lines]:find('Missing exact'))
            bag[3]=item(500,0)
            chat('/og equip idle')
            assert(#sent==1 and sent[1]:byte(5)==1 and sent[1]:sub(9,12)==string.char(3,4,0,0))
            soul=2
            chat('/og equip idle')
            assert(#sent==1)
            soul=1
            chat('/og auto on')
            frame()
            now=3
            frame()
            assert(#sent==2)
            emit('zone_out')
            now=4
            frame()
            assert(#sent==2)
            chat('/og build melee')
            assert(frame():find('Helmet') and #sent==2)
            zoning=true
            chat('/og equip idle')
            assert(#sent==2)
        """)
