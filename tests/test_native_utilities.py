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
NAMES = ("check", "guide", "status", "meter", "loadouts", "levels")
MOB = 0x01003001

HOST = r"""
events, lines, sent, now, stance, soul, target, zoning = {}, {}, {}, 1, 0, 1, 42, false
function emit(name, ...) if events[name] then return events[name](...) end end
function chat(cmd) return emit('command',{command=cmd}) end
function packet(id, data, injected, blocked)
    return emit('packet_in',{id=id,data=data,size=#data,injected=injected,blocked=blocked})
end
function outgoing(data,injected,blocked,modified)
    return emit('packet_out',{id=0x01a,data=data,size=#data,injected=injected,blocked=blocked,data_modified=modified})
end
function log(text) lines[#lines+1]=text end
widgets, clearSight = {}, true
local function createBox(options)
    assert(options.visible==false,'a world widget was created on screen')
    options.width=options.width or #(options.text or '')*8
    function options:destroy() self.visible=false self.destroyed=true end
    widgets[#widgets+1]=options
    return options
end
function frame()
    lines={}
    emit('present')
    for _,box in ipairs(widgets) do
        if box.visible then
            assert(not box.destroyed and box.attached and box.attached.walls==true)
            if box.text then log((box.text:gsub('\n','|'))) end
        end
    end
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
    world={
        visible=function(a,b,c)
            assert(a==5 and b==7 and c==-3.5)
            return clearSight
        end,
        attach=function(box,index,options)
            assert(not box.visible and options.walls==true)
            box.attached=options
            box.index=index
        end,
        update=function(box,options)
            assert(box.attached)
            for key,value in pairs(options) do box.attached[key]=value end
        end,
    },
    gameui={hidden=function(k) assert(k=='nameplates') return namesHidden end},
    config={get=function(section,key,default)
        assert(section=='graphics' and key=='nameplates.hidemonsters')
        reads=(reads or 0)+1
        return monstersHidden or default
    end},
    imgui=ui, ui={interface_hidden=function() return uiHidden or false end,rect=createBox,text=createBox,screen=function() return 1920,1080 end},
    settings={register=function(o)
        store={data=o.defaults,ready=true,save=function() return true end}
        return store end},
    events={on=function(k,f) assert(not events[k],k) events[k]=f end},
    chat={write=log}, encoding={from_shift_jis=function(s) return s end},
    time={clock=function() return now end},
    packets={inject=function(incoming,id,data)
        assert(not incoming and ((id==0x051 and #data==72) or (id==0x01A and #data==28)))
        if fail==id then return false end
        sent[#sent+1]=data end},
    soulspire={identity=function() return {known=true,character_id=100,job=1,branch=soul} end},
    gamedata={status_effects={[2]={name='Sleep'}},item_stats=function(slot) return {mods={STR=5}} end},
    game={
        self=function() return 100,22,1,level or 75,subjob or 0,0,stance,42,500,50,200,60,50 end,
        player=function() return {su_level=1,buffs={33}} end,
        entity_by_id=function() return {race=1} end,
        pet=function() return nil end,
        party=function() return {members={{id=100,name='A',active=true},{id=200,name='B',active=true}}} end,
        zoning=function() return zoning end,
        target=function() return {active=target>0,index=target,id=target==42 and 0x01003001 or 222} end,
        entity=function(i)
            if i==42 or i==43 then return {name='Crab',index=i,x=5,y=7,z=-3,name_x=100,name_top=200,name_bottom=216,id=i==42 and 0x01003001 or 222,is_monster=true,
                hpp=73,valid_target=true,target_index=0,distance_yalms=5.2} end end,
        equipment=function() return eq end,
        item=function(id) return {name='Helmet',level=20,slots=mask or (id==800 and 24576 or 16),jobs=2,races=510} end,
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

    def sight(self, blocked=False):
        self.g.packet(0x1FE,self.levels_packet([(MOB,42,75,4)]),False,blocked)

    def test_check_own_results_and_hidden(self):
        self.load("check")
        self.sight()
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
        self.sight()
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
        self.assertEqual(self.g.frame(),"")
        self.sight()
        self.assertIn("/check",self.g.frame())
        self.g.chat("/md")
        self.assertEqual(self.g.frame(),"")

    def test_status_counts_down_and_clears(self):
        self.load("status")
        self.sight()
        for tag in (b"SSKE",b"OXKE"):
            packet=struct.pack("<I4sBBBBIHHIHHI",0,tag,1,1,2,0,MOB,2,2,2500,24,815,0xffffffff)
            self.g.packet(0x1FE,packet[:-2])
            self.assertNotIn("Sleep",self.g.frame())
            self.g.packet(0x1FE,packet)
            self.assertIn("HP  73%|Sleep 3s     Tactical Breach",self.g.frame())
            self.g.now+=3
            self.sight()
            self.assertEqual(self.g.frame(),"HP  73%|Tactical Breach")
            self.g.packet(0x1FE,struct.pack("<I4sBBBBI",0,tag,1,2,0,0,MOB))
            self.assertEqual(self.g.frame(),"HP  73%")
        self.g.packet(0x1FE,packet)
        self.g.now+=8
        self.sight()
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
            assert(frame():find('Head  Helmet') and #sent==2)
            zoning=true
            chat('/og equip idle')
            assert(#sent==2)
        """)

    def test_armor_slot_labels_and_client_item_layouts(self):
        self.load("loadouts")
        self.lua.execute("""
            local labels = {'Head','Body','Hands','Legs','Feet','Neck','Waist','Left ear','Right ear','Left ring','Right ring','Back'}
            eq[4].index=0
            for _, width in ipairs({24,28}) do
                for i, label in ipairs(labels) do
                    local slot=i+3
                    mask=2^slot
                    bag[1]=item(500,0)
                    bag[1].extra=string.rep('a',width-1)..'b'
                    eq[slot].index=1
                    chat('/og save test')
                    eq[slot].index=0
                    bag[3],bag[1]=bag[1],nil
                    bag[2].extra=string.rep('a',width)
                    chat('/og equip test')
                    assert(sent[#sent]:sub(9,12)==string.char(3,slot,0,0))
                    bag[3]=nil
                    local n=#sent
                    chat('/og equip test')
                    assert(#sent==n and lines[#lines]:find('Missing exact item for '..label..'%.'))
                end
            end
        """)

    def test_ring_pair_and_missing_item_are_atomic(self):
        self.load("loadouts")
        self.lua.execute("""
            bag[3],bag[4]=item(800,2),item(800,2)
            eq[13].index,eq[14].index=3,4
            chat('/og save pair')
            eq[4].index,eq[13].index=0,0
            bag[3]=nil
            chat('/og equip pair')
            assert(#sent==0)
            bag[3]=item(800,2)
            chat('/og equip pair')
            assert(#sent==1 and sent[1]:byte(5)==2)
            assert(sent[1]:sub(9,16)==string.char(1,4,0,0,3,13,0,0))
        """)

    def test_optimizer_scores_combined_caps_sets_augments_and_filters(self):
        self.load("loadouts")
        self.lua.execute("""
            bag.capacity=13
            for i=1,12 do bag[i]=item(i,0) end
            local bonuses={{items={2,4},least=2,most=2,bonuses={STR={30}}}}
            vana.game.item=function(id)
                return {name='gear'..id,level=id==5 and 80 or 30,slots=(id==3 or id==4) and 32 or 16,
                    jobs=id==6 and 4 or 2, races=id==7 and 4 or 2, superior_level=id==8 and 2 or 0}
            end
            vana.gamedata.items={[9]={rslot=1}}
            eq[0].index=10
            vana.gamedata.item_stats=function(item)
                local id=item.id
                if id==10 then return {mods={HASTE_GEAR=2500}} end
                if id==1 then return {mods={HASTE_GEAR=100}} end
                if id==2 or id==4 then return {mods={},sets=bonuses,augments={DEX=3}} end
                if id==3 then return {mods={STR=12}} end
                if id==11 then return {mods={STR=1},latents={{condition=0,param=40,value=100,mod='STR'}}} end
                if id==12 then return {mods={},latents={{condition=13,param=33,value=20,mod='STR'}}} end
                return {mods={STR=900}}
            end
            chat('/og build melee')
            local output=frame()
            assert(output:find('161.00 suggested') and output:find('Head  gear2') and output:find('Body  gear4'),output)
            chat('/og savebuild precast')
            assert(#sent==0)
            chat('/og equip precast')
            assert(sent[1]:sub(9,16)==string.char(2,4,0,0,4,5,0,0))
            bag[4]=nil
            chat('/og build melee')
            assert(frame():find('Head  gear12'))
            level=25
            chat('/og apply')
            assert(#sent==1 and lines[#lines]:find('fresh'))
        """)

    def test_storage_is_preview_only_and_search_yields(self):
        self.load("loadouts")
        self.lua.execute("""
            bag.capacity=81
            for i=1,80 do bag[i]=item(800,i) end
            eq[4].index=0
            vana.game.container=function(id)
                if id==0 then return bag end
                if id==1 then return {capacity=2,item(500,1)} end
            end
            chat('/og upgrades melee')
            assert(frame():find('Scoring'))
            for i=1,120 do frame() end
            assert(frame():find('bag 1'))
            chat('/og apply')
            chat('/og savebuild idle')
            chat('/og equip idle')
            assert(#sent==0)
            chat('/og build melee')
            for i=1,120 do frame() end
            chat('/og apply')
            assert(#sent==1 and sent[1]:byte(5)==2 and sent[1]:byte(9)~=sent[1]:byte(13))
        """)

    @staticmethod
    def request(kind=3, number=12):
        return struct.pack("<IIHHI12x", 0, MOB, 42, kind, number)

    def result(self, kind, number, actor=100, target=MOB, param=12):
        bits = (actor<<40 | 1<<72 | kind<<82 | number<<86 | target<<150 | 1<<182 | param<<213)
        self.g.packet(0x028, bits.to_bytes(36,"little"))

    def setup_actions(self):
        self.load("loadouts")
        self.lua.execute("""
            bag[3]=item(500,2)
            eq[4].index=2
            for _,name in ipairs({'precast','weaponskill','ability','ranged'}) do chat('/og save '..name) end
            eq[4].index=3
            chat('/og save midcast_12')
            eq[4].index=1
        """)
        self.assertFalse(self.g.outgoing(self.request()))
        self.g.chat("/og auto on")
        self.g.frame()

    def test_cast_order_confirmation_and_restore_before_gear_echo(self):
        self.setup_actions()
        cast=self.request()
        for ignored in ((cast,True),(cast,False,True),(cast,False,False,cast[::-1]),(cast[:-1],)):
            self.assertFalse(self.g.outgoing(*ignored))
        self.assertTrue(self.g.outgoing(cast))
        self.assertFalse(self.g.outgoing(cast))
        self.lua.execute("assert(#sent==2 and sent[1]:byte(9)==2 and #sent[2]==28)")
        self.assertEqual(self.g.sent[2].encode(),cast)
        self.result(8,0x6163,actor=99)
        self.result(8,0x6163,param=13)
        self.result(8,0x6163,target=123)
        self.assertEqual(len(self.g.sent),2)
        self.result(8,0x6163)
        self.result(8,0x6163)
        self.result(4,11)
        self.lua.execute("assert(#sent==3 and sent[3]:byte(9)==3)")
        self.result(4,12)
        self.result(4,12)
        self.lua.execute("assert(#sent==4 and sent[4]:byte(9)==1)")

    def test_action_finish_interrupt_failure_and_missing_confirmation(self):
        for kind,cat,arg in ((3,8,0x7073),(7,3,12),(9,6,12),(16,2,0)):
            with self.subTest(kind=kind):
                self.setup_actions()
                self.assertTrue(self.g.outgoing(self.request(kind)))
                self.lua.execute("eq[4].index=2")
                self.result(cat,arg)
                self.lua.execute("assert(#sent==3 and sent[3]:byte(9)==1)")
                self.g.now=5
                self.assertIn("Unconfirmed",self.g.frame())
                self.g.now=20
                self.assertNotIn("Unconfirmed",self.g.frame())
                self.assertEqual(len(self.g.sent),3)
        self.setup_actions()
        self.g.outgoing(self.request())
        self.g.packet(0x029,struct.pack("<IIIIIIHH",0,100,MOB,0,0,0,18,0))
        self.assertEqual(len(self.g.sent),3)

    def test_timeout_unequips_originally_empty_slot_and_stops_on_zone(self):
        self.setup_actions()
        self.lua.execute("eq[4].index=0")
        self.assertTrue(self.g.outgoing(self.request()))
        self.g.now=9
        self.assertIn("timed out",self.g.frame())
        self.lua.execute("assert(#sent==3 and sent[3]:sub(9,12)==string.char(0,4,0,0))")
        self.assertTrue(self.g.outgoing(self.request()))
        self.g.emit("zone_out")
        self.result(4,12)
        self.g.now=35
        self.g.frame()
        self.assertEqual(len(self.g.sent),5)

    def test_fail_open_and_disarm(self):
        self.setup_actions()
        self.g.fail=0x051
        self.assertFalse(self.g.outgoing(self.request()))
        self.g.fail=None
        self.lua.execute("bag[2]=nil")
        self.assertFalse(self.g.outgoing(self.request()))
        self.assertEqual(len(self.g.sent),0)
        self.lua.execute("bag[2]=item(500,1)")
        self.g.fail=0x01a
        self.assertFalse(self.g.outgoing(self.request()))
        self.assertEqual(len(self.g.sent),1)
        self.result(4,12)
        self.assertEqual(len(self.g.sent),2)
        self.g.chat("/og dress")
        self.assertFalse(self.g.outgoing(self.request()))
        self.g.chat("/og auto on")
        self.g.soul=2
        self.assertFalse(self.g.outgoing(self.request()))
        self.assertEqual(len(self.g.sent),2)

    def load_minimal_client(self):
        def numeric_keys(pairs):
            return {int(k) if k.isdigit() else k: v for k, v in pairs}

        self.lua = LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute(HOST)
        self.g = self.lua.globals()
        folder = BASE / "soulspire_loadouts"
        self.g.addon = self.lua.table(path=str(folder))
        self.g.decode = lambda text: self.lua.table_from(
            json.loads(text, object_pairs_hook=numeric_keys), recursive=True)
        self.lua.execute("vana.json={decode=decode}; vana.gamedata=nil")
        self.lua.execute((folder/"soulspire_loadouts.lua").read_text())

    def test_minimal_client_uses_packaged_stats_without_native_catalog(self):
        self.load_minimal_client()
        self.lua.execute("""
            bag[1]=item(12448,0)
            bag[2]=item(16092,0)
            bag[2].extra=string.char(2,0,25,8)..string.rep(string.char(0),24)
            chat('/og build melee')
            local view=frame()
            assert(view:find('27.00 suggested') and view:find('ATT 2'),view)
            chat('/og apply')
            assert(#sent==1 and sent[1]:byte(9)==2)
        """)

    def test_server_haste_rules_and_fast_cast_limit(self):
        self.load("loadouts")
        self.lua.execute("""
            bag[3]=item(501,0)
            eq[0].index=3
            vana.gamedata.item_stats=function(piece)
            if piece.id==501 then return {mods={HASTE_GEAR=2500,FASTCAST=80}} end
            if piece.extra:byte(1)==1 then return {mods={HASTE_GEAR=300,FASTCAST=20}} end
            return {mods={MP=50}}
            end
            chat('/og build melee')
            assert(frame():find('140.00 suggested'))
            chat('/og build precast')
            assert(frame():find('805.00 suggested'))
            chat('/og apply')
            assert(#sent==0)
        """)

    def test_stale_interrupt_cannot_end_another_spell(self):
        self.setup_actions()
        self.assertTrue(self.g.outgoing(self.request()))
        self.result(8, 0x7073, target=100, param=13)
        self.assertEqual(len(self.g.sent), 2)
        self.result(8, 0x6163)
        self.assertEqual(len(self.g.sent), 3)
        self.result(8, 0x7073, target=100)
        self.lua.execute("assert(#sent==4 and sent[4]:byte(9)==1)")

    def test_back_to_back_and_stance_fallback(self):
        self.setup_actions()
        self.lua.execute("""
            bag[4]=item(500,3)
            eq[4].index=4
            chat('/og save engaged')
            eq[4].index=1
        """)
        for cycle in range(100):
            self.assertTrue(self.g.outgoing(self.request()))
            self.g.stance=1
            self.result(4,12)
        self.lua.execute("""
            assert(#sent==300)
            for i=1,#sent,3 do
                assert(sent[i]:byte(9)==2 and #sent[i+1]==28 and sent[i+2]:byte(9)==4)
            end
            eq[4].index=4
            now=5
            assert(not frame():find('Unconfirmed'))
            emit('packet_out',{id=0x050})
        """)
        self.assertFalse(self.g.outgoing(self.request()))

    def test_crossed_rings_release_later_slot_before_moving(self):
        self.load("loadouts")
        self.lua.execute("""
            bag[3],bag[4]=item(800,2),item(800,3)
            eq[13].index,eq[14].index=3,4
            chat('/og save rings')
            eq[13].index,eq[14].index=4,3
            chat('/og equip rings')
            assert(#sent==1 and sent[1]:byte(5)==3)
            assert(sent[1]:sub(9,20)==string.char(0,14,0,0,3,13,0,0,4,14,0,0))
        """)

    def test_reapply_precast_when_previous_restore_is_in_flight(self):
        self.setup_actions()
        self.assertTrue(self.g.outgoing(self.request()))
        self.lua.execute("eq[4].index=2")
        self.result(4,12)
        self.assertTrue(self.g.outgoing(self.request()))
        self.result(4,12)
        self.lua.execute("assert(#sent==6 and sent[4]:byte(9)==2 and sent[6]:byte(9)==1)")

    def test_ability_completion_categories_and_mismatched_id(self):
        for category in (3, 6, 14, 15):
            with self.subTest(category=category):
                self.setup_actions()
                self.assertTrue(self.g.outgoing(self.request(9, 66)))
                self.result(category, 67)
                self.assertEqual(len(self.g.sent), 2)
                self.result(category, 66)
                self.lua.execute("assert(#sent==3 and sent[3]:byte(9)==1)")
                self.assertTrue(self.g.outgoing(self.request(7, 22)))

    def test_rejection_requires_matching_actor_and_target(self):
        for message in (5, 78, 217, 328):
            self.setup_actions()
            self.assertTrue(self.g.outgoing(self.request()))
            for actor, target in ((101, MOB), (100, MOB+1), (100, MOB)):
                self.g.packet(0x029, struct.pack("<IIIIIIHH",0,actor,target,0,0,0,message,0))
                self.assertEqual(len(self.g.sent), 3 if (actor,target)==(100,MOB) else 2)

    def test_packaged_defending_ring_and_combined_basis_point_caps(self):
        self.load_minimal_client()
        self.lua.execute("""
            eq[4].index=0
            eq[13].index=1
            bag[1]=item(13566,0)
            bag[2]=item(13566,0)
            mask=24576
            chat('/og build defense')
            local output=frame()
            assert(output:find('100.00 worn   200.00 suggested'),output)
        """)
        self.load("loadouts")
        self.lua.execute("""
            vana.gamedata.item_stats=function(piece)
                if piece.extra:byte(1)==0 then return {mods={DMG=-4000,DMGPHYS=-2000}} end
                return {mods={DMG=-6000}}
            end
            chat('/og build defense')
            local output=frame()
            assert(output:find('450.00 worn   500.00 suggested'),output)
        """)

    def test_cloak_clears_helmet_and_restores_it_after_action(self):
        self.load_minimal_client()
        self.lua.execute("""
            bag[1],bag[2]=item(12448,0),item(13748,0)
            vana.game.item=function(id)
                local cloak=id==13748
                return {name=cloak and 'Cloak' or 'Helm',slots=cloak and 32 or 16,jobs=2,level=20}
            end
            chat('/og build healing')
            local output=frame()
            assert(output:find('Head  Clear') and output:find('Body  Cloak'),output)
            chat('/og savebuild precast')
            chat('/og auto on')
            frame()
        """)
        self.assertTrue(self.g.outgoing(self.request()))
        self.lua.execute("assert(sent[1]:sub(9,16)==string.char(0,4,0,0,2,5,0,0))")
        self.result(4,12)
        self.lua.execute("assert(sent[3]:sub(9,16)==string.char(0,5,0,0,1,4,0,0))")

    def test_covered_later_slots_and_protected_weapon_keys(self):
        self.load("loadouts")
        self.lua.execute("""
            eq[4].index=0
            bag[1],bag[2]=item(700,0),item(701,0)
            eq[6].index=1
            vana.gamedata.items={[701]={rslot=64}}
            vana.game.item=function(id)
                return {name='Set',slots=id==700 and 64 or 32,jobs=2,level=20}
            end
            vana.gamedata.item_stats=function(piece) return {mods={STR=piece.id==701 and 10 or 1}} end
            chat('/og build melee')
            assert(frame():find('Hands  Clear'))
            chat('/og apply')
            assert(sent[1]:sub(9,16)==string.char(0,6,0,0,2,5,0,0))
            chat('/og save test')
            store.data.loadouts['100-1-1'].test[0]='bad'
            chat('/og equip test')
            assert(#sent==1 and lines[#lines]:find('Invalid armor slot'))
        """)

    def setup_levels(self):
        self.load("levels")
        self.lua.execute("""
            local entity=vana.game.entity
            x=100
            vana.game.entity=function(i)
                local mob=entity(i)
                if mob then
                    mob.name_x,mob.name_top,mob.name_bottom=x,200,216
                    if dead then mob.hpp=0 end
                    if newId then mob.id=newId end
                end
                return mob
            end
        """)

    @staticmethod
    def levels_packet(rows, owner=100, level=75, page=0):
        header=struct.pack("<I4sBBBBI",0,b"SSML",1,level,len(rows),page,owner)
        return header+b"".join(struct.pack("<IHBB",*row) for row in rows)

    @staticmethod
    def threat_packet(rank=7, reason=2, xp=4250, mob=MOB, page=0, owner=100):
        return struct.pack("<I4sBBBBIIHBBI",0,b"SSML",2,75,1,page,owner,mob,42,rank,reason,xp)

    def test_party_threat_supplements_sight_only_and_expires_with_it(self):
        self.setup_levels()
        self.g.target=42
        send=lambda data: self.g.packet(0x1FE,data)
        send(self.threat_packet())
        self.assertEqual(self.g.frame(),"")
        self.sight()
        for bad in (self.threat_packet(page=1),self.threat_packet(owner=101),self.threat_packet(mob=222),
                    self.threat_packet(rank=10),self.threat_packet(reason=8),self.threat_packet(xp=4000000),
                    self.threat_packet()[:-1]):
            send(bad)
            self.assertEqual(self.g.frame(),"75")
        send(self.threat_packet())
        self.assertIn("IT  High wipe risk  ~4250 XP",self.g.frame())
        self.g.target=0
        self.assertEqual(self.g.frame(),"75")
        send(self.threat_packet(rank=9,reason=6))
        self.assertEqual(self.g.frame(),"75|IT++")
        self.g.target=42
        self.assertEqual(self.g.frame(),"75|IT++  Avoid")
        self.g.now=4
        send(self.threat_packet(rank=8,xp=0))
        self.assertEqual(self.g.frame(),"75|IT+  Extreme risk")
        self.g.now=6
        send(self.threat_packet())
        self.assertEqual(self.g.frame(),"")
        send(self.levels_packet([(MOB,42,0,255)]))
        send(self.threat_packet())
        self.assertEqual(self.g.frame(),"")
        self.sight()
        self.assertEqual(self.g.frame(),"75")

    def test_check_party_reason_without_levels_and_no_stale_renewal(self):
        self.load("check")
        self.sight()
        self.g.packet(0x1FE,self.threat_packet(),False,True)
        check=struct.pack("<IIIIIIHH",0,100,MOB,75,68,42<<16,174,0)
        self.g.packet(0x029,check)
        self.assertIn("Party  IT  High wipe risk  No healer  ~4250 XP",self.g.lines[1])
        self.sight()
        self.g.packet(0x029,check)
        self.assertNotIn("Party",self.g.lines[2])

    def test_party_check_omits_stale_levels_and_wall_rewards(self):
        self.load("check")
        self.sight()
        self.g.packet(0x1FE,self.threat_packet(rank=9,reason=6))
        for level in (74,75):
            self.g.packet(0x029,struct.pack("<IIIIIIHH",0,100,MOB,level,68,42<<16,174,0))
        self.assertNotIn("Party",self.g.lines[1])
        self.assertIn("Party  IT++  Avoid",self.g.lines[2])
        self.assertNotIn("XP",self.g.lines[2])

    def test_party_advice_for_a_selected_continuation_target(self):
        self.setup_levels()
        crowd=[(MOB+i,100+i,77,5) for i in range(1,31)]
        self.g.target=42
        self.g.packet(0x1FE,self.levels_packet(crowd,page=127))
        self.g.packet(0x1FE,self.levels_packet([(MOB,42,75,4)],page=255))
        self.g.packet(0x1FE,self.threat_packet(page=255))
        self.assertEqual(self.g.frame(),"75")
        self.g.packet(0x1FE,self.threat_packet(page=127))
        self.assertEqual(self.g.frame(),"75|IT  High wipe risk  ~4250 XP")
        self.g.packet(0x1FE,self.levels_packet([],page=0))
        self.g.packet(0x1FE,self.threat_packet(page=127))
        self.assertEqual(self.g.frame(),"")

    def test_level_badge_all_server_grades_and_labels(self):
        self.setup_levels()
        self.g.chat("/moblevels labels")
        colors=set()
        for rank,grade in enumerate(("TW","IEP","EP","DC","EM","T","VT","IT")):
            self.assertTrue(self.g.packet(0x1FE,self.levels_packet([(MOB,42,101,rank)])))
            self.assertEqual(self.g.frame(),"101|"+grade)
            circle=self.g.widgets[len(self.g.widgets)-2]
            self.assertEqual(circle.attached.side,'left')
            self.assertEqual(circle.index,42)
            self.assertEqual(circle.width,circle.radius*2)
            self.assertEqual(circle.height,circle.width)
            colors.add(circle.color)
        self.assertEqual(len(colors),8)
        self.assertTrue(self.g.chat("/moblevels legend"))
        self.assertIn("IT+  Incredibly tough",self.g.lines[len(self.g.lines)-1])
        self.assertIn("IT++  Incredibly tough",self.g.lines[len(self.g.lines)])
        self.assertEqual(len(self.g.sent),0)

    def test_multiple_badges_camera_movement_visibility_and_expiry(self):
        self.setup_levels()
        data=self.levels_packet([(MOB,42,75,4),(222,43,66,2)])
        self.g.packet(0x1FE,data)
        self.assertEqual(set(self.g.frame().split("|")),{"75","66"})
        self.g.x=None
        self.assertEqual(self.g.frame(),"")
        self.g.x=20
        self.assertIn("75",self.g.frame())
        self.assertEqual(self.g.widgets[len(self.g.widgets)].attached.side,'right')
        self.g.packet(0x1FE,self.levels_packet([(222,43,66,2)]))
        self.assertEqual(self.g.frame(),"66")
        self.g.now=7
        self.assertEqual(self.g.frame(),"")
        self.g.packet(0x1FE,data)
        self.g.level=76
        self.assertEqual(self.g.frame(),"")
        self.g.level=75
        self.g.packet(0x1FE,data)
        self.g.emit("zone_out")
        self.assertEqual(self.g.frame(),"")

    def test_badge_hidden_reused_and_disabled(self):
        self.setup_levels()
        self.sight()
        self.assertEqual(self.g.frame(),"75")
        self.g.packet(0x1FE,self.levels_packet([(MOB,42,0,255)]))
        self.assertEqual(self.g.frame(),"")
        self.sight()
        self.g.newId=333
        self.assertEqual(self.g.frame(),"")
        self.g.newId=None
        self.assertEqual(self.g.frame(),"")
        self.sight()
        self.g.dead=True
        self.assertEqual(self.g.frame(),"")
        self.g.dead=False
        self.assertTrue(self.g.chat("/moblevels off"))
        self.sight()
        self.g.chat("/moblevels on")
        self.assertEqual(self.g.frame(),"")
        self.assertFalse(self.g.chat("/md"))
        self.assertEqual(len(self.g.sent),0)

    def test_subjob_is_independent_of_death_and_events(self):
        self.setup_levels()
        for value in (2,3,4):
            self.g.subjob=value
            self.sight()
            self.assertEqual(self.g.frame(),"75")
            self.g.subjob=1
            self.g.stance=value
            self.assertEqual(self.g.frame(),"")
            self.sight()
            self.g.stance=0
            self.assertEqual(self.g.frame(),"")

    def test_player_sight_required_even_with_clear_camera_and_ordinary_check(self):
        for addon in ("levels","guide","status","check"):
            with self.subTest(addon=addon):
                self.load(addon)
                def output():
                    view=self.g.frame()
                    self.g.packet(0x029,struct.pack("<IIIIIIHH",0,100,MOB,75,68,42<<16,174,0))
                    return bool(view or len(self.g.lines))
                self.assertFalse(output())
                self.sight(blocked=addon!="levels")
                self.assertTrue(output())
                self.g.packet(0x1FE,self.levels_packet([]),False,addon!="levels")
                self.assertFalse(output())
                self.sight()
                self.assertTrue(output())
                self.g.now+=6
                self.assertFalse(output())
                self.sight()
                self.g.emit("zone_change")
                self.assertFalse(output())

    def test_hidden_names_override_cached_anchors(self):
        for addon in ("levels","guide","status","check"):
            with self.subTest(addon=addon):
                self.load(addon)
                self.sight()
                for flag,value in (("uiHidden",True),("namesHidden","other addon"),("monstersHidden","1")):
                    if addon!="check":
                        self.assertTrue(self.g.frame())
                    self.g[flag]=value
                    if flag=="monstersHidden": self.g.now+=0.21
                    self.assertEqual(self.g.frame(),"")
                    self.g.packet(0x029,struct.pack("<IIIIIIHH",0,100,MOB,75,68,42<<16,174,0))
                    self.assertEqual(len(self.g.lines),0)
                    self.lua.execute("for _,box in ipairs(widgets) do assert(box.destroyed) end")
                    self.g[flag]=None
                    if flag=="monstersHidden": self.g.now+=0.21
                if addon!="check":
                    self.assertTrue(self.g.frame())

    def test_ungaugeable_target_keeps_status_and_guide_without_badge(self):
        for addon in ("levels","guide","status"):
            self.load(addon)
            self.g.packet(0x1FE,self.levels_packet([(MOB,42,0,255)]))
            self.assertEqual(bool(self.g.frame()),addon!="levels")

    def test_badge_rejects_malformed_foreign_and_unrelated_data(self):
        self.setup_levels()
        rows=[(MOB,42,76,5)]
        data=self.levels_packet(rows)
        for size in range(len(data)):
            self.g.packet(0x1FE,data[:size])
        for bad in (self.levels_packet(rows,owner=101),self.levels_packet(rows,level=76),
                    self.levels_packet(rows*31),self.levels_packet([(MOB,42,0,4)]),
                    self.levels_packet([(MOB,42,90,8)]),data+b"junk"):
            self.g.packet(0x1FE,bad)
        self.g.packet(0x1FE,data,True)
        self.assertFalse(self.g.packet(0x1FE,data.replace(b"SSML",b"SSKE")))
        self.assertEqual(self.g.frame(),"")

    def test_private_sight_in_all_load_orders_and_with_levels_off(self):
        for order in (("levels","guide","status","check"),("check","status","guide","levels"),
                      ("guide","check","status"),("status","guide","check")):
            with self.subTest(order=order):
                addons={}
                for name in order:
                    app=Utilities()
                    app.load(name)
                    addons[name]=app.g
                def send(rows):
                    blocked=False
                    for g in addons.values():
                        result=g.packet(0x1FE,self.levels_packet(rows),False,blocked)
                        self.assertTrue(result)
                        blocked=blocked or result
                def verify():
                    self.assertIn("Crab",addons["guide"].frame())
                    self.assertIn("HP",addons["status"].frame())
                    g=addons["check"]
                    g.frame()
                    g.packet(0x029,struct.pack("<IIIIIIHH",0,100,MOB,75,68,42<<16,174,0))
                    self.assertIn("Lv 75",g.lines[1])
                send([(MOB,42,75,4)])
                verify()
                if "levels" in addons:
                    self.assertEqual(addons["levels"].frame(),"75")
                    addons["levels"].chat("/moblevels off")
                send([])
                for g in addons.values():
                    self.assertEqual(g.frame(),"")
                send([(MOB,42,75,4)])
                verify()
                if "levels" in addons:
                    self.assertEqual(addons["levels"].frame(),"")

    def test_crowd_continuation_needs_matching_live_first_page(self):
        crowd=[(MOB+i,100+i,77,5) for i in range(1,31)]
        tail=self.levels_packet([(MOB,42,75,4),(222,43,76,5)],page=128+7)
        for addon in ("levels","guide","status","check"):
            with self.subTest(addon=addon):
                self.load(addon)
                def output():
                    line=self.g.frame()
                    if addon!="check":
                        return line
                    self.g.packet(0x029,struct.pack("<IIIIIIHH",0,100,MOB,75,68,42<<16,174,0))
                    return self.g.lines[1] or ""
                self.g.packet(0x1FE,tail)
                self.assertFalse(output())
                self.g.packet(0x1FE,self.levels_packet(crowd,page=6))
                self.g.packet(0x1FE,tail)
                self.assertFalse(output())
                self.g.packet(0x1FE,self.levels_packet(crowd,page=7))
                self.g.packet(0x1FE,tail)
                self.assertTrue(output())
                if addon=="levels":
                    self.assertEqual(output(),"75")
                    self.g.target=43
                    self.assertEqual(output(),"76")
                    self.g.target=42
                self.g.clearSight=False
                self.assertFalse(output())
                self.g.clearSight=True
                self.g.packet(0x1FE,self.levels_packet([],page=8))
                self.g.packet(0x1FE,tail)
                self.assertFalse(output())
                self.g.packet(0x1FE,self.levels_packet(crowd,page=7))
                self.g.now+=6
                self.g.packet(0x1FE,tail)
                self.assertFalse(output())

    def test_graphics_polling_is_bounded_and_missing_bindings_fail_closed(self):
        for missing in ("ui.interface_hidden","gameui.hidden","config.get"):
            self.setup_levels()
            self.sight()
            for frame in range(120):
                self.g.now=1+frame/120
                self.assertEqual(self.g.frame(),"75")
            self.assertLessEqual(self.g.reads,5)
            self.lua.execute("vana."+missing+"=nil")
            self.assertEqual(self.g.frame(),"")

    def test_effect_clear_precedes_last_sight_withdrawal(self):
        self.load("status")
        self.sight()
        self.g.packet(0x1FE,struct.pack("<I4sBBBBIHHI",0,b"OXKE",1,1,1,0,MOB,2,2,10000))
        self.assertIn("Sleep",self.g.frame())
        self.g.now+=0.2
        self.g.packet(0x1FE,struct.pack("<I4sBBBBI",0,b"OXKE",1,2,0,0,MOB))
        self.assertEqual(self.g.frame(),"HP  73%")
        self.g.packet(0x1FE,self.levels_packet([]))
        self.assertEqual(self.g.frame(),"")
        self.sight()
        self.assertEqual(self.g.frame(),"HP  73%")

    def test_wall_occlusion_hides_and_restores_without_new_packet(self):
        for addon in ("levels","guide","status"):
            with self.subTest(addon=addon):
                self.load(addon)
                self.g.packet(0x1FE,self.levels_packet([(MOB,42,75,4)]))
                self.g.packet(0x1FE,struct.pack("<I4sBBBBIHHI",0,b"SSKE",1,1,1,0,MOB,2,2,4000))
                self.g.packet(0x1FE,struct.pack("<I4sBBBBIBBH",0,b"SSFG",1,15,18,3,MOB,129,0,42))
                visible=self.g.frame()
                self.assertIn({"levels":"75","guide":"Links","status":"Sleep"}[addon],visible)
                count=len(self.g.widgets)
                if addon!="guide":
                    self.assertGreaterEqual(count,3)
                for hidden in (False,None):
                    self.g.clearSight=hidden
                    self.assertEqual(self.g.frame(),"")
                self.g.clearSight=True
                self.assertEqual(self.g.frame(),visible)
                self.assertEqual(len(self.g.widgets),count)
                self.g.vana.world.visible=None
                self.assertEqual(self.g.frame(),"")
                self.g.emit("unload")
                self.lua.execute("for _,box in ipairs(widgets) do assert(box.destroyed) end")

    def test_occluded_check_never_adds_information(self):
        self.load("check")
        self.sight()
        check=struct.pack("<IIIIIIHH",0,100,MOB,16,65,42<<16,174,0)
        for hidden in (False,None):
            self.g.clearSight=hidden
            self.assertFalse(self.g.packet(0x029,check))
        self.assertEqual(len(self.g.lines),0)
        self.g.clearSight=True
        self.g.packet(0x029,check)
        self.assertEqual(len(self.g.lines),1)

    def test_no_overlay_fallback_for_missing_name_or_unavailable_depth(self):
        for addon in ("levels","guide","status"):
            with self.subTest(addon=addon):
                self.load(addon)
                self.g.packet(0x1FE,self.levels_packet([(MOB,42,75,4)]))
                self.lua.execute("""
                    local entity=vana.game.entity
                    vana.game.entity=function(i)
                        local mob=entity(i)
                        if mob then mob.name_x=nil end
                        return mob
                    end
                    assert(frame()=='' and #widgets==0)
                    vana.game.entity=entity
                """)
                if addon!="guide":
                    self.g.vana.world.attach=None
                    self.assertEqual(self.g.frame(),"")
                    self.assertEqual(len(self.g.widgets),0)

    def test_depth_widgets_reset_on_disable_zone_and_target_loss(self):
        for addon,command in (("levels","/moblevels off"),("status","/ke")):
            for reason in ("zone_out","logout","command","zoning"):
                with self.subTest(addon=addon, reason=reason):
                    self.load(addon)
                    self.g.packet(0x1FE,self.levels_packet([(MOB,42,75,4)]))
                    self.assertTrue(self.g.frame())
                    if reason=="command":
                        self.g.chat(command)
                    elif reason=="zoning":
                        self.g.zoning=True
                        self.g.frame()
                    else:
                        self.g.emit(reason)
                    self.lua.execute("for _,box in ipairs(widgets) do assert(box.destroyed) end")
        self.load("status")
        self.sight()
        self.assertTrue(self.g.frame())
        self.g.target=0
        self.assertEqual(self.g.frame(),"")
        self.lua.execute("for _,box in ipairs(widgets) do assert(box.destroyed) end")
