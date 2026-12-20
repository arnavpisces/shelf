-- Run as an extra test script with Shelf's normal control and sync scripts.
local function snapshot()
    local w,h = mp.get_osd_size()
    if w < 1 then mp.add_timeout(0.3,snapshot); return end
    local scale = math.min(mp.get_property_number("display-hidpi-scale",1),w/480,h/360)
    local x = math.floor(w/2+math.min(w/scale/2-14,495)*scale-86*scale)
    local y = math.floor(h-49*scale)
    mp.commandv("mouse",x,y)
    mp.add_timeout(0.35,function()
        mp.commandv("keydown","MBTN_LEFT")
        mp.commandv("keyup","MBTN_LEFT")
    end)
    mp.add_timeout(1,function()
        mp.commandv("screenshot-to-file",os.getenv("PWD").."/.build/player.png","window")
        mp.commandv("quit")
    end)
end
mp.add_timeout(1.4,snapshot)
mp.add_timeout(7,function() mp.commandv("quit") end)
