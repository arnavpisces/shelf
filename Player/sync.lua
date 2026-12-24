-- Local subtitle alignment. Only the analysis branch is downmixed. The output
-- branch passes the original audio through without applying EQ or gain.
local path = mp.get_opt("shelf-levels")
local label = "shelf_levels"
local enabled, loaded, filtering = true, false, false
local status, applied, sid, aid
local samples, cues, clock, offset, lastCheck, candidate, lastCue
local function report(value)
    if value ~= status then
        status=value
        mp.set_property_native("user-data/shelf/sync-status",value)
    end
end
local function clear()
    samples,cues,clock,offset,lastCheck,candidate,lastCue={},{},nil,0,nil,nil,nil
end
clear()

local function detach()
    if not filtering then return end
    filtering=false
    mp.command_native({"af","remove","@"..label})
    os.remove(path)
end
local function attach()
    if filtering then return true end
    if not path or not path:match("^/tmp/shelf%-[%w%-]+/levels$") then return false end
    os.remove(path)
    local graph = "asplit=2[main][scan];[scan]aresample=8000,aformat=channel_layouts=mono,"..
        "highpass=f=220,lowpass=f=3400,asetnsamples=n=800:p=0,"..
        "astats=metadata=1:reset=1:measure_perchannel=none:measure_overall=RMS_level,"..
        "ametadata=mode=print:key=lavfi.astats.Overall.RMS_level:file="..path..
        ":direct=1,anullsink;[main]anull"
    local _,err=mp.command_native({"af","add","@"..label..":lavfi=["..graph.."]"})
    filtering=not err
    return filtering
end

local function configure()
    if not loaded then return end
    local track=mp.get_property_native("current-tracks/sub",{})
    local audio=mp.get_property_number("aid")
    local nextSid=track.id
    if sid~=nextSid or aid~=audio then
        if applied then mp.set_property_number("sub-delay",0);applied=nil end
        clear()
    end
    sid,aid=nextSid,audio
    local reason
    if not enabled then reason="Manual"
    elseif not sid or not mp.get_property_bool("sub-visibility") then reason="Select a track"
    elseif not aid then reason="No audio"
    elseif (track.codec or ""):match("pgs") or (track.codec or ""):match("dvd_subtitle")
        or (track.codec or ""):match("dvb_subtitle") then reason="Text only"
    elseif not attach() then reason="Unavailable"
    end
    if reason then detach();clear();report(reason)
    else report("Listening") end
end
local function setAuto(on)
    enabled=on
    mp.set_property_native("user-data/shelf/auto",on)
    if not on then applied=nil end
    clear()
    configure()
end
mp.set_property_native("user-data/shelf/auto",true)
mp.register_script_message("shelf-sync",function(value) setAuto(value=="yes") end)
mp.register_event("file-loaded",function() loaded=true;configure() end)
mp.register_event("end-file",function()
    loaded=false; detach(); clear(); applied=nil;sid=nil;aid=nil
end)
mp.register_event("shutdown",function() if path and filtering then os.remove(path) end end)
for _,key in ipairs({"sid","aid","sub-visibility"}) do mp.observe_property(key,"native",configure) end
mp.register_event("seek",function()
    -- FFmpeg can recreate its filter graph after a seek. Only keep levels
    -- near the new playhead, even when it seeks inside the demuxer cache.
    clear()
    if filtering then report("Listening") end
end)

-- Shelf owns this private directory. FFmpeg prints two lines per 100 ms
-- with the media timestamp and one RMS value. Never save audio or subtitle text.
local function levels(now)
    local file=io.open(path,"r")
    if not file then return end
    local size=file:seek("end")
    if size<offset then offset=0 end
    file:seek("set",math.max(offset,size-32768))
    local data=file:read("*a") or ""
    file:close()
    local base=size-#data
    for stamp,rms,stop in data:gmatch("pts_time:([%d.eE%+%-]+)[^\n]*\nlavfi%.astats%.Overall%.RMS_level=([^\n]*)\n()") do
        offset=base+stop-1
        local t=tonumber(stamp)
        if t and math.abs(t-now)<5 then
            local db=math.max(-85,math.min(0,tonumber(rms) or -85))
            samples[math.floor(t*10+0.5)]=db
        end
    end
