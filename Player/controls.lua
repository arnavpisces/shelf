-- Shelf's transport. The strip and its attached panel owns the left mouse button. mpv retains
-- native window dragging, double-click fullscreen and its right-click menu.
local draw = require 'mp.assdraw'
local opened,page,zones=false,nil,{}
local overlay = mp.create_osd_overlay("ass-events")
local gold, white, ink = "59BAFF", "FFFFFF", "181310"
local visible, dragging, enabled = false, false, false
local hover, down, layout, preview
local render, hide, show
local function clamp(x,a,b) return math.min(b,math.max(a,x)) end
local function clock(t)
    t = math.floor(math.max(0,t))
    if t >= 3600 then
        return string.format("%d:%02d:%02d", math.floor(t/3600), math.floor(t/60)%60,t%60)
    end
    return string.format("%d:%02d",math.floor(t/60),t%60)
end

local function geometry()
    local w,h = mp.get_osd_size()
    if not w or w < 2 or h < 2 then return end
    local ratio = math.min(mp.get_property_number("display-hidpi-scale",1), w/480, h/360)
    local width,height = math.floor(w/ratio),math.floor(h/ratio)
    local mid = width/2
    local l = math.max(14,mid-495)
    local r = width-l
    local cy = height-49
    return {w=width,h=height,sx=w/width,sy=h/height,l=l,r=r,cy=cy,mid=mid,
            left=l+23,right=r-23,bar=cy-36,top=cy-55,bottom=height-14,
            buttons={back=mid-62,pause=mid,ahead=mid+62,sub=r-86,full=r-36}}
end

local function hit()
    local g=layout
    if not g then return end
    local x,y=mp.get_mouse_pos()
    x,y=x/g.sx,y/g.sy
    if opened and not dragging then
        for _,z in ipairs(zones) do
            if x>=z.x and x<z.x+z.w and y>=z.y and y<z.y+z.h then return z.id end
        end
    end
    if dragging or (math.abs(y-g.bar)<=14 and x>=g.left-9 and x<=g.right+9) then
        return "seek",clamp((x-g.left)/(g.right-g.left),0,1)
    end
    if math.abs(y-g.cy)<=22 then
        for id,cx in pairs(g.buttons) do
            if math.abs(x-cx)<=22 then return id end
        end
    end
end

local function style(a,x,y,align,color,alpha)
    a:new_event()
    a:pos(x,y)
    a:an(align)
    a:append(string.format("{\\bord0\\shad0\\1c&H%s&\\alpha&H%02X&}",color,alpha or 0))
end
local function start(a,color,alpha)
    style(a,0,0,7,color,alpha)
    a:draw_start()
end
local function box(a,x,y,w,h,r,color,alpha)
    start(a,color,alpha)
    a:round_rect_cw(x,y,x+w,y+h,math.min(r,w/2,h/2))
    a:draw_stop()
end
local function label(a,x,y,size,color,text,align)
    style(a,x,y,align or 5,color)
    a:append(string.format("{\\fnHelvetica Neue\\b600\\fs%d}%s",size,text))
end
local function skip(a,x,y,d,color)
    start(a,color)
    local function arc(radius,from,to,step)
        for i=from,to,step do
            local t=i*math.pi/180
            local px,py=x+d*math.cos(t)*radius,y+2+math.sin(t)*radius
            if i==from and step>0 then a:move_to(px,py) else a:line_to(px,py) end
        end
    end
    arc(15,-34,270,4)
    arc(12.7,270,-34,-4)
    a:move_to(x-1*d,y-17); a:line_to(x+6*d,y-12); a:line_to(x-1*d,y-7)
    a:draw_stop()
    label(a,x,y+2,14,color,"15")
end
local function controls(a,g)
    local x,y=g.mid,g.cy
    local function tint(id) return hover==id and gold or white end
    skip(a,g.buttons.back,y,-1,tint("back"))
    skip(a,g.buttons.ahead,y,1,tint("ahead"))
    box(a,x-21,y-21,42,42,21,tint("pause"))
    start(a,ink)
    if mp.get_property_bool("pause") then
        a:move_to(x-5,y-10); a:line_to(x+10,y); a:line_to(x-5,y+10)
    else
        a:round_rect_cw(x-7,y-9,x-2,y+9,1.5)
        a:round_rect_cw(x+2,y-9,x+7,y+9,1.5)
    end
    a:draw_stop()
    x=g.buttons.sub
    local on=mp.get_property_number("sid") and mp.get_property_bool("sub-visibility")
    local cc=on and gold or tint("sub")
    box(a,x-14,y-10,28,20,4,cc)
    label(a,x,y,15,ink,"CC")
    x=g.buttons.full
    local full=mp.get_property_bool("fullscreen")
    start(a,tint("full"))
    for _,dx in ipairs({-1,1}) do
        for _,dy in ipairs({-1,1}) do
            local x1,x2=math.min(x+dx*3,x+dx*11),math.max(x+dx*3,x+dx*11)
            local y1,y2=math.min(y+dy*3,y+dy*11),math.max(y+dy*3,y+dy*11)
            local ex=(dx>0)~=full and x2-2.5 or x1
            local ey=(dy>0)~=full and y2-2.5 or y1
            a:rect_cw(x1,ey,x2,ey+2.5); a:rect_cw(ex,y1,ex+2.5,y2)
        end
    end
    a:draw_stop()
