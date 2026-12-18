addon.name = 'soulspire_loadouts'
addon.author = 'SoulspireXI'
addon.version = '1.1.0'
addon.desc = 'Save, suggest and equip armor by job and Soul. /og'

-- Armor loadouts. Persist exact item identities, never transient bag indices.
local M = {}
local slots = {
    [4]='Head', [5]='Body', [6]='Hands', [7]='Legs', [8]='Feet', [9]='Neck',
    [10]='Waist', [11]='Left ear', [12]='Right ear', [13]='Left ring', [14]='Right ring', [15]='Back',
}
local wearable = {0,8,10,11,12,13,14,15,16}
local storage = {1,2,4,5,6,7,9}
local stances = { [0]='idle', [1]='engaged', [33]='resting' }
local profiles = {
    melee={STR=1, DEX=1, ATT=1, ACC=1, HASTE_GEAR=0.05, DOUBLE_ATTACK=3, STORETP=2},
    precast={FASTCAST=10, MP=0.1},
    weaponskill={STR=3, DEX=2, ATT=1, ACC=1, ALL_WSDMG_ALL_HITS=5, ALL_WSDMG_FIRST_HIT=4},
    ranged={AGI=2, RATT=1, RACC=1, STORETP=2, SNAPSHOT=3},
    magic={INT=2, MATT=3, MACC=1, FASTCAST=2, MP=0.1},
    defense={DEF=1, VIT=2, HP=0.1, DMG=0, DMGPHYS=-0.05, DMGMAGIC=-0.05},
    healing={MND=2, CURE_POTENCY=3, FASTCAST=2, MP=0.1, REFRESH=5},
}

local function identity(item)
    if not item or not item.id or item.id <= 0 or type(item.extra) ~= 'string' then return end
    -- The native ItemSlot exposes 28 bytes on current builds. Older layouts
    -- expose 24. Keep the entire record, including any differing final bytes.
    if #item.extra ~= 24 and #item.extra ~= 28 then return end
    return item.id .. '-' .. item.extra:gsub('.', function(c) return ('%02x'):format(c:byte()) end)
end

local function read_bags(ids)
    local bags = {}
    for _, bag in ipairs(ids) do bags[bag] = vana.game.container(bag) end
    return bags
end

local function visit(bags, order, fn)
    for _, bag in ipairs(order) do
        local items = bags[bag]
        if items then
            for i=1,math.min(items.capacity-1,80) do
                local item = items[i]
                if item and item.id > 0 and item.count > 0 then fn(item,bag,i) end
            end
        end
    end
end

local function has(mask, index)
    return math.floor((mask or 0)/2^index)%2 == 1
end

local function player()
    local id,zone,job,level,sub,_,status,_,_,mp,tp,hpp,mpp = vana.game.self()
    local details = vana.game.player() or {}
    local entity = vana.game.entity_by_id(id)
    return {job=job,level=level,sub=sub,status=status,zone=zone,mp=mp,tp=tp,hpp=hpp,mpp=mpp,
        race=entity and entity.race, su=details.su_level or 0, buffs=details.buffs or {}}
end

local function valid(info,p,slot)
    return info and info.level and info.level <= p.level and has(info.jobs,p.job)
        and (not slot or has(info.slots,slot)) and (info.superior_level or 0) <= p.su
        and (not info.races or info.races == 0 or (p.race and has(info.races,p.race)))
end

-- Testing's minimal native runtime exposes item_stats but can omit its
-- optional catalog. Load our own numeric server snapshot once at startup.
local data,groups=nil,{}
if vana.json and addon.path then
    local file=io.open(addon.path..'/armor.json','rb')
    if file then
        local text=file:read('*a')
        file:close()
        data=vana.json.decode(text)
    end
    if data then
        for _,group in ipairs(data.sets) do
            for _,id in ipairs(group.items) do
                groups[id]=groups[id] or {}
                table.insert(groups[id],group)
            end
        end
    end
end

