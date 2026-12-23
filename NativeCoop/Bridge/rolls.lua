-- Deterministic gameplay draws. No engine/global RNG state is read or seeded.
-- Philox2x32-10, Salmon et al. See Formal/Coop/Rolls.lean for the model.
local Rolls={}
local word,half=4294967296,65536
local floor=math.floor

-- MoonSharp and UE4SS differ in their bit libraries. Avoid native bit
-- operators and keep every intermediate exactly representable as a double.
local xor={}
for a=0,15 do
    xor[a]={}
    for b=0,15 do
        local x,y,value=a,b,0
        for i=0,3 do
            if x%2~=y%2 then value=value+2^i end
            x,y=floor(x/2),floor(y/2)
        end
        xor[a][b]=value
    end
end
local function xor3(a,b,c)
    local out,place=0,1
    for i=1,8 do
        out=out+place*xor[xor[a%16][b%16]][c%16]
        a,b,c,place=floor(a/16),floor(b/16),floor(c/16),place*16
    end
    return out
end

function Rolls.philox(key,x,y)
    for i=1,10 do
        local lo=0xD256D193*(x%half)
        local mid=0xD256D193*floor(x/half)+floor(lo/half)
        x,y=xor3(floor(mid/half),y,key),(mid%half)*half+lo%half
        key=(key+0x9E3779B9)%word
    end
    return x,y
end

-- ASCII identifiers exclude '|'. Two polynomial accumulators pack the
-- complete event and its own occurrence into a 64-bit counter. Never use
-- a compressed key as the identity in the occurrence table.
function Rolls.word(seed,event,index)
    local bytes=event.."|"..string.format("%d",index)
    local x,y=0,0
    for i=1,#bytes do
        local b=bytes:byte(i)
        x,y=(x*257+b)%word,(y*65599+b)%word
    end
    return (Rolls.philox(seed,x,y))
end

function Rolls.event(map,encounter,turn,action,source,target,reason,purpose)
    return table.concat({"v1",map,string.format("%d",encounter),string.format("%d",turn),
        action,source,target,string.format("%d",reason),purpose},"|")
end

-- Cruler still executes its native tutorial and eligibility branches.
-- Index zero selects shielding. Index one chooses the fallback attack.
function Rolls.cruler(tutorial,canShield,unshielded,shieldDraw,hammerDraw)
    if tutorial then return 3 end
    if canShield and unshielded and shieldDraw<2147483648 then return 1 end
    return hammerDraw<2147483648 and 2 or 3
end

function Rolls.new(seed)
    assert(type(seed)=="number" and seed>=0 and seed<word and seed%1==0)
    return {seed=seed,counts={},total=0,verified=0,pending={}}
end

function Rolls.next(stream,event)
    assert(stream.total<4096)
    local n=stream.counts[event] or 0
    local sample=Rolls.word(stream.seed,event,n)
    stream.counts[event]=n+1
    stream.total=stream.total+1
    -- Midpoint of a bucket in (0,100). Preserve guaranteed 0% and 100%.
    return (sample+0.5)*100/word,sample
end

-- Replay adapter for two reviewed Array_Random call sites. The request
-- carries the full ordered, one-based roster. Never replace a wildcard
-- engine array globally, or advance a native stream on replay.
function Rolls.pool(site,actors,excluded,stacks)
    if site~="Sirene" and site~="ForetellKill" then return end
    if #actors>32 or #excluded>32 then return end
    local function set(a)
        local out={}
        for i=1,#a do
            local k=a[i]
            if type(k)~="number" or k%1~=0 or k<1 or k>32 or out[k] then return end
            out[k]=true
        end
        return out
    end
    local all,skip=set(actors),set(excluded)
    if not all or not skip then return end
    if site=="ForetellKill" then
        if #excluded~=1 or type(stacks)~="number" or stacks%1~=0 or stacks<0 or stacks>2147483647 then return end
        if stacks==0 or #actors==0 then return {},"skip" end
    else
        if stacks~=0 then return end
        for _,id in ipairs(excluded) do if not all[id] then return end end
    end
    local pool={}
    for _,id in ipairs(actors) do if not skip[id] then pool[#pool+1]=id end end
    if #pool==0 and site=="Sirene" then
        for _,id in ipairs(actors) do pool[#pool+1]=id end
    end
    if #pool>0 then return pool,"select" end
end

-- A repeated occurrence is a read of its first decision, even after
-- unrelated callbacks. A changed pool for that same key is a conflict.
-- Explicit script decisions are admissible only with matching evidence.
function Rolls.choice(stream,event,occurrence,site,actors,excluded,stacks,override)
    local pool,mode=Rolls.pool(site,actors,excluded,stacks)
    if not pool or type(event)~="string" or #event==0 or #event>512 or
        type(occurrence)~="number" or occurrence%1~=0 or occurrence<0 or occurrence>=4096 then return end
    local rank
    if override~=nil then
        for i,id in ipairs(pool) do if id==override then rank=i end end
        if not rank then return end
        mode="script"
    end
    local name=event.."|"..site
    local slot=name.."|"..occurrence
    local evidence=table.concat({stream.seed,slot,table.concat(actors,","),table.concat(excluded,","),
        stacks,mode,table.concat(pool,","),override or "-"},"|")
    stream.choices=stream.choices or {}
    local prev=stream.choices[slot]
    if prev then
        if prev.evidence~=evidence then return end
        return prev.token,prev.target,prev.draws
    end
    if stream.total>=4096 then return end
    local draws=0
    if mode=="select" then
        -- Equal-weight slots. Reject the incomplete bucket at the top
        -- rather than biasing non-power-of-two pools. Bound local work.
        local cap=word-word%#pool
        repeat
            local sample=Rolls.word(stream.seed,name.."|"..occurrence,draws)
            draws=draws+1
            if sample<cap then rank=1+sample%#pool end
        until rank or draws>=8
        if not rank then return end
    end
    local target=rank and pool[rank] or 0
    local token=evidence.."|"..target.."|"..draws
    stream.choices[slot]={evidence=evidence,target=target,token=token,draws=draws}
    stream.total=stream.total+1
    return token,target,draws
end

function Rolls.agree(first,second)
    return type(first)=="string" and #first>0 and first==second
end

return Rolls