end
-- All dimensions are in display points, independent of the video resolution.
local panelW,panelH=288,240
local languages={eng="English",en="English",hin="Hindi",hi="Hindi",tam="Tamil",tel="Telugu",
    mal="Malayalam",ben="Bengali",mar="Marathi",kan="Kannada",spa="Spanish",fre="French",
    fra="French",ger="German",deu="German",kor="Korean",jpn="Japanese",ara="Arabic",
    zho="Chinese",chi="Chinese",por="Portuguese",ita="Italian",rus="Russian"}
local palette={"FFFFFF","FFE76A","FFAF69","88F5C9","85DAFF","FF9DC6"}
local function tracks()
    local items={{id="no",name="Off"}}
    local selected=1
    for _,t in ipairs(mp.get_property_native("track-list",{})) do
        if t.type=="sub" then
            local lang=(t.lang or ""):lower()
            local name=languages[lang] or (lang:match("^%a%a%a?$") and lang~="und" and lang:upper()) or "Track"
            local title=(t.title or ""):lower()
            if t.forced then name=name.." · Forced"
            elseif t["hearing-impaired"] or title:find("sdh") then name=name.." · SDH"
            elseif t.external then name=name.." · External"
            elseif title:find("commentary") then name=name.." · Commentary" end
            items[#items+1]={id=tostring(t.id),name=name.."  ·  "..t.id}
            if t.selected and mp.get_property_bool("sub-visibility") then selected=#items end
        end
    end
    return items,selected
end
local function panelArea(g)
    mp.set_mouse_area((g.r-panelW)*g.sx,(g.top-panelH)*g.sy,g.r*g.sx,g.top*g.sy,"shelf-cc")
end
local savedPosition,savedAlign
local function placeCaptions(g)
    if opened then
        savedPosition=savedPosition or mp.get_property_number("sub-pos",100)
        savedAlign=savedAlign or mp.get_property("sub-align-x","center")
        mp.set_property_number("sub-pos",math.min(savedPosition,math.floor(100*(g.top-4)/g.h)))
        mp.set_property("sub-align-x","left")
    elseif savedPosition then
        mp.set_property_number("sub-pos",savedPosition)
        mp.set_property("sub-align-x",savedAlign)
        savedPosition,savedAlign=nil,nil
    end
end
local function subtitles()
    opened=not opened
    placeCaptions(layout)
    page=nil
    if opened then
        panelArea(layout)
        mp.enable_key_bindings("shelf-cc")
        mp.add_forced_key_binding("ESC","close-cc",subtitles)
    else
        mp.disable_key_bindings("shelf-cc")
        mp.remove_key_binding("close-cc")
    end
    show()
end
local function panel(a,g)
    local x,y=g.r-panelW,g.top-panelH
    local dim="C0BCB9"
    local items,index=tracks()
    zones={}
    local function zone(id,l,t,w,h)
        zones[#zones+1]={id=id,x=x+l,y=y+t,w=w,h=h}
        return hover==id and gold or white
    end
    box(a,x,y,panelW,panelH,15,"191614",5)
    box(a,x,y+panelH-16,panelW-18,16,0,"191614",5)
    box(a,g.buttons.sub-14,g.top-1,28,2,1,gold)
    label(a,x+17,y+22,18,white,page and "Choose track" or "Subtitles",4)
    label(a,x+264,y+22,23,zone("close",246,3,38,38),"×")
    if page then
        page=clamp(page,0,math.floor((#items-1)/5))
        for i=1,5 do
            local k=i+5*page
            local t=items[k]
            if t then
                local line=30*i+25
                local color=zone("track"..t.id,10,line-15,268,30)
                if index==k then
                    box(a,x+10,y+line-14,268,28,7,"36302B")
                    label(a,x+258,y+line,16,gold,"✓")
                end
                label(a,x+20,y+line,15,index==k and gold or color,t.name,4)
            end
        end
        label(a,x+18,y+214,15,zone("list",8,195,92,38),"‹  Back",4)
        if page>0 then label(a,x+176,y+214,22,zone("prev",158,195,36,38),"‹") end
        label(a,x+218,y+214,14,dim,(page+1).." / "..math.ceil(#items/5))
        if (page+1)*5<#items then label(a,x+260,y+214,22,zone("next",242,195,36,38),"›") end
        return
    end
    box(a,x+14,y+43,260,32,8,"393533")
    if #items>1 then
        label(a,x+26,y+59,15,zone("list",14,43,260,32),items[index].name,4)
        label(a,x+257,y+58,20,dim,"›")
    else
        label(a,x+25,y+59,14,dim,"Drop a subtitle file onto the video",4)
    end
    local function stepper(title,id,line,value)
        label(a,x+18,y+line,15,dim,title,4)
        box(a,x+122,y+line-14,152,28,7,"302D2B")
        label(a,x+139,y+line,20,zone(id.."-",122,line-16,34,32),"−")
        label(a,x+198,y+line,15,zone(id,156,line-16,84,32),value)
        label(a,x+257,y+line,20,zone(id.."+",240,line-16,34,32),"+")
    end
    local delay=mp.get_property_number("sub-delay",0)
    stepper("Delay","delay",99,math.abs(delay)<0.05 and "0.0 s" or string.format("%+.1f s",delay))
    stepper("Size","size",135,math.floor(mp.get_property_number("sub-scale",1)*100+0.5).."%")
    label(a,x+18,y+172,15,dim,"Colour",4)
    local current=mp.get_property("sub-color","#FFFFFF"):upper():sub(-6)
    for i,rgb in ipairs(palette) do
        local cx=112+i*27
        local color=zone("rgb"..i,cx-13,158,26,28)
        if rgb==current or color==gold then
            box(a,x+cx-11,y+161,22,22,11,color)
            box(a,x+cx-10,y+162,20,20,10,ink)
        end
        box(a,x+cx-8,y+164,16,16,8,rgb:sub(5)..rgb:sub(3,4)..rgb:sub(1,2))
    end
    box(a,x+16,y+193,256,1,0,"393533")
    local auto=mp.get_property_bool("user-data/shelf/auto",true)
    label(a,x+18,y+215,15,zone("auto",12,197,265,37),"Auto-sync",4)
    label(a,x+222,y+215,13,dim,mp.get_property_native("user-data/shelf/sync-status","Listening"),6)
    box(a,x+234,y+205,38,20,10,auto and gold or "55504B")
    box(a,x+(auto and 254 or 236),y+207,16,16,8,auto and ink or white)
end
local function adjust(id)
    if id=="close" then subtitles()
    elseif id=="list" then
        local _,index=tracks()
        if page then page=nil else page=math.floor((index-1)/5) end
    elseif id=="next" then page=page+1
    elseif id=="prev" then page=page-1
    elseif id:match("^track") then
        local sid=id:sub(6)
        mp.set_property("sid",sid)
        if sid~="no" then mp.set_property_bool("sub-visibility",true) end
        page=nil
    elseif id=="auto" then
        mp.commandv("script-message","shelf-sync",mp.get_property_bool("user-data/shelf/auto",true) and "no" or "yes")
    elseif id:match("^delay") then
        mp.commandv("script-message","shelf-sync","no")
        local d=mp.get_property_number("sub-delay",0)+(id=="delay+" and 0.1 or -0.1)
        mp.set_property_number("sub-delay",id=="delay" and 0 or math.floor(d*10+0.5)/10)
    elseif id:match("^size") then
        local s=mp.get_property_number("sub-scale",1)+(id=="size+" and 0.1 or -0.1)
        mp.set_property_number("sub-scale",id=="size" and 1 or clamp(s,0.5,2))
    elseif id:match("^rgb") then
        mp.set_property("sub-ass-override","force")
        mp.set_property("sub-color","#"..palette[tonumber(id:sub(4))])
    end
end

local function active()
    return mp.get_property_bool("vo-configured",false) and not mp.get_property_bool("idle-active",false)
end
render=function()
    local g=layout
    if not visible or not g or not active() then return end
    local duration=mp.get_property_number("duration",0)
    local time=mp.get_property_number("time-pos",0)
    local fraction=duration>0 and clamp(time/duration,0,1) or 0
    if dragging and preview then fraction=preview end
    local len=g.right-g.left
    local a=draw.ass_new()
    box(a,g.l,g.top,g.r-g.l,g.bottom-g.top,18,"151211",23)
    local barH=hover=="seek" and 6 or 4
    local top=g.bar-barH/2
    box(a,g.left,top,len,barH,3,"575452")
    for _,range in ipairs(mp.get_property_native("demuxer-cache-state/seekable-ranges",{})) do
        if duration>0 then
            local from=clamp(range.start/duration,0,1)
            local to=clamp(range["end"]/duration,0,1)
            if to>from then box(a,g.left+from*len,top,(to-from)*len,barH,3,"98938F") end
        end
    end
    if fraction>0 then box(a,g.left,top,len*fraction,barH,3,gold) end
    local knob=hover=="seek" and 7 or 5
    box(a,g.left+fraction*len-knob,g.bar-knob,knob*2,knob*2,knob,gold)
    if preview and duration>0 then
        local px=clamp(g.left+preview*len,g.l+42,g.r-42)
        box(a,px-39,g.bar-48,78,30,8,"151211",8)
        label(a,px,g.bar-33,16,white,clock(preview*duration))
    end
    local timestamp=clock(dragging and fraction*duration or time)
    if g.w>570 and duration>0 then timestamp=timestamp.."  /  "..clock(duration) end
    label(a,g.left,g.cy,16,"ECEAE9",timestamp,4)
    controls(a,g)
    if opened then panel(a,g) end
    overlay.res_x,overlay.res_y=g.w,g.h
    overlay.data=a.text
    overlay:update()
end
local function resize()
    layout=geometry()
    local g=layout
    if not g then return end
    if opened then panelArea(g);placeCaptions(g) end
    mp.set_mouse_area(g.l*g.sx,g.top*g.sy,g.r*g.sx,g.bottom*g.sy,"shelf-bar")
    render()
end
local idle=mp.add_timeout(2.3,function() if not dragging and not opened then hide() end end)
local tick=mp.add_periodic_timer(0.20,function() render() end)
idle:kill(); tick:kill()
hide=function()
    if opened then
        opened=false; page=nil
        placeCaptions(layout)
        mp.disable_key_bindings("shelf-cc")
        mp.remove_key_binding("close-cc")
    end
    if not visible then return end
    visible=false; hover=nil; preview=nil; dragging=false; down=nil
    tick:kill(); idle:kill()
    overlay:remove()
    if enabled then mp.disable_key_bindings("shelf-bar"); enabled=false end
end
show=function()
    if not active() or mp.get_property_bool("user-data/mpv/console/open",false) then return end
    if not layout then resize() end
    if not layout then return end
    if not enabled then mp.enable_key_bindings("shelf-bar"); enabled=true end
    visible=true
    hover,preview=hit()
    idle:kill(); idle:resume()
    if not tick:is_enabled() then tick:resume() end
    render()
end

local function press()
    down,preview=hit()
    dragging=down=="seek"
    show()
end
local function release()
    local id,fraction=hit()
    local action=down
    down=nil;dragging=false
    if action=="seek" and fraction then
        -- A drag issues exactly one request. Avoid downloading every intermediate point.
        local duration=mp.get_property_number("duration",0)
        if duration>0 then
            mp.commandv("no-osd","seek",math.min(duration-0.05,duration*fraction),"absolute+exact")
        end
    elseif action and action==id then
        if id=="pause" then mp.commandv("cycle","pause")
        elseif id=="full" then mp.commandv("cycle","fullscreen")
        elseif id=="sub" then subtitles();return
        elseif id=="back" or id=="ahead" then
            mp.commandv("no-osd","seek",id=="back" and -15 or 15,"relative+exact")
        elseif opened then adjust(id) end
    end
    show()
end
mp.set_key_bindings({{"mouse_move",show},{"mouse_leave",function() if not dragging and not opened then hide() end end}},"shelf-motion","force")
mp.enable_key_bindings("shelf-motion","allow-vo-dragging+allow-hide-cursor")
mp.set_key_bindings({{"mbtn_left",release,press},{"mbtn_left_dbl","ignore"}},"shelf-bar","force")
mp.set_key_bindings({{"mbtn_left",release,press},{"mbtn_left_dbl",release,press}},"shelf-cc","force")
mp.observe_property("osd-dimensions","native",resize)
mp.observe_property("pause","bool",function() if visible then render() end end)
mp.register_event("playback-restart",function() resize(); show() end)
mp.register_event("end-file",hide)