local function item_stats(item)
    local id=item.id
    if not data then
        if vana.gamedata and vana.gamedata.item_stats then return vana.gamedata.item_stats(item) end
        return
    end
    local augments={}
    if not data.charged[id] then
        for offset=3,9,2 do
            local lo,hi=item.extra:byte(offset,offset+1)
            local code=lo+256*(hi%8)
            for _,row in ipairs(data.augments[code] or {}) do
                local stat,base,scale=unpack(row)
                local amount=math.floor(hi/8)
                augments[stat]=(augments[stat] or 0)+(base+(base>0 and amount or -amount))*scale
            end
        end
    end
    return {mods=data.items[id],latents=data.latents[id],sets=groups[id],augments=augments}
end

local function restricted(id)
    if data then return data.restricted[id] or 0 end
    local data = vana.gamedata and vana.gamedata.items and vana.gamedata.items[id]
    return data and data.rslot or 0
end

local function worn()
    local eq = vana.game.equipment()
    if not eq then return end
    local bags, result, refs = read_bags(wearable), {}, {}
    for slot=0,15 do
        local ref = eq[slot]
        if not ref then return end
        if ref.index > 0 then
            local bag = bags[ref.container]
            local item = bag and bag[ref.index]
            local key = identity(item)
            if not key or item.count < 1 then return end
            result[slot] = key
            refs[ref.container*256+ref.index] = slot
        end
    end
    return result,bags,refs
end

local function armor(current)
    local set = {}
    for slot=4,15 do set[slot] = current[slot] end
    return set
end

local function item_id(key)
    return type(key)=='string' and tonumber(key:match('^(%d+)%-'))
end

-- Explicitly clear armor slots covered by a multi-slot piece, even if
-- they were already empty at save time. Never clear a protected weapon.
local function covered_slots(set)
    for slot=4,15 do
        local id=item_id(set[slot])
        if id then
            local mask=restricted(id)
            for other=4,15 do
                if has(mask,other) and not set[other] then set[other]=0 end
            end
        end
    end
end