end

-- Compare the subtitle activity mask with speech-band energy at 100 ms
-- offsets. Every lag sees the same frames and has equal statistical weight.
local function estimate(now,delay)
    local latest=math.floor(now*10)-44
    local earliest=math.max(0,latest-850)
    local mask,values={},{}
    local count=0
    for _,c in ipairs(cues) do
        if c[2]+delay>=earliest/10 and c[1]+delay<=latest/10 then count=count+1 end
        local start=math.max(earliest-40, math.floor((c[1]+delay)*10+0.5))
        local finish=math.min(latest+40, math.floor((c[2]+delay)*10+0.5)-1)
        for t=start,finish do mask[t]=true end
    end
    if count<5 then return end
    for t=earliest,latest do
        if samples[t] then values[#values+1]=samples[t] end
    end
    local n=#values
    if n<160 then return end
    table.sort(values)
    local low,high=values[math.ceil(n*0.20)],values[math.ceil(n*0.90)]
    if high-low<8 then return end
    low=math.max(low,high-28)
    local energy,sum,sq={},0,0
    for t=earliest,latest do
        if samples[t] then
            local v=math.max(0,math.min(1,(samples[t]-low)/(high-low)))
            energy[t]=v; sum=sum+v; sq=sq+v*v
        end
    end
    local variance=sq-sum*sum/n
    if variance<1 then return end
    local scores,best,score={},0,-1
    for lag=-40,40 do
        local hits,total=0,0
        for t=earliest,latest do
            if energy[t] and mask[t-lag] then
                hits=hits+1;total=total+energy[t]
            end
        end
        local r=-1
        if hits>n*0.14 and hits<n*0.88 then
            r=(total-hits*sum/n)/math.sqrt(variance*hits*(1-hits/n))
        end
        scores[lag]=r
        if r>score then best,score=lag,r end
    end
    -- Never chase weak, repetitive, or nearly tied peaks.
    if score<0.46 or math.abs(best)==40 then return end
    for lag,r in pairs(scores) do
        if math.abs(lag-best)>5 and score-r<0.10 then return end
    end
    return best,score-scores[0]
end

local function sample()
    if not filtering or not loaded or mp.get_property_bool("pause") or mp.get_property_bool("seeking") then return end
    local now=mp.get_property_number("time-pos")
    if not now then return end
    if clock and (now<clock-0.4 or now>clock+3) then clear() end
    clock=now
    local a,b=mp.get_property_number("sub-start"),mp.get_property_number("sub-end")
    if a and b and a~=lastCue and b>a and b-a<12 then
        lastCue=a
        cues[#cues+1]={a,b}
    end
    if lastCheck and now-lastCheck<1 then return end
    levels(now)
    for i in pairs(samples) do if i<now*10-960 then samples[i]=nil end end
    while cues[1] and cues[1][2]<now-100 do table.remove(cues,1) end
    if lastCheck and now-lastCheck<4 then return end
    lastCheck=now
    local delay=mp.get_property_number("sub-delay",0)
    local lag,gain=estimate(now,delay)
    if not lag then
        candidate=nil
        if #cues>6 then report("Checking") end
        return
    end
    if math.abs(lag)<=2 or gain<0.12 then
        candidate=nil; report("Aligned"); return
    end
    if candidate and math.abs(lag-candidate.lag)<=1 and lastCue~=candidate.cue then
        local nextDelay=delay+lag/10
        if math.abs(nextDelay)<=5 then
            applied=nextDelay
            mp.set_property_number("sub-delay",applied)
            report("Adjusted")
        end
        candidate=nil
    elseif not candidate or math.abs(lag-candidate.lag)>1 then
        candidate={lag=lag,cue=lastCue}
        report("Checking")
    end
end
local timer=mp.add_periodic_timer(0.2,sample)
mp.observe_property("pause","bool",function(_,paused)
    if paused then timer:stop() else timer:resume() end
end)
