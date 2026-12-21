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

return Rolls