-- Resolve the entire request before sending anything. Zero means clear.
-- A nil entry always leaves that slot alone.
local function prepare(set, force)
    for slot in pairs(set) do
        if not slots[slot] then return nil,'Invalid armor slot in saved set.' end
    end
    local current,bags,refs = worn()
    if not current then return nil,'Equipment is still loading.' end
    local p, wanted, changes, available, occupied = player(), {}, {}, {}, {}
    for slot=0,15 do
        local key = set[slot] or current[slot]
        if key and key ~= 0 then
            local id = item_id(key)
            if not id then return nil,'Invalid equipment entry.' end
            if set[slot] and not valid(vana.game.item(id),p,slot) then
                return nil,'Cannot wear the saved item for '..slots[slot]..'.'
            end
            occupied[slot] = restricted(id)
            if set[slot] and key ~= current[slot] then wanted[id] = true end
        end
    end
    for slot, mask in pairs(occupied) do
        for other in pairs(occupied) do
            if slot ~= other and has(mask,other) then return nil,'Conflicting equipment slots.' end
        end
    end
    if next(wanted) or force then
        visit(bags,wearable,function(item,bag,index)
            local slot = refs[bag*256+index]
            if slot and (not set[slot] or set[slot]==current[slot]) then
                if force and set[slot]==current[slot] then available[slot] = {bag,index} end
                return
            end
            if not wanted[item.id] then return end
            local key = identity(item)
            if key then
                available[key] = available[key] or {}
                table.insert(available[key], {bag,index})
            end
        end)
    end
    for slot=4,15 do
        local key = set[slot]
        if key and (force or key ~= (current[slot] or 0)) then
            local match = key==0 and {0,0} or available[slot] or (available[key] and table.remove(available[key]))
            if not match then return nil,'Missing exact item for '..slots[slot]..'. No changes sent.' end
            -- The server processes entries in order and rejects a ring or
            -- earring still worn on the opposite side. Free the later slot
            -- first for a crossing pair. The earlier slot changes first.
            local source=refs[match[1]*256+match[2]]
            if source and source>slot then
                table.insert(changes,1,string.char(0,source,0,0))
            end
            local entry=string.char(match[2],slot,match[1],0)
            if key==0 then table.insert(changes,1,entry) else changes[#changes+1]=entry end
        end
    end
    local body
    if #changes>16 then return nil,'Too many equipment changes.' end
    if #changes > 0 then
        body = string.char(#changes,0,0,0)..table.concat(changes)..string.rep('\0',64-#changes*4)
    end
    return {packet=body and string.rep('\0',4)..body,count=#changes,before=current}
end

local function send(id,data)
    local ok,result = pcall(vana.packets.inject,false,id,data)
    return ok and result ~= false
end

local function active(effect,p,ws)
    local c,n = effect.condition,effect.param
    if c==13 then
        for _,buff in ipairs(p.buffs) do if buff==n then return true end end
    end
    return (c==0 and p.hpp and p.hpp<=n) or (c==1 and p.hpp and p.hpp>n)
        or (c==4 and p.mpp and p.mpp<=n) or (c==5 and p.mp and p.mp<n)
        or (c==6 and (ws or (p.tp and p.tp<n))) or (c==7 and p.tp and p.tp>n)
        or (c==8 and p.sub==n) or (c==10 and p.status==1) or (c==11 and p.status==0)
        or (c==23 and p.zone==n) or (c==41 and ws) or (c==62 and p.job==n)
end

local caps = {FASTCAST=80,CURE_POTENCY=50}
local function score(stats,weights)
    local points = 0
    for stat,weight in pairs(weights) do
        local value = stats[stat] or 0
        if stat=='DMGPHYS' or stat=='DMGMAGIC' then
            value = math.max(-5000,value+(stats.DMG or 0))
        elseif stat=='DMG' then value = 0
        elseif caps[stat] then value = math.min(value,caps[stat]) end
        points = points + weight*value
    end
    return math.floor(points*100+0.5)/100
end

-- Keep the best partial combinations, including the currently worn gear.
-- Yield regularly so large wardrobes never require a whole search in one frame.
local function suggest(profile, include_storage)
    if not data and not (vana.gamedata and vana.gamedata.item_stats) then return nil,'Item stats unavailable.' end
    local current,bags,refs = worn()
    if not current then return nil,'Equipment is still loading.' end
    local p,weights = player(),profiles[profile]
    local choices,baseline,sets,highest = {},{pieces={}}, {}, {}
    for i=4,15 do choices[i]={} end
    local work = 0
    local function step()
        work=work+1
        if work%200==0 then coroutine.yield() end
    end
    local function scan(source,order,stored)
        visit(source,order,function(item,bag,index)
            step()
            local uid = bag*256+index
            local slot,info = refs[uid],vana.game.item(item.id)
            if not slot and (not valid(info,p) or (info.slots or 0)<16) then return end
            local key = identity(item)
            if not key then return end
            local stats=item_stats(item)
            if not stats then return end
            local c = {key=key,id=item.id,uid=uid,name=info and info.name or tostring(item.id),
                restrict=restricted(item.id),storage=stored and bag or nil,mods={},groups={}}
            local function add(k,v)
                if weights[k] then
                    c.mods[k]=(c.mods[k] or 0)+v
                    if stats.stats and stats.stats[k] and stats.stats[k].highest then highest[k]=true end
                end
            end
            for k,v in pairs(stats.mods or {}) do add(k,v) end
            for k,v in pairs(stats.augments or {}) do add(k,v) end
            for _,effect in ipairs(stats.latents or {}) do
                if active(effect,p,profile=='weaponskill') then add(effect.mod,effect.value) end
            end
            for _,group in ipairs(stats.sets or {}) do
                local ids = {unpack(group.items)}
                table.sort(ids)
                local tag=table.concat(ids,',')
                sets[tag]=group
                c.groups[tag]=true
            end
            if slot then baseline.pieces[slot]=c end
            if slot and slot<4 then return end
            if not slot and not next(c.groups) and not next(c.mods) then return end
            for i=4,15 do
                if i==slot or (not slot and valid(info,p,i)) then table.insert(choices[i],c) end
            end
        end)
    end
    scan(bags,wearable,false)
    if include_storage then scan(read_bags(storage),storage,true) end
    for s in pairs(current) do
        if not baseline.pieces[s] then return nil,'Worn item stats unavailable. Try again.' end
    end
    local function evaluate(state)
        local totals,counts={},{}
        local function add(k,v)
            if highest[k] then totals[k]=math.max(totals[k] or v,v)
            else totals[k]=(totals[k] or 0)+v end
        end
        for _,piece in pairs(state.pieces) do
            for k,v in pairs(piece.mods) do add(k,v) end
            for group in pairs(piece.groups) do counts[group]=(counts[group] or 0)+1 end
        end
        for tag,count in pairs(counts) do
            local group=sets[tag]
            if count>=group.least then
                local index=math.min(count,group.most)-group.least+1
                for k,values in pairs(group.bonuses) do add(k,values[index] or 0) end
            end
        end
        state.score=score(totals,weights)
        state.totals=totals
    end
    evaluate(baseline)
    local function better(a,b)
        if a.score~=b.score then return a.score>b.score end
        if a.moves~=b.moves then return a.moves<b.moves end
        if a.changes~=b.changes then return a.changes<b.changes end
        return a.order<b.order
    end
    local start={pieces={},moves=0,changes=0,order=0}
    for i=0,3 do start.pieces[i]=baseline.pieces[i] end
    local beam,serial={start},0
    for slot=4,15 do
        local pool={}
        if not current[slot] then table.insert(choices[slot],false) end
        for _,state in ipairs(beam) do
            local options=choices[slot]
            for _,prev in pairs(state.pieces) do
                if has(prev.restrict,slot) then options={false} break end
            end
            for _,piece in ipairs(options) do
                step()
                local pieces,ok={},true
                local moves,changes=state.moves,state.changes
                for s,prev in pairs(state.pieces) do
                    if piece and prev.uid==piece.uid then ok=false break end
                    if piece and has(piece.restrict,s) then
                        if s<4 then ok=false break end
                        -- A later piece can replace earlier armor (e.g. a
                        -- cloak covers the head). Re-score without that armor.
                        if prev.storage then moves=moves-1 end
                        if not baseline.pieces[s] then changes=changes-1
                        elseif prev==baseline.pieces[s] then changes=changes+1 end
                    else pieces[s]=prev end
                end
                if ok then
                    serial=serial+1
                    if piece then pieces[slot]=piece end
                    local nextState={pieces=pieces,order=serial,moves=moves+(piece and piece.storage and 1 or 0),
                        changes=changes+((piece or nil)==baseline.pieces[slot] and 0 or 1)}
                    evaluate(nextState)
                    pool[#pool+1]=nextState
                    if #pool>=128 then
                        table.sort(pool,better)
                        for i=128,65,-1 do pool[i]=nil end
                    end
                end
            end
        end
        table.sort(pool,better)
        beam={}
        for i=1,math.min(#pool,64) do beam[i]=pool[i] end
    end
    local best=beam[1]
    if not best or best.score<=baseline.score then best=baseline end
    if include_storage and (best.moves or 0)==0 then return nil,'No higher-scoring storage pieces found.' end
    local result,lines,stats={}, {('%s   %.2f worn   %.2f suggested'):format(profile,baseline.score,best.score)}, {}
    for k,v in pairs(best.totals) do if weights[k] and v~=0 then stats[#stats+1]=k..' '..v end end
    table.sort(stats)
    lines[#lines+1]=table.concat(stats,'   ')
    for slot=4,15 do
        local c=best.pieces[slot]
        if c then
            result[slot]=c.key
            local suffix=c.storage and (' (bag %d)'):format(c.storage) or ''
            lines[#lines+1]=slots[slot]..'  '..c.name..suffix
        end
    end
    covered_slots(result)
    for slot=4,15 do
        if result[slot]==0 then lines[#lines+1]=slots[slot]..'  Clear (covered)' end
    end
    if not next(result) then return nil,'No matching suggestions.' end
    return result,table.concat(lines,'\n')
end
local function bits(data, pos, width)
    local first = math.floor(pos/8)
    local value = 0
    for i=math.ceil((pos+width)/8),first+1,-1 do value = value*256 + data:byte(i) end
    return math.floor(value / 2^(pos%8)) % 2^width
end

local phases = {[3]='precast',[7]='weaponskill',[9]='ability',[16]='ranged'}
-- Jump and several other abilities share the weapon skill result category.
local finishes = {
    ranged={[2]=true}, weaponskill={[3]=true}, precast={[4]=true},
    ability={[3]=true,[6]=true,[14]=true,[15]=true},
}
local interrupts = {[7]='weaponskill',[8]='precast',[12]='ranged'}
local errors={}
for _,id in ipairs({4,5,16,18,29,34,47,49,78,84,87,88,89,190,191,192,216,217,218,313,328}) do errors[id]=true end

local function context(store)
    if not store or not store.ready or vana.game.zoning() then return end
    local id,zone,job,level,sub,sublevel,status = vana.game.self()
    if not id or id==0 or not job or job==0 or not level or level==0 then return end
    local soul=vana.soulspire and vana.soulspire.identity()
    if soul and soul.known and (soul.job~=job or soul.character_id~=id) then return end
    local spec=soul and soul.known and soul.branch or 0
    local key=('%d-%d-%d'):format(id,job,spec)
    local sets=store.data.loadouts
    sets[key]=sets[key] or {}
    local session=table.concat({key,zone,level,sub or 0,sublevel or 0},'-')
    return sets[key],session,status,id
end

local function warn(reason)
    vana.chat.write('Loadouts: '..reason,106)
end

function M.new(store)
    local self={open={false},name={''}}
    function self:stop()
        self.auto,self.last,self.action,self.check=nil,nil,nil,nil
    end
    function self:reset()
        self:stop()
        self.open[1],self.name[1],self.preview,self.note,self.search=false,'',nil,nil,nil
    end

    local function watch(set,key)
        self.check={set=set,key=key,deadline=vana.time.clock()+2.5}
    end

    local function equip(set,key,force)
        local request,why=prepare(set,force)
        if not request then return false,why end
        if not request.packet then return true,'Already wearing this armor.' end
        if not send(0x051,request.packet) then return false,'Could not send equipment request.' end
        watch(set,key)
        return true,('Requested %d armor changes.'):format(request.count)
    end

    local function finish(sets,key,stance)
        local action=self.action
        self.action=nil
        self.last=stance
        local restore={}
        for slot in pairs(action.touched) do restore[slot]=action.before[slot] or 0 end
        local target=armor(restore)
        for slot,piece in pairs(sets[stance] or {}) do target[slot]=piece end
        if not next(target) then return end
        -- A short action may finish before the first gear update reaches us.
        local ok,why=equip(target,key,true)
        if not ok then
            warn('Could not apply aftercast set. '..why)
            if sets[stance] and next(restore) then
                local restored,msg=equip(restore,key,true)
                if not restored then warn(msg) end
            end
        end
    end

    function self:outgoing(e)
        if not self.auto or e.blocked or e.injected then return false end
        if e.id==0x050 or e.id==0x051 then self:stop() return false end
        if e.id~=0x01A or self.action or e.size~=28 or #e.data~=28
            or (e.data_modified and e.data_modified~=e.data) then return false end
        local sets,key,status=context(store)
        if self.auto~=key then self:reset() return false end
        if not stances[status] then return false end
        local phase,id,target=phases[bits(e.data,80,16)],bits(e.data,96,32),bits(e.data,32,32)
        if not phase or target==0 or (phase~='ranged' and (id==0 or id>65535)) then return false end
        if phase=='ranged' then id=0 end
        local pre=sets[phase..'_'..id] or sets[phase]
        local mid=phase=='precast' and (sets['midcast_'..id] or sets.midcast)
        if not pre and not mid then return false end
        local force=false
        if self.check and self.check.key==key then
            for slot,piece in pairs(pre or {}) do
                if self.check.set[slot] and self.check.set[slot]~=piece then force=true break end
            end
        end
        local request,why=prepare(pre or {},force)
        if not request then warn(why) return false end
        local action={phase=phase,id=id,target=target,before=request.before,touched={},
            mid=mid,deadline=vana.time.clock()+6}
        -- Preserve the intended stance during back-to-back actions while
        -- the client is still receiving the previous restoration.
        if self.check and self.check.key==key then
            for slot,piece in pairs(self.check.set) do action.before[slot]=piece end
        end
        if request.packet then
            if not send(0x051,request.packet) then warn('Could not send action gear.') return false end
            action.touched=pre
            watch(pre,key)
        end
        self.action=action
        -- Native injections follow the original chunk. Only consume the
        -- original when both gear and the same action were queued, in order.
        if request.packet and send(0x01A,e.data) then return true end
        return false
    end

    function self:incoming(e)
        local action=self.action
        if not action or e.injected or e.blocked or (e.id~=0x028 and e.id~=0x029)
            or e.size~=#e.data then return end
        local sets,key,status,actor=context(store)
        if self.auto~=key then self:reset() return end
        local stance=stances[status]
        if not stance then return end
        local d=e.data
        if e.id==0x029 then
            if #d==28 and bits(d,32,32)==actor and errors[bits(d,192,15)] then
                local target=bits(d,64,32)
                if target==actor or target==action.target or target==0 then finish(sets,key,stance) end
            end
            return
        end
        if #d<34 or bits(d,40,32)~=actor or bits(d,72,6)==0 or bits(d,182,4)==0 then return end
        local cat,arg=bits(d,82,4),bits(d,86,16)
        if interrupts[cat]==action.phase and arg==0x7073 then
            if cat==8 and bits(d,213,17)~=action.id then return end
            finish(sets,key,stance)
        elseif finishes[action.phase][cat] and (action.phase=='ranged' or arg==action.id) then
            finish(sets,key,stance)
        elseif cat==8 and arg==0x6163 and action.phase=='precast' and not action.started
            and bits(d,150,32)==action.target and bits(d,213,17)==action.id then
            action.started=true
            action.deadline=vana.time.clock()+30
            if action.mid then
                local ok,why=equip(action.mid,key,true)
                if ok then
                    local touched=armor(action.touched)
                    for slot,piece in pairs(action.mid) do touched[slot]=piece end
                    action.touched=touched
                else warn(why) end
            end
        end
    end

    local function advance(key)
        local search=self.search
        if search.key~=key then self.search,self.note=nil,nil return end
        local ok,result,description=coroutine.resume(search.task)
        if coroutine.status(search.task)~='dead' then return end
        self.search=nil
        if not ok then self.note='Could not read equipment data. Try again.' return end
        self.note=description
        if result and not search.storage then self.preview={key=key,set=result} end
    end

    function self:command(args)
        local op,name=args:match('^(%S+)%s*(.-)$')
        if not op then self.open[1]=not self.open[1] return end
        if op=='dress' or args=='auto off' then self:stop() return 'Automatic swaps off.' end
        local sets,key,status=context(store)
        if not sets or not stances[status] then return 'Wait until idle, engaged or resting.' end
        if self.action then return 'Wait for aftercast or use /og dress to take control.' end
        if args=='auto on' then
            self.auto,self.last=key,nil
            return 'Automatic stance and action sets on until zoning or /og dress.'
        end
        if op=='build' or op=='upgrades' then
            if name=='' then name='melee' end
            if not profiles[name] then return 'Choose melee, defense, precast, magic, healing, ranged or weaponskill.' end
            self.preview,self.note,self.open[1]=nil,'Scoring armor...',true
            self.search={key=key,storage=op=='upgrades',task=coroutine.create(function()
                return suggest(name,op=='upgrades')
            end)}
            advance(key)
            return
        end
        if op=='apply' then
            if not self.preview or self.preview.key~=key then return 'Build a fresh suggestion first.' end
            local _,msg=equip(self.preview.set,key)
            self.preview=nil
            return msg
        end
        if not name:match('^[%w_%-]+$') or name:match('^%-?%d+$') or #name>32 then return 'Enter a set name.' end
        if op=='equip' then
            if not sets[name] then return 'Unknown set for this job and Soul.' end
            local _,msg=equip(sets[name],key)
            return msg
        end
        local old=sets[name]
        if op=='save' then
            local current=worn()
            if not current then return 'Equipment is still loading.' end
            local set=armor(current)
            covered_slots(set)
            if not next(set) then return 'No armor equipped.' end
            sets[name]=set
        elseif op=='savebuild' then
            if not self.preview or self.preview.key~=key then return 'Build a fresh suggestion first.' end
            local request,why=prepare(self.preview.set)
            if not request then return why end
            sets[name]=self.preview.set
        elseif op=='delete' then
            if not old then return 'Unknown set.' end
            sets[name]=nil
        else return 'Use /og for gear controls.' end
        if not store:save() then sets[name]=old return 'Could not save loadouts.' end
        return (op=='delete' and 'Deleted ' or 'Saved ')..name..'.'
    end

    function self:tick(now)
        if not (self.search or self.auto or self.check or self.preview) then return end
        local sets,key,status=context(store)
        if self.auto and self.auto~=key then self:reset() return end
        if self.preview and self.preview.key~=key then self.preview,self.note=nil,nil end
        if self.search then advance(key) end
        if self.check and self.check.key~=key then self.check=nil end
        if self.check and now>=self.check.deadline then
            local current=worn()
            for slot,piece in pairs(self.check.set) do
                if not current or (current[slot] or 0)~=piece then
                    warn('Unconfirmed change to '..slots[slot]..'. Check gear and slot locks.')
                    break
                end
            end
            self.check=nil
        end
        if not self.auto then return end
        local stance=stances[status]
        if self.action then
            if now>=self.action.deadline then
                if stance then finish(sets,key,stance) else self:stop() end
                warn('Action timed out. Check equipment.')
            end
        elseif stance and self.last~=stance then
            self.last=stance
            if sets[stance] then
                local ok,why=equip(sets[stance],key)
                if not ok then warn(why) end
            end
        end
    end
    function self:draw(ui)
        if not self.open[1] then return end
        ui.SetNextWindowSize({460,500}, 4)
        if ui.Begin('Armor loadouts', self.open) then
            ui.TextWrapped('Set names: idle, engaged, resting, precast, midcast, weaponskill, ability, ranged. Append _ID for one action.')
            local sets, key, status = context(store)
            ui.Text('Current job and Soul   /   Weapons unchanged')
            ui.InputText('Set name', self.name, 33)
            if ui.Button('Save worn') then self.note = self:command('save ' .. self.name[1]:lower()) end
            ui.SameLine()
            if ui.Button(self.auto and 'Stop auto' or 'Auto swaps') then
                self.note = self:command(self.auto and 'auto off' or 'auto on')
            end
            local names = {}
            for name in pairs(sets or {}) do names[#names+1] = name end
            table.sort(names)
            for _, name in ipairs(names) do
                if ui.SmallButton('Equip ' .. name) then self.note = self:command('equip ' .. name) end
            end
            ui.Separator()
            ui.Text('Suggest armor by estimated stats')
            for i, profile in ipairs({'melee','defense','magic','healing','precast','ranged','weaponskill'}) do
                if i > 1 and i ~= 5 then ui.SameLine() end
                if ui.SmallButton(profile) then self.note = self:command('build ' .. profile) or self.note end
            end
            if self.preview and self.preview.key ~= key then self.preview, self.note = nil, nil end
            if self.preview and ui.Button('Save suggestion') then self.note=self:command('savebuild '..self.name[1]:lower()) end
            if self.preview and stances[status] and ui.Button('Equip suggestion') then
                self.note = self:command('apply')
                self.preview = nil
            end
            if self.note then ui.TextWrapped(self.note) end
        end
        ui.End()
    end
    return self
end


local gear = M.new(vana.settings.register({scope='character',defaults={loadouts={}}}))
local function clear() gear:reset() end
vana.events.on('packet_out',function(e) return gear:outgoing(e) end)
vana.events.on('packet_in',function(e) gear:incoming(e) end)
vana.events.on('unload',clear)
vana.events.on('zone_out',clear)
vana.events.on('zone_change',clear)
vana.events.on('logout',clear)
vana.events.on('present',function()
    if vana.game.zoning() or not vana.game.self() then return end
    gear:tick(vana.time.clock())
    gear:draw(vana.imgui)
end)
vana.events.on('command',function(e)
    local verb, args = e.command:lower():match('^/(%S+)%s*(.-)$')
    if verb ~= 'og' and verb ~= 'ogear' then return false end
    if vana.game.zoning() then return true end
    local result = gear:command(args)
    if result then vana.chat.write(result,106) end
    return true
end)
