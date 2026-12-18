-- PIXEL HUB v3.10 | Client build 2026-12-17 16:16:34
-- Uses existing GUI signals and the game's StateStore.act for economic actions.
-- No anti-cheat bypass or human-input spoofing guarantees.
local Players = game:GetService("Players")
local RS = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local pg = Players.LocalPlayer:WaitForChild("PlayerGui")
local env = getgenv()
if env.PixelHub and env.PixelHub.Stop then
    local ok,result=pcall(env.PixelHub.Stop)
    if not ok or result==false then warn("[Pixel Hub] Close previous hub after cleanup before restarting"); return end
end
-- Stop earlier standalone instances to avoid duplicate inputs.
if env.PixelAutoForge then
    pcall(function() env.PixelAutoForge:Disconnect() end)
    env.PixelAutoForge=nil
end
if type(env.PixelGiftStop)=="function" then pcall(env.PixelGiftStop); env.PixelGiftStop=nil end
if type(env.PixelForgeStop)=="function" then pcall(env.PixelForgeStop); env.PixelForgeStop=nil end
if type(firesignal) ~= "function" then warn("[Pixel Hub] firesignal unavailable") return end
local old = pg:FindFirstChild("PixelHubGUI")
if old then old:Destroy() end
local hub = {alive = true, modules = {}, connections = {}}
env.PixelHub = hub
local function connect(signal, callback)
    local c = signal:Connect(callback)
    table.insert(hub.connections, c)
    return c
end
local function find(parent, name, recursive)
    return parent and parent:FindFirstChild(name, recursive == true)
end
local function visible(o)
    if not o or not o:IsDescendantOf(pg) then return false end
    local p = o
    while p and p ~= pg do
        if p:IsA("GuiObject") and not p.Visible then return false end
        if p:IsA("ScreenGui") and not p.Enabled then return false end
        p = p.Parent
    end
    return p == pg
end
local function screen(o)
    if not visible(o) or not o:IsA("GuiObject") then return false end
    local cam = workspace.CurrentCamera
    if not cam then return false end
    local p, s, v = o.AbsolutePosition, o.AbsoluteSize, cam.ViewportSize
    if s.X<=0 or s.Y<=0 then return false end
    local x1,y1=math.max(0,p.X),math.max(0,p.Y)
    local x2,y2=math.min(v.X,p.X+s.X),math.min(v.Y,p.Y+s.Y)
    local ancestor=o.Parent
    while ancestor and ancestor~=pg do
        if ancestor:IsA("GuiObject") and ancestor.ClipsDescendants then
            local ap,as=ancestor.AbsolutePosition,ancestor.AbsoluteSize
            x1,y1=math.max(x1,ap.X),math.max(y1,ap.Y)
            x2,y2=math.min(x2,ap.X+as.X),math.min(y2,ap.Y+as.Y)
        end
        ancestor=ancestor.Parent
    end
    return x2>x1 and y2>y1
end
local function buttonBy(root, predicate)
    if not root then return nil end
    for _, o in ipairs(root:GetDescendants()) do
        if o:IsA("GuiButton") and visible(o) and predicate(o) then return o end
    end
end
local function byText(root, txt)
    return buttonBy(root, function(o) return o:IsA("TextButton") and o.Text == txt end)
end
-- Resolve art dynamically; an absent key fails closed instead of matching arbitrary images.
local ArtIds
local function artMatches(image, key)
    local expected=ArtIds and ArtIds[key]
    if type(expected)~="string" or expected=="" or type(image)~="string" then return false end
    if image==expected then return true end
    local id=expected:match("^rbxassetid://(%d+)$")
    if not id then return false end
    return image:match("^rbxassetid://(%d+)$")==id
        or image:match("[?&]id=(%d+)")==id
end
local function hasImage(o, key)
    for _, d in ipairs(o:GetDescendants()) do
        if (d:IsA("ImageLabel") or d:IsA("ImageButton")) and artMatches(d.Image,key) then return true end
    end
    return false
end
local function root() return find(pg, "OreEmpire") end
local function weak() return setmetatable({}, {__mode = "k"}) end
local function status(m, msg) m.status = msg end
-- Each module runs independently, has its own cooldown and error handling.
local function register(id, title, description, interval, step, reset)
    local m = {id=id, title=title, description=description, interval=interval, step=step,
        reset=reset, enabled=false, status="Off", count=0, next=0, busy=false, generation=0}
    hub.modules[id] = m
    return m
end
local function emit(m, b, inputBegan)
    if not hub.alive or (not m.enabled and not (m.id=="forge" and hub.smithControlsForge and hub.smithControlsForge())) or not visible(b) then return false end
    local ok, err = pcall(function()
        if inputBegan then
            firesignal(b.InputBegan, {UserInputState=Enum.UserInputState.Begin, UserInputType=Enum.UserInputType.Touch})
        else
            firesignal(b.Activated)
        end
    end)
    if ok then m.count = m.count + 1 else status(m, "Input error: " .. tostring(err)) end
    return ok
end
-- Pace inputs using actual dispatch time (not the earlier scheduler timestamp).
-- Preserve the last attempt across toggles and never catch up by sending bursts.
local function pacedTap(m,b)
    local now=os.clock()
    local due=(m.lastTap or -math.huge)+m.tapGap
    if now<due then m.next=due; return false end
    m.lastTap=now
    m.next=now+m.tapGap
    return emit(m,b)
end
-- 1. FORGE. PERFECT is the zero timing error at ring diameter 74.
-- Fit the shrinking ring and choose the closest available frame to its center.
local forgeField, forgeStates, forgeLast = nil, weak(), -math.huge
local function resetForge()
    forgeField, forgeStates, forgeLast = nil, weak(), -math.huge
end
local function ringOf(b)
    for _, o in ipairs(b:GetChildren()) do
        if o:IsA("Frame") and o.BackgroundTransparency == 1 and o.Size.X.Scale == 0
            and o.Size.Y.Scale == 0 and o:FindFirstChildOfClass("UIStroke") then return o end
    end
end
local function fit(samples)
    local n = #samples
    if n < 2 then return nil end
    local base = samples[n].t
    local sx, sy, xx, xy = 0, 0, 0, 0
    for _, a in ipairs(samples) do
        local x = a.t - base
        sx, sy, xx, xy = sx+x, sy+a.d, xx+x*x, xy+x*a.d
    end
    local den = n*xx-sx*sx
    if den < 1e-10 then return nil end
    local slope = (n*xy-sx*sy)/den
    if slope >= -0.01 then return nil end
    local intercept = (sy-slope*sx)/n
    -- Estimate the center of the timing window; never extrapolate from a bad fit.
    local due=base+(74-intercept)/slope
    local maxResidual=0
    for _,a in ipairs(samples) do
        maxResidual=math.max(maxResidual,math.abs(a.d-(intercept+slope*(a.t-base))))
    end
    return due,-slope,maxResidual
end
local forge = register("forge", "Adaptive Forge", "Aim for PERFECT; start forging manually", 0, function(m, dt)
    local f = find(root(), "ForgeMinigame", true)
    local field = find(f, "Field", true)
    if not visible(field) then resetForge(); status(m,"Waiting for forge"); return end
    if forgeField ~= field then resetForge(); forgeField = field end
    local now = os.clock()
    local target, best = nil, math.huge
    for _, b in ipairs(field:GetChildren()) do
        local idx = tonumber(b.Name:match("^Spot(%d+)$"))
        if idx and b:IsA("TextButton") and visible(b) then
            local r = ringOf(b)
            if r then
                local a = forgeStates[b]
                if not a or a.r ~= r then a={r=r,samples={},lastTry=-math.huge}; forgeStates[b]=a end
                local d=r.Size.X.Offset
                if d ~= a.lastD then
                    a.lastD=d
                    if d>74 and d<192.39 then
                        -- A ring reused or reset must not inherit the previous timing fit.
                        if #a.samples>0 and d>a.samples[#a.samples].d then
                            a.samples={}; a.due=nil; a.speed=nil; a.residual=nil
                        end
                        table.insert(a.samples,{d=d,t=now})
                        if #a.samples>6 then table.remove(a.samples,1) end
                        local due,speed,residual=fit(a.samples)
                        if due then a.due,a.speed,a.residual=due,speed,residual end
                    end
                end
                if idx < best then target={b=b,a=a,d=d}; best=idx end
            end
        end
    end
    if not target then status(m,"Waiting for circle"); return end
    local a=target.a
    status(m,string.format("PERFECT target | Spot %d",best))
    local dispatchNow=os.clock()
    if dispatchNow-forgeLast<0.051 or dispatchNow-a.lastTry<0.065 then return end
    -- At ordinary FPS, the closest available frame is within half a frame of zero.
    -- Use both the regression and the latest actual ring position; avoid early hits
    -- when the fit is noisy, and fall back to the real 74px ring on poor samples.
    local frame=math.clamp(tonumber(dt) or 1/60,1/240,0.10)
    local lead=math.min(frame*0.5,0.025)
    local ready=target.d<=74.001
    if not ready and #a.samples>=3 and a.due and a.speed and a.residual then
        local fromLatest=now+(target.d-74)/a.speed
        local uncertainty=a.residual/a.speed
        if uncertainty<=frame*0.35 and math.abs(a.due-fromLatest)<=frame*0.5 then
            local center=(a.due+fromLatest)*0.5
            ready=center-dispatchNow<=lead
        end
    end
    if ready then
        a.lastTry=dispatchNow
        if emit(m,target.b,true) then forgeLast=dispatchNow end
    end
end,resetForge)
-- 2. PRESENTS. Passive outside events, priority during Blizzard / Present Storm.
local giftSeen=weak()
local giftMode, giftBlocked -- assigned after game modules and modal helpers load
register("gifts","Winter Gifts","Passive normally; event priority",0.10,function(m)
    local mode=giftMode and giftMode() or nil
    if giftBlocked and giftBlocked() then status(m,"Paused for open window"); return end
    local mine=hub.pageReady("Mine")
    if not mine then status(m,"Waiting for unobstructed Mine page"); return end
    local fx=find(find(mine,"Frostpeak"),"Fx")
    if not visible(fx) then status(m,mode and (mode.." | opening Frostpeak") or "Passive | no page switching"); return end
    local target,bestY=nil,-math.huge
    for _, b in ipairs(fx:GetChildren()) do
        if b:IsA("ImageButton") and artMatches(b.Image,"winter_present")
            and not giftSeen[b] and b.Position.Y.Scale>=0.02 and b.Position.Y.Scale<=1.06 and screen(b) then
            -- Older falling presents have less remaining time before despawning.
            local y=b.Position.Y.Scale
            if y>bestY then target,bestY=b,y end
        end
    end
    if target then
        giftSeen[target]=true
        if emit(m,target) then status(m,(mode or "Passive").." | collected input")
        else giftSeen[target]=nil end
    else status(m,(mode or "Passive").." | waiting for gifts") end
end)
-- 3. METEORS. The event creates 54x54 ImageButtons at ZIndex 40 under Mine.
local meteorSeen=weak()
register("meteors","Meteor Shower","Collect visible meteors in Mine",0.15,function(m)
    local mine=hub.pageReady("Mine")
    if not mine or hub.topModal() or visible(find(mine,"Frostpeak")) then
        status(m,"Waiting for unobstructed normal Mine"); return
    end
    status(m,"Waiting for meteors")
    for _, b in ipairs(mine:GetChildren()) do
        if b:IsA("ImageButton") and b.ZIndex==40 and b.Size==UDim2.fromOffset(54,54)
            and b.AnchorPoint==Vector2.new(0.5,0.5) and b.Position.Y.Offset>=0
            and not meteorSeen[b] and screen(b) then
            meteorSeen[b]=true
            if not emit(m,b) then meteorSeen[b]=nil end
            return
        end
    end
end)
-- 4. SLED. Predict the time to the obstacle from its moving warning marker.
local raceSeen=weak()
local raceUI, raceWarning, lastRaceJoin=nil,nil,-math.huge
local JUMP_TARGET=0.36 -- JumpV / Gravity, from the Sled configuration
local RED_FALLBACK_DELAY=0.20
local function resetRace() raceUI,raceWarning=nil,nil; hub.raceGeometry=nil end
local function raceTiming(a,x,now,red,center,dt)
    if not a or x>a.x+1 then a={x=x,t=now,hit=false,samples={}} end
    if x<a.x then a.t=now end
    a.x=x
    local samples=a.samples
    samples[#samples+1]={x=x,t=now}
    while #samples>2 and now-samples[2].t>=0.10 do table.remove(samples,1) end
    local span=now-samples[1].t
    if span>=0.055 then
        local v=(samples[1].x-x)/span
        a.velocity=v>0 and v or nil
    end
    if not red then a.redAt=nil; return a,false,nil end
    a.redAt=a.redAt or now
    if a.hit then return a,false,nil end
    local eta
    if a.velocity and a.velocity>0 and now-a.t<0.15 then
        eta=(x-center)/a.velocity
        return a,eta>=0 and eta<=JUMP_TARGET+math.min(dt*0.5,0.015),eta
    end
    -- If the display has not supplied two movement samples, wait briefly after red.
    return a,now-a.redAt>=RED_FALLBACK_DELAY,nil
end
register("race","Winter Race","Adaptive jumps | auto repeat",0.02,function(m,dt)
    local race=find(pg,"SledRace")
    if race and race:IsA("ScreenGui") and visible(race) then
        if raceUI~=race then raceUI=race; raceWarning=nil; hub.raceGeometry=nil end
        local frame=race:FindFirstChildOfClass("Frame")
        local danger, jump
        if frame then
            for _, o in ipairs(frame:GetChildren()) do
                if o:IsA("TextLabel") and o.Text=="!" then danger=o end
                if o:IsA("TextButton") and o.Text=="" and o.ZIndex==8
                    and o.Size==UDim2.fromScale(1,1) then jump=o end
            end
        end
        if not danger or not jump then status(m,"Race UI not found"); return end
        if not danger.Visible then raceWarning=nil; status(m,"Racing | clear track"); return end
        local now=os.clock()
        local red=danger.TextSize>=51
        -- SledView captures its width and input class at race creation. Do not
        -- move the target merely because the main game changed layout mid-race.
        if not hub.raceGeometry or hub.raceGeometry.frame~=frame then
            hub.raceGeometry={frame=frame,center=frame.AbsoluteSize.X*((UIS.TouchEnabled and not UIS.MouseEnabled) and 0.18 or 0.25)}
        end
        local center=hub.raceGeometry.center
        local shouldJump,eta
        raceWarning,shouldJump,eta=raceTiming(raceWarning,danger.Position.X.Offset,now,red,center,dt or 0.02)
        if shouldJump and emit(m,jump) then
            raceWarning.hit=true; status(m,"Jump | delayed timing")
        elseif raceWarning.hit then status(m,"Racing | jump sent")
        elseif eta then status(m,string.format("Obstacle in %.2fs",eta))
        else status(m,red and "Waiting for later jump" or "Racing | approaching obstacle") end
        return
    end
    if raceUI then resetRace() end
    status(m,"Waiting for race entry")
end,resetRace)
-- 5. WORLD BOSS. Only visible ATTACK! button; no direct server hit calls.
register("boss","World Boss","Attack at native cooldown",0.05,function(m)
    local b=byText(hub.topModal(),"ATTACK!")
    if b and hasImage(b,"ui_strike") and screen(b) then
        status(m,string.format("Attacking | %.2f taps/s target",1/m.tapGap))
        pacedTap(m,b)
    else status(m,"Open active World Boss") end
end)
-- 6. BOOST. Only the ready label, never the active or cooldown label.
local boostLast=-math.huge
register("boost","Mining Boost","Activate ready 2x boost",0.5,function(m)
    local mine=hub.pageReady("Mine")
    if not mine or hub.topModal() or visible(find(mine,"Frostpeak")) then
        status(m,"Waiting for unobstructed normal Mine"); return
    end
    local b=byText(mine,"2x BOOST!")
    if b and screen(b) then
        status(m,"Boost ready")
        if os.clock()-boostLast>=5 then boostLast=os.clock(); emit(m,b) end
    else status(m,"Waiting for ready boost") end
end)
-- 7. MOTHER LODE. Fixed 50ms minimum tap gap; no catch-up bursts.
register("lode","Mother Lode","Independent | 20 taps/s max",0,function(m)
    local gui=find(pg,"MotherLode")
    if not visible(gui) then m.lodeButton=nil; m.next=os.clock()+0.1; status(m,"Waiting for Mother Lode"); return end
    local ev=m.lodeEvent
    if ev then
        local t=workspace:GetServerTimeNow()
        if ev.finished or (ev.endAt and t>=ev.endAt) or (ev.hp and ev.hp<=0) then status(m,"Lode ended"); return end
        if ev.startAt and t<ev.startAt then status(m,"Lode incoming"); return end
    else
        -- Injection during an event: fall back to the real overlay labels.
        local active,done=false,false
        for _,o in ipairs(gui:GetDescendants()) do
            if o:IsA("TextLabel") and visible(o) then
                if o.Text=="MOTHER LODE! HIT IT!" then active=true end
                if o.Text=="SHATTERED!" or o.Text=="IT SANK BACK..." then done=true end
            end
        end
        if not active or done then status(m,"Waiting for active lode"); return end
    end
    local b=m.lodeButton
    if not b or not b:IsDescendantOf(gui) or not visible(b) then
        b=buttonBy(gui,function(o) return o:IsA("TextButton") and o.Text=="" and hasImage(o,"dig_lode") end)
        m.lodeButton=b
    end
    if b and screen(b) then
        status(m,"Hitting | 20 taps/s max"); pacedTap(m,b)
    else status(m,"Lode button not found") end
end)
-- v2: load the game's existing client modules (no remote lookup or bypass).
local RSStorage=game:GetService("ReplicatedStorage")
local shared=RSStorage:WaitForChild("Shared",10)
local client=Players.LocalPlayer:WaitForChild("PlayerScripts"):WaitForChild("Client",10)
assert(shared and client,"Pixel Idle Miner client modules missing")
local cfg=shared:WaitForChild("Config")
ArtIds=require(cfg:WaitForChild("ArtIds"))
local ChangeLog=require(cfg:WaitForChild("ChangeLog"))
local controllers=client:WaitForChild("Controllers")
local gameUI=client:WaitForChild("UI")
local Store=require(controllers.StateStore)
local Nav=require(controllers.NavigationController)
-- Native layout, not device type: phone can also set Nav.wide=true.
-- Track actual geometry changes; phone relayout replaces its table frequently.
do
    local L={mode="Unknown",key=nil,untilAt=0}
    hub.layout=L
    function hub.refreshLayout(now)
        now=now or os.clock()
        local cam=workspace.CurrentCamera
        if not cam then L.mode="Unknown"; L.key=nil; return false end
        local v=cam.ViewportSize
        local phone=Nav.phone
        local mode=phone and "Phone" or (Nav.wide and "Wide" or "Tall")
        local key=table.concat({mode,math.floor(v.X+0.5),math.floor(v.Y+0.5),
            tostring(Nav.pinned or ""),tostring(phone and phone.under or ""),
            tostring(phone and phone.w or ""),tostring(phone and phone.top or "")},":")
        if key~=L.key then
            L.mode,L.key,L.untilAt=mode,key,now+0.36
            L.width,L.height=v.X,v.Y
        end
        return v.X>0 and v.Y>0 and now>=L.untilAt
    end
    function hub.layoutReady() return hub.refreshLayout(os.clock()) end
    function hub.pageSelected(name)
        if Nav.phone then
            if Nav.current~=name then return false end
            if name==Nav.phone.under and visible(find(root(),"PanelDim",true)) then return false end
            return true
        end
        return Nav.current==name or (Nav.wide and Nav.pinned==name)
    end
end
function hub.pageReady(name)
    if not hub.layoutReady() or not hub.pageSelected(name) then return nil end
    local page=Nav.pages and Nav.pages[name]
    if not visible(page) or not page:IsA("GuiObject") or not screen(page) then return nil end
    -- Native NavigationController animates pages to the center over 0.32s.
    local p=page.Position
    if math.abs(p.X.Scale-0.5)>0.002 or math.abs(p.Y.Scale)>0.002
        or math.abs(p.X.Offset)>1 or math.abs(p.Y.Offset)>1 then return nil end
    return page
end
local Formula=require(shared.Formulas)
local Config=require(cfg.GameConfig)
local Workers=require(cfg.Miners)
local Shafts=require(cfg.Shafts)
local Materials=require(cfg.Materials)
local Winter=require(cfg.Winter)
local Dig=require(cfg.DigSite)
local Alchemy=require(cfg.Alchemy)
local Items=require(cfg.Items)
local Adventure=require(cfg.Adventure)
-- Configured rates in the current client: boss 0.15s, lode 8/s.
local function positiveRate(v,fallback)
    return type(v)=="number" and v>0 and v<math.huge and v or fallback
end
hub.modules.boss.tapGap=positiveRate(Adventure.Boss.hitCooldown,0.15)
hub.modules.lode.nativeRate=positiveRate(Dig.Lode.rate,8) -- native configuration
hub.modules.lode.tapGap=0.05 -- 20 local attempts/s maximum
-- Observe native event timestamps / HP; do not send additional remote calls.
do
    local m=hub.modules.lode
    local remote=find(find(RSStorage,"Remotes"),"Lode")
    if remote and remote:IsA("RemoteEvent") then
        connect(remote.OnClientEvent,function(p)
            if type(p)~="table" then return end
            if p.t=="warn" then
                m.lodeEvent={startAt=tonumber(p.startAt),endAt=tonumber(p.endAt),hp=tonumber(p.hp)}
                m.lodeButton=nil; m.next=0
            elseif m.lodeEvent and p.t=="hp" then m.lodeEvent.hp=tonumber(p.hp)
            elseif p.t=="broken" or p.t=="gone" then
                m.lodeEvent=m.lodeEvent or {}; m.lodeEvent.finished=true; m.lodeButton=nil
            end
        end)
    end
end
local DigView=require(gameUI.DigView)
local AdventureView=require(gameUI.AdventureView)
local Popup=require(gameUI.Popup)
local EventConfig=require(cfg.Events)
-- v3: bounded planning and session helpers. All new spending options are opt-in.
do
    local V={horizon=900,depth=3,transport=false,storage=false,unlock=false,dry=false,eco=false,
        reserves={},targets={},profiles={},switchProfiles={},eventPolicy="Gifts first",logs={},history={},session={started=os.clock(),goldIn=0,goldOut=0},
        petGoal="mining",gearGoal="DPS",saveMessage="Not saved",settingsVersion=1,resume=true,language="en"}
    hub.v3=V
    local Http=game:GetService("HttpService")
    V.path="PixelHub_v3_"..tostring(game.PlaceId).."_"..tostring(Players.LocalPlayer.UserId)..".json"
    function V.log(tag,msg)
        local key=tag..": "..tostring(msg)
        if V.lastLog==key and os.clock()-(V.lastLogAt or 0)<3 then return end
        V.lastLog=key; V.lastLogAt=os.clock()
        V.logs[#V.logs+1]=os.date("%H:%M:%S").." "..key
        if #V.logs>60 then table.remove(V.logs,1) end
    end
    function V.num(v,lo,hi,default)
        v=tonumber(v); if not v or v~=v or v==math.huge or v==-math.huge then return default end
        return math.clamp(math.floor(v),lo,hi)
    end
    function V.reserve(id) return V.num(V.reserves[id],0,1e15,0) end
    function V.available(s,id,forBrew)
        local n=(s.materials or {})[id] or 0
        local r=V.reserve(id)
        if forBrew and hub.smithOrders then
            local q=hub.smithOrders.queue[1]
            r=r+(q and q.ores and q.ores[id] or 0)
        end
        return math.max(0,n-r)
    end
    function V.saleConflict(s)
        for id in pairs(V.reserves) do
            if V.reserve(id)>0 and s.autoSell and s.autoSell.ores and s.autoSell.ores[id] then return id end
        end
        local q=hub.smithOrders and hub.smithOrders.queue[1]
        if q then for id,n in pairs(q.ores) do if n>0 and s.autoSell and s.autoSell.ores and s.autoSell.ores[id] then return id end end end
    end
    -- Stable per-account filename; v3.0 files are accepted without migration.
    -- Always persist both queues; journal in-flight jobs before spending.
    local function valid(data)
        return type(data)=="table" and data.version==1 and data.account==V.path
    end
    local function diskRead(path)
        if type(readfile)~="function" then return nil end
        local ok,data=pcall(function() return Http:JSONDecode(readfile(path)) end)
        return ok and valid(data) and data or nil
    end
    local function stable(x)
        if type(x)~="table" then return type(x)..":"..tostring(x) end
        local keys={}; for k in pairs(x) do keys[#keys+1]=k end
        table.sort(keys,function(a,b) return type(a)..tostring(a)<type(b)..tostring(b) end)
        local out={"{"}; for _,k in ipairs(keys) do
            local a,b=stable(k),stable(x[k]); out[#out+1]=#a..":"..a..#b..":"..b
        end; out[#out+1]="}"; return table.concat(out)
    end
    function V.read()
        local data=env.PixelHubV3Settings
        if not valid(data) then data=nil end
        local queueBackup=valid(data) and type(data.queues)=="table" and data or nil
        local function consider(d)
            if not valid(d) then return end
            if type(d.queues)=="table" and (not queueBackup or (tonumber(d.revision) or 0)>=(tonumber(queueBackup.revision) or 0)) then queueBackup=d end
            if not data or (tonumber(d.revision) or 0)>=(tonumber(data.revision) or 0) then data=d end
        end
        consider(diskRead(V.path..".bak")); consider(diskRead(V.path))
        if not valid(data) then V.saveMessage="No saved settings yet"; return end
        V.revision=tonumber(data.revision) or 0
        if data.horizon==300 or data.horizon==900 or data.horizon==3600 then V.horizon=data.horizon end
        V.depth=V.num(data.depth,3,5,3)
        for _,k in ipairs({"transport","storage","unlock","eco","dry"}) do V[k]=data[k]==true end
        V.resume=data.resume~=false
        V.language=data.language=="ru" and "ru" or "en"
        if data.eventPolicy=="Gifts first" or data.eventPolicy=="Boss first" then V.eventPolicy=data.eventPolicy end
        if type(data.petGoal)=="string" and table.find({"mining","damage","gold","drop","hp","raid"},data.petGoal) then V.petGoal=data.petGoal end
        if type(data.gearGoal)=="string" and table.find({"DPS","Tank","Raid","Speed"},data.gearGoal) then V.gearGoal=data.gearGoal end
        for _,k in ipairs({"reserves","targets"}) do
            if type(data[k])=="table" then for id,n in pairs(data[k]) do
                if type(id)=="string" and (Materials.ById[id] or Items.ById[id] or Alchemy.ById[id]) then V[k][id]=V.num(n,0,1e15,0) end
            end end
        end
        if type(data.profiles)=="table" then for k,p in pairs(data.profiles) do
            if type(k)=="string" and type(p)=="table" and type(p.gear)=="table" and type(p.pets)=="table" then V.profiles[k]=p end
        end end
        if type(data.switchProfiles)=="table" then V.switchProfiles=data.switchProfiles end
        V.queueHold={}
        V.savedQueues=type(data.queues)=="table" and data.queues or (data.queuesUncertain and queueBackup and queueBackup.queues or nil)
        for _,id in ipairs({"forge","brew"}) do
            if (type(data.queueHold)=="table" and data.queueHold[id]==true) or (type(data.queueInFlight)=="table" and data.queueInFlight[id]==true) or data.queuesUncertain==true then
                V.queueHold[id]=true
            end
        end
        if data.queuesUncertain and not V.savedQueues then V.queueLegacyLost=true end
        if type(data.potions)=="table" then V.savedPotions=data.potions end
        if type(data.switches)=="table" then V.savedSwitches=data.switches end
        V.mineRecovery={}
        if type(data.mineRecovery)=="table" then
            for _,id in ipairs({"mine","wintermine"}) do if data.mineRecovery[id]==true then V.mineRecovery[id]=true end end
        end
        V.savedRecipe=data.selectedRecipe; V.savedBatch=data.batch
        V.saveMessage="Settings loaded; "..(V.resume and V.savedSwitches and "restoring switches" or "switches OFF")
    end
    function V.save(force)
        if V.saving then return false end
        local switches={}; for id,m in pairs(hub.modules) do if id~="loadouts" then switches[id]=m.enabled==true end end
        local data={version=1,account=V.path,horizon=V.horizon,depth=V.depth,transport=V.transport,storage=V.storage,unlock=V.unlock,eco=V.eco,dry=V.dry,resume=V.resume,language=V.language,
            reserves=V.reserves,targets=V.targets,profiles=V.profiles,switchProfiles=V.switchProfiles,eventPolicy=V.eventPolicy,potions=hub.potions,
            petGoal=V.petGoal,gearGoal=V.gearGoal,switches=switches,selectedRecipe=hub.selectedRecipe,batch=hub.batch,mineRecovery=V.mineRecovery or {}}
        local Q=hub.smithOrders
        local a=Q and (Q.pending or Q.nativePending)
        data.queues={brew=hub.queue or {},forge=Q and Q.queue or {}}
        data.queueHold=V.queueHold or {}
        data.queueInFlight={brew=V.brewInFlight==true,forge=a~=nil and not a.recorded and Q.queue[1]==a.order or false}
        local sig=stable(data); local now=os.clock()
        if not force and sig==V.lastSignature and (V.lastDiskOK or now-(V.lastWriteAt or 0)<15 or type(writefile)~="function") then return V.lastDiskOK end
        data.revision=(V.revision or 0)+1
        local ok,encoded=pcall(function() return Http:JSONEncode(data) end)
        if not ok then V.saveMessage="Settings encoding failed"; V.log("Save",encoded); return false end
        local decodedOK,decoded=pcall(function() return Http:JSONDecode(encoded) end)
        if not decodedOK then V.log("Save",decoded); return false end
        env.PixelHubV3Settings=decoded; V.revision=data.revision; V.lastSignature=sig; V.lastWriteAt=now
        if data.queues then V.savedQueues=decoded.queues end
        V.lastDiskOK=false; V.saving=true
        if type(writefile)=="function" then
            local wrote,err=pcall(function()
                local prev=diskRead(V.path)
                if prev then writefile(V.path..".bak",Http:JSONEncode(prev)) end
                writefile(V.path,encoded)
                if type(readfile)=="function" then
                    local check=diskRead(V.path)
                    assert(check and check.revision==data.revision,"disk readback failed")
                end
            end)
            V.lastDiskOK=wrote
            V.saveMessage=wrote and "Auto-saved locally (per account)" or "Memory only: disk unavailable"
            if not wrote then V.log("Save",err) end
        else V.saveMessage="Memory only: executor has no writefile" end
        V.saving=false
        return V.lastDiskOK
    end
    V.read()
    V.queueHold=V.queueHold or {}
    function V.queueChanged()
        if not V.readyToSave then return end
        V.nextSaveCheck=0
        local ok,err=pcall(V.save,false)
        if not ok then V.log("Queue save",err) end
    end
    function V.queueNotice()
        local h=V.queueHold
        local msg="Queues: "..#hub.smithOrders.queue.." forge / "..#hub.queue.." brew"
        if h.forge or h.brew then
            msg=msg.." | Review "..(h.forge and "forge " or "")..(h.brew and "brew" or "").." before enabling."
        end
        if V.queueLegacyLost then msg=msg.." Old snapshot missing." end
        return msg
    end
    V.forgeStats={starts=0,visible=0,mythic=0,ore=0}
    function V.forgeResult(a,q)
        if a.statCounted then return end; a.statCounted=true
        local f=V.forgeStats; f.visible=f.visible+1; if q=="Mythic" then f.mythic=f.mythic+1 end
        for _,n in pairs(a.order.ores) do f.ore=f.ore+n end
    end
    function V.stats(s)
        local ss=V.session; local g=s and s.gold
        if type(g)~="number" then return end
        if ss.lastGold then local d=g-ss.lastGold; if d>0 then ss.goldIn=ss.goldIn+d else ss.goldOut=ss.goldOut-d end end
        ss.lastGold=g
        local t=os.clock()
        if not ss.lastSample or t-ss.lastSample>=15 then
            ss.lastSample=t; V.history[#V.history+1]={t=t,g=g}
            if #V.history>48 then table.remove(V.history,1) end
        end
    end
end

-- Match ReplicatedStorage.Shared.Util.fmt from the current client.
-- Keep calculations and numeric inputs untouched; formatting is display-only.
do
    local ok,util=pcall(function() return require(shared.Util) end)
    if ok and type(util)=="table" and type(util.fmt)=="function" then
        hub.numberFormat=util.fmt
    else
        local suffix={"","K","M","B","T","Qa","Qi","Sx","Sp","Oc","No","Dc"}
        hub.numberFormat=function(n)
            if math.abs(n)<1000 then
                return n==math.floor(n) and tostring(n) or string.format("%.1f",n)
            end
            local i=1
            while math.abs(n)>=1000 and i<#suffix do
                n=n/1000; i=i+1
            end
            return string.format(math.abs(n)>=100 and "%.0f%s" or "%.1f%s",n,suffix[i])
        end
    end
end
local function fmt(n)
    n=tonumber(n)
    if not n or n~=n then return "--" end
    if n==math.huge then return "inf" end
    if n==-math.huge then return "-inf" end
    -- Preserve small fractional stat precision while matching the game's large numbers.
    if math.abs(n)<1 and n~=0 then return string.format("%.2f",n) end
    return hub.numberFormat(n)
end
-- All economic actions share a lock. Wait for a new state before acting again.
local actionBusy, actionSnapshot, actionTime=false,nil,-math.huge
local function act(m,name,...)
    local owner=hub.mineTransaction
    if owner and owner~=m and owner.enabled and not hub.v3.dry then return nil end
    if not hub.alive or (not m.enabled and not m.cleanup) or actionBusy then return nil end
    if os.clock()-actionTime<1 then return nil end
    if Store.state==actionSnapshot then
        if os.clock()-actionTime>=8 then status(m,"Waiting for fresh server state") end
        return nil
    end
    if name=="brew" and hub.v3.saving then return nil end
    actionBusy=true; actionSnapshot=Store.state; actionTime=os.clock()
    if name=="brew" then
        hub.v3.brewInFlight=true
        hub.v3.queueChanged()
    end
    local ok,res=pcall(Store.act,name,...)
    actionBusy=false; actionTime=os.clock()
    if not ok then hub.v3.log(m.id,tostring(res)); status(m,"Request failed: "..tostring(res)); return false end
    if res and res.ok then m.count=m.count+1; return true,res end
    -- A definitive refusal may not publish a new state. Do not deadlock all modules.
    if res and res.ok==false and res.msg and res.msg~="Connection problem" then actionSnapshot=nil end
    hub.v3.log(m.id,name..": "..tostring(res and res.msg or "no reply")); status(m,"Rejected: "..tostring(res and res.msg or "no reply")); return false,res
end
-- Navigation uses the game's own pages and buttons. Don't interrupt active forge/race.
local function inForge() return visible(find(root(),"ForgeMinigame",true)) end
local function inRace() return visible(find(pg,"SledRace")) end
local function raidRoot()
    local r=find(root(),"Delve",true)
    if r and r:IsA("TextButton") and visible(r) then return r end
end
local function modal()
    if not Popup.root then return nil end
    local top
    for _,o in ipairs(Popup.root:GetChildren()) do
        if o:IsA("TextButton") and o.ZIndex==50 and visible(o) then top=o end
    end
    return top
end
hub.topModal=modal
giftMode=function()
    local now=Store.now()
    if not Winter.active(now) or not Store.state or not Store.state.winter then return nil end
    if now<(RSStorage:GetAttribute("WinterStorm") or 0) then return "Present Storm" end
    local _,event=EventConfig.active(now)
    if event=="blizzard" then return "Blizzard" end
end
giftBlocked=function() return modal()~=nil or inForge() or inRace() or raidRoot()~=nil end
local navLast=-math.huge
local ownedModal, ownedType
local function closePopup(p)
    if not p or not p.Parent then return true end
    if modal()~=p or not hub.layoutReady() then return false end
    for _,o in ipairs(p:GetDescendants()) do
        if o:IsA("GuiButton") and o:GetAttribute("Skin")=="close" and screen(o) then
            local ok=pcall(firesignal,o.Activated)
            if ok then navLast=os.clock(); return true end
            return false
        end
    end
    return false
end
local function closeOwned()
    if not ownedModal or not ownedModal.Parent then ownedModal,ownedType=nil,nil; return true end
    if closePopup(ownedModal) then ownedModal,ownedType=nil,nil; return true end
    return false
end
local function openPage(name)
    if inForge() or inRace() or raidRoot() or modal() then return false end
    if not hub.layoutReady() then return false end
    if hub.pageReady(name) then return true end
    if Nav.current==name or (not Nav.phone and Nav.wide and Nav.pinned==name) then return false end
    if os.clock()-navLast<0.4 then return false end
    local entry=Nav.buttons and Nav.buttons[name]
    if not entry or entry.hidden or not Nav.pages or not Nav.pages[name] then return false end
    Nav.select(name); navLast=os.clock(); return false
end
local function frostOpen(want)
    if not openPage("Mine") then return false end
    local mine=hub.pageReady("Mine")
    if not mine then return false end
    local frost=find(mine,"Frostpeak")
    if visible(frost)==want then return true end
    if os.clock()-navLast<1 then return false end
    if want and (not frost or not Winter.active(Store.now())) then return false end
    local b
    if want then
        b=buttonBy(find(mine,"WorldToggle"),function(o) return o:IsA("ImageButton") and artMatches(o.Image,"winter_frostpeak") end)
    else
        b=buttonBy(find(frost,"WorldToggle"),function(o) return o:IsA("ImageButton") end)
    end
    if b and screen(b) then pcall(firesignal,b.Activated); navLast=os.clock() end
    return false
end
local function openModal(kind)
    if inForge() or inRace() then return false end
    local current=modal()
    if current then
        if current==ownedModal and ownedType==kind then return true end
        if current==ownedModal then closeOwned() end
        return false
    end
    if os.clock()-navLast<1 or not frostOpen(false) then return false end
    navLast=os.clock()
    if kind=="blast" then DigView.open("blast") else AdventureView.worldBoss() end
    ownedModal=modal(); ownedType=kind
    return false
end
-- Mine optimizer v2.12: live economy; personal upgrades restricted to the final miner tier.
-- The transport allocation is an estimate based on proportional output, not server code.
local function copy(t) local x={} for k,v in pairs(t) do x[k]=v end return x end
local function cloneShaft(s)
    local result=copy(s); result.miners={}
    for i,w in ipairs(s.miners) do result.miners[i]=copy(w) end
    return result
end
local Econ={}
function Econ.betterMiner(candidate,current)
    local a,b
    for i,w in ipairs(Workers.List) do if w.id==candidate then a=i end; if w.id==current then b=i end end
    return a~=nil and b~=nil and a>b
end
-- Both normal and winter mines use the same ordered miner configuration.
-- Fail closed if the roster is missing; never fall back to upgrading a lower tier.
function Econ.canUpgradeMiner(worker)
    local list=Workers.List
    local last=type(list)=="table" and list[#list] or nil
    return worker~=nil and last~=nil and last.id~=nil and worker.t==last.id
        and type(worker.l)=="number" and worker.l<Config.MaxMinerLevel
end
-- Batch roster changes. Prices depend on the headcount immediately BEFORE each hire.
-- Sell highest indices first: UI refund estimate uses the original slot index.
function Econ.roster(sh)
    local out={tostring(sh.level)}
    for _,w in ipairs(sh.miners) do out[#out+1]=tostring(w.t)..":"..tostring(w.l) end
    return table.concat(out,"|")
end
function Econ.package(f,i,sh,sells,worker,count,cap)
    local x=cloneShaft(sh); local sales={}; local refund,gross=0,0
    for _,j in ipairs(sells) do sales[#sales+1]=j end
    table.sort(sales,function(a,b) return a>b end)
    for _,j in ipairs(sales) do
        local w=x.miners[j]
        if not w or not Econ.betterMiner(worker,w.t) then return nil end
        refund=refund+math.floor(f.hireCost(i,w.t,j-1)*.5)
        table.remove(x.miners,j)
    end
    if count<1 or #x.miners+count>cap then return nil end
    for _=1,count do
        gross=gross+f.hireCost(i,worker,#x.miners)
        x.miners[#x.miners+1]={t=worker,l=1}
    end
    if gross~=gross or gross==math.huge then return nil end
    return x,{sales=sales,worker=worker,count=count,gross=gross,refund=refund,net=math.max(0,gross-refund),before=Econ.roster(sh),after=Econ.roster(x),actions=#sales+count}
end
function Econ.packages(f,i,sh,cap,emitCandidate,light)
    -- Bounded search: marginal production loss and estimated refund order give two
    -- alternative sell sets for each number of removed lower-tier workers.
    local baseline=f.shaftRate(sh,i)
    local loss={}
    for j,w in ipairs(sh.miners) do
        local x=cloneShaft(sh); table.remove(x.miners,j)
        loss[j]=baseline-f.shaftRate(x,i)
    end
    for _,target in ipairs(Workers.List) do
        local eligible={}
        for j,w in ipairs(sh.miners) do if Econ.betterMiner(target.id,w.t) then eligible[#eligible+1]=j end end
        table.sort(eligible,function(a,b) if loss[a]==loss[b] then return a>b end return loss[a]<loss[b] end)
        local sets={eligible}
        if not light and #eligible>1 then
            local alt={}; for _,j in ipairs(eligible) do alt[#alt+1]=j end
            table.sort(alt,function(a,b)
                local ra=f.hireCost(i,sh.miners[a].t,a-1); local rb=f.hireCost(i,sh.miners[b].t,b-1)
                if ra==rb then return loss[a]<loss[b] end; return ra>rb
            end)
            sets[#sets+1]=alt
        end
        local seen={}
        for _,ordered in ipairs(sets) do
            local sold={}
            for k=0,#ordered do
                if k>0 then sold[#sold+1]=ordered[k] end
                local key={}; for _,j in ipairs(sold) do key[#key+1]=j end; table.sort(key); key=table.concat(key,",")
                if not seen[key] then
                    seen[key]=true
                    local space=cap-#sh.miners+k
                    for count=(k==0 and 2 or 1),space do
                        local x,p=Econ.package(f,i,sh,sold,target.id,count,cap)
                        if p and f.shaftRate(x,i)>baseline then emitCandidate(x,p) end
                    end
                end
            end
        end
    end
end
function Econ.model(s,winter)
    local f=winter and Winter.F or Formula
    local defs=winter and Winter.Shafts or Shafts
    local values=winter and Winter.OreById or Materials.ById
    local view=winter and s.winter or s
    local now=Store.now()
    local rates=f.mining(s)
    local sale=s.autoSell
    local selected=not winter and sale and sale.on==true
    local prices,signature={},{}
    local allValue,saleValue=0,0
    for id,n in pairs(rates.rates) do
        local v=values[id] and tonumber(values[id].value) or 0
        local price=(not selected or (sale.ores and sale.ores[id]==true)) and v or 0
        prices[id]=price
        allValue=allValue+n*v; saleValue=saleValue+n*price
        signature[#signature+1]=id..":"..tostring(price)
    end
    table.sort(signature)
    local temporary=1
    local expiry=math.huge
    local function boost(mult,untilT)
        temporary=temporary*mult
        if mult>1 then expiry=math.min(expiry,tonumber(untilT) or now) end
    end
    local _,event,eventEnd=EventConfig.active(now)
    if winter then
        if Winter.F.boosted(s,now) then boost(2,view.boostUntil) end
        if event=="blizzard" then boost(2,eventEnd) end
    else
        if Formula.boosted(s,now) then boost(2,s.boost and s.boost.untilT) end
        if event=="goldRush" then boost(EventConfig.mult("mining"),eventEnd) end
        local buff=Formula.buff(s,"mining",now)
        if buff>0 then
            local buffEnd=math.huge
            for id,t in pairs(s.buffs or {}) do
                local recipe=Alchemy.ById[id]
                if recipe and recipe.buff and recipe.buff.mining==buff and t>now then buffEnd=math.min(buffEnd,t) end
            end
            boost(1+buff,buffEnd==math.huge and now or buffEnd)
        end
    end
    local function delivered(value,total)
        return total>0 and value*math.min(1,rates.transport/total) or 0
    end
    local current=delivered(saleValue,rates.total)
    local potential=delivered(allValue,rates.total)
    local raw=0; local rawByShaft={}
    for i,shaft in ipairs(view.shafts) do
        rawByShaft[i]=f.shaftRate(shaft,i); raw=raw+rawByShaft[i]
    end
    local multiplier=raw>0 and rates.total/raw or (winter and f.miningMult(s,now) or Formula.miningMult(s)*temporary)
    local mode=winter and "Snowflakes" or selected and "Selected auto-sell ores" or "Manual sale estimate"
    local signatureKey=mode.."/"..table.concat(signature,",")
    return {f=f,defs=defs,prices=prices,total=rates.total,transport=rates.transport,stored=rates.stored,cap=rates.cap,
        weighted=saleValue,current=current,stable=current/temporary,potential=potential,temporary=temporary,
        boostLeft=expiry==math.huge and 0 or math.max(0,expiry-now),multiplier=multiplier,raw=rawByShaft,
        mode=mode,signature=signatureKey,selected=selected}
end
function Econ.gain(model,i,shaft)
    local id=model.defs[i].material
    local delta=(model.f.shaftRate(shaft,i)-model.raw[i])*model.multiplier
    local total=model.total+delta
    local weighted=model.weighted+delta*(model.prices[id] or 0)
    local nextRate=total>0 and weighted*math.min(1,model.transport/total) or 0
    return (nextRate-model.current)/model.temporary
end
local cashHistory={normal={},winter={}}
local function sampleCash(s)
    if not s then return end
    local now=os.clock()
    for key,h in pairs(cashHistory) do
        local winter=key=="winter"
        local v=winter and s.winter or s
        if (not winter or s.winter) and v.shafts and v.warehouse and v.transportLevel and v.storageLevel and (winter or s.prestige) then
            local balance=winter and v.snow or v.gold
            if type(balance)=="number" and (not h.last or now-h.last>=1) then
                local ok,model=pcall(Econ.model,s,winter)
                if ok then
                    if not h.last or now-h.last>15 or h.signature~=model.signature then
                        h.samples={}; h.signature=model.signature
                    else
                        local dt=now-h.last
                        local delta=math.max(0,balance-h.balance)
                        -- Sales of workers and unrelated rewards are not guaranteed mining income.
                        -- The aggregate estimate below is capped at modeled sale production.
                        if h.ignoreUntil and now<h.ignoreUntil then delta=0 end
                        table.insert(h.samples,{t=now,dt=dt,gain=delta,model=(h.model+model.current)*0.5*dt})
                    end
                    h.last=now; h.balance=balance; h.model=model.current
                    while #h.samples>0 and now-h.samples[1].t>45 do table.remove(h.samples,1) end
                end
            end
        else h.last=nil; h.samples=nil end
    end
end
local function cashRate(winter)
    local h=cashHistory[winter and "winter" or "normal"]
    local total,seconds,model,positive=0,0,0,0
    for _,v in ipairs(h.samples or {}) do
        total=total+v.gain; seconds=seconds+v.dt; model=model+v.model
        if v.gain>0 then positive=positive+1 end
    end
    if seconds<12 then return 0,false,0 end
    local real=total/seconds
    -- One payout does not establish a reliable recurring income.
    if positive<2 or model<=0 then return real,true,0 end
    return real,true,math.min(1,total/model)
end
function Econ.eta(missing,current,stable,boostLeft)
    if missing<=0 then return 0 end
    if current<=0 and stable<=0 then return math.huge end
    local boostedCash=current*boostLeft
    if current>0 and missing<=boostedCash then return missing/current end
    if stable<=0 then return math.huge end
    return boostLeft+math.max(0,missing-boostedCash)/stable
end
-- Rolling beam search: simulate cash, shaft composition and shared transport.
-- Bounded CPU budget; first action only, recompute on confirmed state changes.
function Econ.beam(s,winter,base,conversion,money)
    local V=hub.v3
    local f,defs=base.f,base.defs
    local view=winter and s.winter or s
    local horizon=V.horizon
    local function price(id)
        local mats=winter and Winter.OreById or Materials.ById
        if base.selected and not (s.autoSell.ores and s.autoSell.ores[id]) then return 0 end
        return mats[id] and mats[id].value or 0
    end
    local function income(n)
        if n.total<=0 then return 0 end
        return math.max(0,n.weighted*math.min(1,n.transport/n.total)/base.temporary*conversion)
    end
    local function cash(n,t)
        local b=math.max(0,math.min(t,base.boostLeft-n.time))
        return income(n)*(t+b*(base.temporary-1))
    end
    local rootNode={shafts=view.shafts,tl=view.transportLevel,total=base.total,weighted=base.weighted,transport=base.transport,
        balance=money,time=0,steps={},raw=base.raw,firstFree=not winter and f.freeHire(s,1,Workers.List[1].id)}
    local initial=money+cash(rootNode,horizon)
    local best,bestValue=nil,initial
    local deadline=os.clock()+(V.eco and .008 or .035)
    local function enumerate(n)
        local list={}
        local function add(i,x,kind,cost,need,worker,idx,refund,extra)
            if not cost or not need or cost~=cost or need~=need or cost<0 or need<0 or need==math.huge then return end
            local nextN=copy(n); nextN.steps={}; for j,a in ipairs(n.steps) do nextN.steps[j]=a end
            if kind=="transport" then
                nextN.tl=n.tl+1; nextN.transport=n.transport*f.transportRate(nextN.tl)/f.transportRate(n.tl)
            else
                local newRaw=f.shaftRate(x,i); local delta=(newRaw-(n.raw[i] or 0))*base.multiplier
                nextN.total=n.total+delta; nextN.weighted=n.weighted+delta*price(defs[i].material)
                nextN.shafts=copy(n.shafts); nextN.shafts[i]=x; nextN.raw=copy(n.raw); nextN.raw[i]=newRaw
                if kind=="hire" and cost==0 then nextN.firstFree=false end
            end
            local gain=income(nextN)-income(n)
            if gain<=math.max(1e-8,income(n)*1e-10) then return end
            local wait=Econ.eta(math.max(0,need-n.balance),income(n)*(n.time<base.boostLeft and base.temporary or 1),income(n),math.max(0,base.boostLeft-n.time))
            if wait==math.huge or wait~=wait then return end
            local delay=kind=="batch" and (extra.actions*2+2) or ((kind=="replace" or kind=="unlock") and 4 or 2)
            if n.time+wait+delay>horizon then return end
            -- Conservatively assume no additional income while changing a roster.
            nextN.balance=math.max(0,n.balance+cash(n,wait)-cost)+(kind=="batch" and 0 or cash(nextN,delay))
            nextN.time=n.time+wait+delay
            local sh=n.shafts[i]
            local a={shaft=i,kind=kind,cost=cost,need=need,worker=worker,idx=idx,gain=gain,wait=wait,payback=cost/gain,finish=nextN.time,rateAfter=income(nextN),
                score=wait+cost/gain,refund=refund,fromLevel=sh and sh.level,oldWorker=idx and sh and sh.miners[idx].t,
                oldLevel=idx and sh and sh.miners[idx].l,transportLevel=n.tl,package=extra}
            nextN.steps[#nextN.steps+1]=a
            nextN.value=nextN.balance+cash(nextN,horizon-nextN.time)
            list[#list+1]=nextN
            if nextN.value>bestValue+math.max(1e-6,math.abs(initial)*1e-12) then bestValue=nextN.value; best=nextN end
        end
        for i,sh in ipairs(n.shafts) do
            if n~=rootNode and os.clock()>deadline and #list>0 then break end
            if sh.level<Config.MaxShaftLevel then local x=cloneShaft(sh); x.level=x.level+1; local c=f.shaftUpgradeCost(i,sh.level); add(i,x,"shaft",c,c) end
            for j,w in ipairs(sh.miners) do if Econ.canUpgradeMiner(w) then
                local x=cloneShaft(sh); x.miners[j].l=w.l+1; local c=f.minerUpgradeCost(i,w); add(i,x,"upgrade",c,c,w.t,j)
            end end
            for _,w in ipairs(Workers.List) do
                if #sh.miners<f.maxMiners(s) then
                    local x=cloneShaft(sh); table.insert(x.miners,{t=w.id,l=1})
                    local c=n.firstFree and i==1 and w.id==Workers.List[1].id and 0 or f.hireCost(i,w.id,#sh.miners)
                    add(i,x,"hire",c,c,w.id)
                end
            end
            Econ.packages(f,i,sh,f.maxMiners(s),function(x,p)
                add(i,x,"batch",p.net,p.gross,p.worker,nil,p.refund,p)
            end,n~=rootNode or V.eco)
        end
        if V.transport and n.tl<Config.MaxTransportLevel then local c=f.transportCost(n.tl); add(1,nil,"transport",c,c) end
        if V.unlock and defs[#n.shafts+1] then
            local i=#n.shafts+1
            for _,w in ipairs(Workers.List) do
                local c=defs[i].unlockCost+f.hireCost(i,w.id,0)
                add(i,{level=1,miners={{t=w.id,l=1}}},"unlock",c,c,w.id,nil,nil,true)
            end
        end
        table.sort(list,function(a,b) return a.value>b.value end)
        return list
    end
    local front={rootNode}; local depth=V.eco and 3 or V.depth
    local width=V.eco and 2 or 4
    for _=1,depth do
        local candidates={}
        for _,n in ipairs(front) do
            if os.clock()>deadline and n~=rootNode then break end
            local list=enumerate(n)
            for i=1,math.min(width,#list) do candidates[#candidates+1]=list[i] end
        end
        if #candidates==0 then break end
        table.sort(candidates,function(a,b) return a.value>b.value end)
        front={}; for i=1,math.min(width,#candidates) do front[i]=candidates[i] end
        if os.clock()>deadline then break end
    end
    if not best then return nil end
    local a=best.steps[1]
    a.pathCount=#best.steps; a.projected=income(best); a.netHorizon=bestValue-initial; a.horizon=horizon
    -- These projections assume the selected chain completes before each horizon.
    a.projections={}; for _,t in ipairs({300,900,3600}) do
        local rate=income(rootNode); for _,step in ipairs(best.steps) do if step.finish<=t then rate=step.rateAfter end end; a.projections[t]=rate
    end
    return a
end

local function plan(s,winter)
    local view=winter and s.winter or s
    local f=winter and Winter.F or Formula
    local defs=winter and Winter.Shafts or Shafts
    local money=winter and view.snow or view.gold
    local model=Econ.model(s,winter)
    local old=model.stable
    local real,measured,conversion=cashRate(winter)
    local forecast=model.current*conversion
    local stable=old*conversion
    local gainFactor=conversion>0 and conversion or 1
    local best,bestBuy,bestSave
    local affordable={}
    local function consider(i,shaft,kind,cost,need,worker,idx,refund,package)
        if type(cost)~="number" or type(need)~="number" or cost~=cost or need~=need or cost==math.huge or need==math.huge or need<0 then return end
        local gain=Econ.gain(model,i,shaft)
        if gain<=math.max(1e-8,old*1e-10) then return end
        local wait=Econ.eta(math.max(0,need-money),forecast,stable,model.boostLeft)
        if wait==math.huge then return end
        local realizedGain=gain*gainFactor
        if realizedGain<=0 or realizedGain==math.huge or realizedGain~=realizedGain then return end
        local payback=math.max(0,cost)/realizedGain
        local score=wait+payback+(package and package.actions*2+2 or 0)
        if score==math.huge or score~=score then return end
        local a={shaft=i,kind=kind,cost=cost,need=need,worker=worker,idx=idx,gain=realizedGain,rawGain=gain,wait=wait,payback=payback,score=score,refund=refund,package=package,fromLevel=view.shafts[i].level,oldWorker=idx and view.shafts[i].miners[idx] and view.shafts[i].miners[idx].t,oldLevel=idx and view.shafts[i].miners[idx] and view.shafts[i].miners[idx].l}
        local b
        -- Do not use 'and/or' for nullable candidates; nil falls through.
        if wait==0 then b=bestBuy; affordable[#affordable+1]=a else b=bestSave end
        if not b or score<b.score-1e-8 or (math.abs(score-b.score)<1e-8 and realizedGain>b.gain) then
            if wait==0 then bestBuy=a else bestSave=a end
        end
    end
    for i,shaft in ipairs(view.shafts) do
        if defs[i] and shaft.level and shaft.miners then
            if shaft.level<Config.MaxShaftLevel then
                local x=cloneShaft(shaft); x.level=x.level+1
                local c=f.shaftUpgradeCost(i,shaft.level)
                consider(i,x,"shaft",c,c)
            end
            for j,w in ipairs(shaft.miners) do
                if Econ.canUpgradeMiner(w) then
                    local x=cloneShaft(shaft); x.miners[j].l=w.l+1
                    local c=f.minerUpgradeCost(i,w)
                    consider(i,x,"upgrade",c,c,w.t,j)
                end
            end
            for _,w in ipairs(Workers.List) do
                if #shaft.miners<f.maxMiners(s) then
                    local x=cloneShaft(shaft); table.insert(x.miners,{t=w.id,l=1})
                    local c=(not winter and f.freeHire(s,i,w.id)) and 0 or f.hireCost(i,w.id,#shaft.miners)
                    consider(i,x,"hire",c,c,w.id)
                end
            end
            Econ.packages(f,i,shaft,f.maxMiners(s),function(x,p)
                consider(i,x,"batch",p.net,p.gross,p.worker,nil,p.refund,p)
            end,hub.v3.eco)
        end
    end
    best=bestBuy
    if bestSave and (not bestBuy or bestSave.score<bestBuy.score*0.8) then
        best=bestSave
        -- A cheap purchase can shorten saving for a stronger target. Account for its cost,
        -- additional sustainable income and the time to finish a two-action replacement.
        local bridge,bridgeTime
        if conversion>0 then
            for _,a in ipairs(affordable) do
                -- Only compare independent shafts; same-shaft actions can change target price/gain.
                if a.shaft~=bestSave.shaft and a.kind~="replace" and a.kind~="batch" then
                    local after=Econ.eta(math.max(0,bestSave.need-money+a.cost),forecast+a.gain*model.temporary,stable+a.gain,model.boostLeft)+2
                    if after<bestSave.wait and (not bridgeTime or after<bridgeTime) then bridge,bridgeTime=a,after end
                end
            end
        end
        if bridge then bridge.bridge=bestSave; bridge.bridgeTime=bridgeTime; best=bridge end
    end
    local V=hub.v3
    local beam=Econ.beam(s,winter,model,conversion>0 and conversion or (not measured and 1 or 0),money)
    -- Unmeasured cash permits only immediately affordable spending, never fictional saving.
    if beam and (conversion>0 or beam.need<=money) then best=beam end
    if V.storage and view.storageLevel<Config.MaxStorageLevel and model.cap>0 and model.stored>=model.cap*.95 then
        local c=f.storageCost(view.storageLevel)
        -- Explicit maintenance only: no fictitious income gain from storage.
        if c<=money and (not best or c<=best.need*.1) then
            best={shaft=1,kind="storage",cost=c,need=c,wait=0,score=0,storageLevel=view.storageLevel}
        end
    end
    return best,old,money,real,measured,model,forecast,conversion
end
local function duration(t)
    if not t or t~=t or t==math.huge then return "Unknown" end
    if t<=0 then return "Now" end
    if t<60 then return math.ceil(t).."s" end
    if t<3600 then local sec=math.ceil(t); return math.floor(sec/60).."m "..(sec%60).."s" end
    if t<86400 then return string.format("%.1f h",t/3600) end
    if t<31557600 then return string.format("%.1f days",t/86400) end
    return fmt(t/31557600).." years"
end
local function workerName(id)
    local w=Workers.ById and Workers.ById[id]
    return w and w.name or tostring(id or "?")
end
local function mineTarget(a,winter)
    local defs=winter and Winter.Shafts or Shafts
    local d=defs[a.shaft]
    local mats=winter and Winter.OreById or Materials.ById
    local mat=d and mats[d.material]
    local shaft="Mine #"..a.shaft.." / "..tostring(mat and mat.name or d and d.material or "?")
    if a.kind=="transport" then return "Transport Lv "..a.transportLevel.." -> "..(a.transportLevel+1) end
    if a.kind=="storage" then return "Storage Lv "..a.storageLevel.." -> "..(a.storageLevel+1) end
    if a.kind=="unlock" then return shaft.." / unlock + hire "..workerName(a.worker).." (budget)" end
    if a.kind=="shaft" then return shaft.."\nLevel "..a.fromLevel.." -> "..(a.fromLevel+1) end
    if a.kind=="upgrade" then return shaft.."\n"..workerName(a.worker).." Lv "..a.oldLevel.." -> "..(a.oldLevel+1) end
    if a.kind=="batch" then local p=a.package; return shaft.."\nSell "..#p.sales.." / hire "..p.count.." x "..workerName(p.worker) end
    if a.kind=="replace" then return shaft.."\nReplace "..workerName(a.oldWorker).." with "..workerName(a.worker) end
    return shaft.."\nHire "..workerName(a.worker)
end
-- Transaction state machine. Only one action is dispatched at a time; each roster
-- must be acknowledged by a fresh state. Do not retry an uncertain sale.
function Econ.markBatch(m,value)
    local V=hub.v3; V.mineRecovery=V.mineRecovery or {}; V.mineRecovery[m.id]=value and true or nil
    V.nextSaveCheck=0
    if V.readyToSave then pcall(V.save,true) end
end
function Econ.abortBatch(m,reason)
    m.batchPending=nil; m.enabled=false
    if hub.mineTransaction==m then hub.mineTransaction=nil end
    Econ.markBatch(m,true); status(m,reason.."; review roster, then enable")
end
function Econ.startBatch(m,a,s,winter)
    local view=winter and s.winter or s; local sh=view.shafts[a.shaft]
    local f=winter and Winter.F or Formula; local p=a.package
    if not sh or not p or Econ.roster(sh)~=p.before then status(m,"Roster changed; replanning"); return end
    local x,check=Econ.package(f,a.shaft,sh,p.sales,p.worker,p.count,f.maxMiners(s))
    if not check or check.after~=p.after or (winter and view.snow or view.gold)<check.gross then status(m,"Batch budget changed; replanning"); return end
    if hub.mineTransaction and hub.mineTransaction~=m and hub.mineTransaction.enabled then status(m,"Another roster change active"); return end
    m.batchPending={shaft=a.shaft,worker=p.worker,sales=check.sales,hires=p.count,sold=0,bought=0,expected=p.before,final=p.after,refund=p.refund}
    hub.mineTransaction=m; Econ.markBatch(m,true)
    status(m,"Batch reserved; confirming roster")
end
function Econ.stepBatch(m,s,winter,name)
    local p=m.batchPending; local view=winter and s.winter or s
    local sh=view.shafts[p.shaft]; local f=winter and Winter.F or Formula
    if not sh then Econ.abortBatch(m,"Batch mine missing"); return end
    local actual=Econ.roster(sh)
    if p.await then
        if actual==p.await.after then
            p.expected=actual; if p.await.sell then p.sold=p.sold+1 else p.bought=p.bought+1 end; p.await=nil
        elseif actual~=p.expected or os.clock()-p.await.since>15 then Econ.abortBatch(m,"Roster confirmation uncertain"); return
        else status(m,"Waiting for roster confirmation"); return end
    end
    if actual~=p.expected then Econ.abortBatch(m,"Roster changed externally"); return end
    if p.sold==#p.sales and p.bought==p.hires then
        if actual~=p.final then Econ.abortBatch(m,"Final roster differs"); return end
        m.batchPending=nil; if hub.mineTransaction==m then hub.mineTransaction=nil end
        Econ.markBatch(m,false); status(m,"Batch complete; replanning"); return
    end
    if hub.v3.dry then if hub.mineTransaction==m then hub.mineTransaction=nil end; status(m,"Dry run / pending batch paused"); return end
    if hub.mineTransaction and hub.mineTransaction~=m and hub.mineTransaction.enabled then status(m,"Another roster change active"); return end
    hub.mineTransaction=m
    local money=winter and view.snow or view.gold
    local remainingSales=#p.sales-p.sold; local remainingHires=p.hires-p.bought
    local afterCount=#sh.miners-remainingSales
    if afterCount<0 or afterCount+remainingHires>f.maxMiners(s) then Econ.abortBatch(m,"Batch capacity changed"); return end
    local required=0; for k=0,remainingHires-1 do required=required+f.hireCost(p.shaft,p.worker,afterCount+k) end
    m.planInfo={target="Mine #"..p.shaft.." / batch\nSell "..p.sold.."/"..#p.sales.." | Hire "..p.bought.."/"..p.hires.." "..workerName(p.worker),money=money,need=required,missing=math.max(0,required-money)}
    if money<required then
        -- Do not sell more or wait indefinitely with a destructive transaction.
        Econ.abortBatch(m,"Reserved budget changed"); return
    end
    local x=cloneShaft(sh); local sell=remainingSales>0; local ok
    if sell then
        local idx=p.sales[p.sold+1]; local w=x.miners[idx]
        if not w or not Econ.betterMiner(p.worker,w.t) then Econ.abortBatch(m,"Worker changed before sale"); return end
        table.remove(x.miners,idx)
        local h=cashHistory[winter and "winter" or "normal"]; h.ignoreUntil=os.clock()+8
        ok=act(m,name("sellMiner"),p.shaft,idx)
    else
        x.miners[#x.miners+1]={t=p.worker,l=1}
        ok=act(m,name("hireMiner"),p.shaft,p.worker)
    end
    if ok==true then p.await={after=Econ.roster(x),sell=sell,since=os.clock()}; status(m,sell and "Batch selling" or "Batch hiring")
    elseif ok==false then Econ.abortBatch(m,sell and "Sale failed" or "Hire failed") end
end
local function mineStep(winter)
    return function(m)
        local s=Store.state
        m.planInfo=nil
        if not s or not s.tutorialDone then status(m,"Waiting for player state"); return end
        if winter and (not s.winter or not Winter.active(Store.now())) then
            if m.batchPending then Econ.abortBatch(m,"Winter event ended during batch") else status(m,"Winter event inactive") end; return
        end
        if not m.batchPending and (inForge() or inRace()) then status(m,"Paused for minigame"); return end
        local view=winter and s.winter or s
        if not view.shafts then status(m,"No shafts"); return end
        local prefix=winter and "w" or ""
        local function name(k) return winter and prefix..k:sub(1,1):upper()..k:sub(2) or k end
        if m.batchPending then Econ.stepBatch(m,s,winter,name); return end
        -- Complete the first hire of a new shaft after a confirmed unlock.
        if m.unlockPending then
            local p=m.unlockPending; local sh=view.shafts[p.shaft]
            if sh then
                if #sh.miners>0 then m.unlockPending=nil; status(m,"New mine staffed; replanning"); return end
                local f=winter and Winter.F or Formula; local money=winter and view.snow or view.gold
                local cost=f.hireCost(p.shaft,p.worker,0)
                if money<cost then status(m,"Saving for new shaft first hire"); return end
                local ok=act(m,name("hireMiner"),p.shaft,p.worker)
                if ok then m.unlockPending=nil elseif ok==false then m.enabled=false; status(m,"Initial hire rejected; review new shaft") end
            elseif os.clock()-p.since>15 then m.enabled=false; status(m,"Unlock not confirmed; review manually")
            else status(m,"Waiting for new shaft") end
            return
        end
        -- Complete a confirmed replacement before selecting a different investment.
        if m.pending then
            local p=m.pending; local sh=view.shafts[p.shaft]
            local money=winter and view.snow or view.gold
            if not sh then status(m,"Replacement shaft missing"); return end
            if #sh.miners==p.before-1 then
                local f=winter and Winter.F or Formula
                local cost=f.hireCost(p.shaft,p.worker,#sh.miners)
                local real,measured,conversion=cashRate(winter)
                local model=Econ.model(s,winter)
                local forecast=model.current*conversion
                local missing=math.max(0,cost-money)
                m.planInfo={target="Mine #"..p.shaft.." / finish replacement\nHire "..workerName(p.worker),money=money,need=cost,missing=missing,real=real,measured=measured,model=model,forecast=forecast,conversion=conversion,wait=Econ.eta(missing,forecast,model.stable*conversion,model.boostLeft)}
                status(m,"Finishing replacement")
                if money>=cost then
                    local ok=act(m,name("hireMiner"),p.shaft,p.worker)
                    if ok then m.pending=nil elseif ok==false then m.enabled=false; status(m,"Hire rejected; check empty slot") end
                end
            elseif os.clock()-p.since>15 then
                -- Ambiguous sell: no further sale without manual review.
                m.enabled=false; status(m,"Replacement uncertain; check workers")
            else status(m,"Waiting for sale confirmation") end
            return
        end
        local a,rate,money,real,measured,model,forecast,conversion=plan(s,winter)
        m.income=real
        m.planInfo={money=money,real=real,measured=measured,rate=rate,model=model,forecast=forecast,conversion=conversion}
        if not a then
            status(m,model.selected and model.current<=0 and "No selected ore revenue" or (measured and forecast<=0 and "No recurring cash / no affordable gain" or "No beneficial target / measuring"))
            return
        end
        m.planInfo={target=mineTarget(a,winter),money=money,need=a.need,missing=math.max(0,a.need-money),real=real,measured=measured,rate=rate,wait=a.wait,payback=a.payback,gain=a.gain,netCost=a.cost,score=a.score,model=model,forecast=forecast,conversion=conversion,bridge=a.bridge and mineTarget(a.bridge,winter),bridgeTime=a.bridgeTime,package=a.package,pathCount=a.pathCount,projected=a.projected,netHorizon=a.netHorizon,horizon=a.horizon,projections=a.projections}
        if hub.v3.dry then status(m,"Dry run / no mining spend"); return end
        if a.need>money then status(m,"Saving for target"); return end
        status(m,a.bridge and "Buying to accelerate saving" or "Buying selected upgrade")
        if a.kind=="transport" then act(m,name("upgradeTransport"))
        elseif a.kind=="storage" then act(m,name("upgradeStorage"))
        elseif a.kind=="unlock" then
            local f=winter and Winter.F or Formula; local defs=winter and Winter.Shafts or Shafts
            if a.shaft~=#view.shafts+1 or not defs[a.shaft] or money<defs[a.shaft].unlockCost+f.hireCost(a.shaft,a.worker,0) then status(m,"Unlock budget changed; replanning"); return end
            local ok=act(m,name("unlockShaft")); if ok then m.unlockPending={shaft=a.shaft,worker=a.worker,since=os.clock()} elseif ok==false then m.enabled=false; status(m,"Unlock rejected; review mines") end
        elseif a.kind=="shaft" then
            if winter then act(m,name("upgradeShaft"),a.shaft) else act(m,name("upgradeShaft"),a.shaft,1) end
        elseif a.kind=="upgrade" then
            -- Recheck the live slot before dispatch in case its occupant has changed.
            local live=Store.state
            local liveView=live and (winter and live.winter or not winter and live)
            local sh=liveView and liveView.shafts and liveView.shafts[a.shaft]
            local w=sh and sh.miners and sh.miners[a.idx]
            if not Econ.canUpgradeMiner(w) or w.t~=a.worker or w.l~=a.oldLevel then
                status(m,"Miner changed / final tier only; replanning"); return
            end
            act(m,name("upgradeMiner"),a.shaft,a.idx)
        elseif a.kind=="hire" then act(m,name("hireMiner"),a.shaft,a.worker)
        elseif a.kind=="batch" then Econ.startBatch(m,a,s,winter)
        else
            local sh=view.shafts[a.shaft]
            local live=Store.state; local lv=live and (winter and live.winter or not winter and live)
            local liveSh=lv and lv.shafts and lv.shafts[a.shaft]
            local w=liveSh and liveSh.miners[a.idx]
            if not w or w.t~=a.oldWorker or w.l~=a.oldLevel or not Econ.betterMiner(a.worker,w.t) or #liveSh.miners~=#sh.miners then status(m,"Slot changed; replanning"); return end
            local f=winter and Winter.F or Formula
            if (winter and lv.snow or lv.gold)<f.hireCost(a.shaft,a.worker,#liveSh.miners-1) then status(m,"Reserve full replacement cost first"); return end
            local before=#sh.miners
            local h=cashHistory[winter and "winter" or "normal"]
            local ok=act(m,name("sellMiner"),a.shaft,a.idx)
            if ok then h.ignoreUntil=os.clock()+4; m.pending={shaft=a.shaft,worker=a.worker,before=before,since=os.clock()} elseif ok==false then m.enabled=false; status(m,"Sale rejected; check workers") end
        end
    end
end
register("mine","Auto Mine","Batch roster planning; final-tier levels only",2,mineStep(false))
register("wintermine","Winter Mine","Batch roster planning; final-tier levels only",2,mineStep(true))
-- Blast: score every legal cell. Derive counts from waves, avoiding dependence on
-- decompiler's possibly stale returned chain/gold locals.
local function bestBlast(seed)
    local board=Dig.wall(seed)
    local best
    for r=1,Dig.Blast.rows do
        for c=1,Dig.Blast.cols do
            if board[r][c].k~="x" then
                local result=Dig.blast(board,r,c)
                local seen={}; local chain,golds=0,0
                for _,wave in pairs(result.waves) do
                    for _,p in ipairs(wave) do
                        local key=p.r*100+p.c
                        if not seen[key] then
                            seen[key]=true; chain=chain+1
                            if board[p.r][p.c].k=="a" then golds=golds+1 end
                        end
                    end
                end
                local mult=Dig.mult(golds)
                -- Balance proxy: expected relative gold + explicit geode premium.
                local score=chain*mult+(chain>=Dig.Blast.megaAt and 40 or 0)
                if not best or score>best.score or (score==best.score and chain>best.chain) then
                    best={r=r,c=c,chain=chain,golds=golds,mult=mult,score=score,board=board}
                end
            end
        end
    end
    return best
end
local function charges(s)
    if not s or not s.blast then return 0 end
    local b=copy(s.blast); Dig.charge(b,Store.now()); return b.charges
end
local lastBlastTime=-math.huge
local blastCacheSeed,blastCache
local blastPending
function hub.blastBoardActive(session)
    return session and session.popup and session.popup.Parent and session.board and session.board.Parent
        and session.board:IsDescendantOf(session.popup) and visible(session.board)
end
function hub.finishBlast()
    local session=hub.blastSession
    if not session then return false end
    if not hub.blastBoardActive(session) then hub.blastSession=nil; return false end
    if blastPending or charges(Store.state)>0 or modal()~=session.popup then return false end
    local closed
    if session.popup==ownedModal and ownedType=="blast" then closed=closeOwned()
    else closed=closePopup(session.popup) end
    if closed then hub.blastSession=nil; status(hub.modules.blast,"All dynamite used | closed"); return true end
    return false
end
function hub.blastInFlight()
    local a=blastPending
    if not a then return false end
    local s=Store.state
    if s and s.blast then
        local n=charges(s)
        if s.blast.seed~=a.seed or ((s.blast.charges~=a.rawCharges or s.blast.t~=a.chargeTime) and n<a.charges) then a.accepted=true end
    end
    local rebuilt=not a.button.Parent or not a.button:IsDescendantOf(a.popup)
    if a.accepted and rebuilt then blastPending=nil; return false end
    return os.clock()-a.at<20
end
local function blastCell(a)
    local p=modal()
    if not p or not byText(p,"BLAST MASTER") then return nil end
    local wanted=UDim2.fromOffset((a.c-1)*48+6,(a.r-1)*48+6)
    return buttonBy(p,function(o)
        return o:IsA("TextButton") and o.Text=="" and o.Size==UDim2.fromOffset(44,44)
            and o.Position==wanted and o.Parent.Size==UDim2.fromOffset(Dig.Blast.cols*48+8,Dig.Blast.rows*48+8)
    end)
end
-- The board's own fire() owns the animation and ignores inputs while busy.
-- A stale tile reference alone cannot prove a pending blast.
register("blast","Blast Master","All 63 cells | gold + Mega Blast",0.35,function(m)
    local s=Store.state
    if not s or not s.blast then status(m,"Waiting for Blast Master"); return end
    local n=charges(s); local seed=s.blast.seed; local now=os.clock(); local p=modal()
    if blastPending then
        local a=blastPending; local age=now-a.at
        local changed=seed~=a.seed or s.blast.charges~=a.rawCharges or s.blast.t~=a.chargeTime
        if seed~=a.seed then a.accepted=true end
        if changed and n<a.charges then a.accepted=true end
        local rebuilt=not a.button.Parent or not a.button:IsDescendantOf(a.popup)
        if a.accepted and rebuilt then
            blastPending=nil -- native animation completed / new board ready
        elseif p~=a.popup and age>=3 then
            -- Closed by user/navigation: drop stale GUI references; wait for state first.
            if a.accepted or age>=20 then blastPending=nil else status(m,"Waiting for blast state"); return end
        elseif age>=20 then
            if p==ownedModal and ownedType=="blast" and closeOwned() then
                blastPending=nil; status(m,"Recovering stuck board; reopening"); return
            end
            -- Do not close manually opened dialogs. A same-seed retry is paced.
            if not a.accepted then blastPending=nil; status(m,"Blast unconfirmed; retrying"); return end
            status(m,"Board animation stuck; reopen Dig Site"); return
        elseif not a.accepted and age>=5 and now-a.attemptAt>=5 and a.retries<2 and p==a.popup and a.button.Parent then
            -- Refused/missed signal can leave the old board intact. Native busy guard
            -- prevents a second blast while its first invocation is still in progress.
            if n>0 and seed==a.seed and hub.layoutReady() and emit(m,a.button) then a.retries=a.retries+1; a.attemptAt=now; lastBlastTime=now end
            status(m,"Retrying unconfirmed blast"); return
        else status(m,a.accepted and "Waiting for blast animation" or "Waiting for server confirmation"); return end
    end
    if n<1 then
        if not hub.finishBlast() then status(m,"No dynamite") end
        return
    end
    if not hub.layoutReady() then status(m,"Adapting to "..hub.layout.mode); return end
    if inRace() or inForge() then status(m,"Paused for minigame"); return end
    if seed~=blastCacheSeed then blastCache=bestBlast(seed); blastCacheSeed=seed end
    local a=blastCache
    if not a then status(m,"No legal cell"); return end
    m.detail=string.format("R%d C%d | chain %d | gold x%d | %d/%d",a.r,a.c,a.chain,a.mult,n,Dig.Blast.cap)
    if not p then status(m,"Waiting for Blast page"); return end
    local b=blastCell(a)
    if not b then status(m,"Waiting for Blast Master tab / board"); return end
    -- On mobile the best cell may be below the scroll viewport. The native
    -- Activated handler belongs to this exact visible board even when clipped.
    if not visible(b) then status(m,"Waiting for board"); return end
    if now-lastBlastTime<0.7 then return end
    if emit(m,b) then
        lastBlastTime=now; blastPending={seed=seed,button=b,popup=p,at=now,attemptAt=now,retries=0,charges=n,rawCharges=s.blast.charges,chargeTime=s.blast.t}
        hub.blastSession={popup=p,board=b.Parent}
        status(m,"Placed at best cell")
    end
end)
-- FIFO alchemy. The queue contains explicit batches; no automatic potion consumption.
hub.queue={}; hub.selectedRecipe=1; hub.batch=1
local function recipeName(id) return (Items.ById[id] and Items.ById[id].name) or id end
register("brew","Auto Brew","Brew the first queued batch",1.5,function(m)
    local s=Store.state
    if not s or (s.level or 0)<Alchemy.UnlockLevel then status(m,"Alchemy locked (level 10)"); return end
    if inRace() or inForge() then status(m,"Paused for minigame"); return end
    local native=s.alchemy or {}
    local queued=#(native.queue or {})
    if native.brew and queued>=(Alchemy.QueueMax or 4) then status(m,"Native brew queue full ("..queued..")"); return end
    local q=hub.queue[1]
    if not q then status(m,"Queue empty"); return end
    local recipe=Alchemy.ById[q.id]
    for _,need in ipairs(recipe.needs) do
        local have=hub.v3.available(s,need[1],true)
        if have<need[2]*q.n then status(m,"Need "..need[1].." "..have.."/"..need[2]*q.n); return end
    end
    status(m,"Brewing "..recipeName(q.id).." x"..q.n)
    local ok,res=act(m,"brew",q.id,q.n)
    if ok==nil then return end
    if ok then
        for i,v in ipairs(hub.queue) do if v==q then table.remove(hub.queue,i); break end end
    elseif not (res and res.ok==false and res.msg and res.msg~="Connection problem") then
        hub.v3.queueHold.brew=true
        m.enabled=false; status(m,"Brew reply uncertain; review queue in Settings")
    end
    hub.v3.brewInFlight=false
    hub.v3.queueChanged()
end)
register("collectbrew","Auto Collect","Collect only finished brew",1.5,function(m)
    local s=Store.state; local brew=s and s.alchemy and s.alchemy.brew
    if not brew then status(m,"No active brew"); return end
    local left=brew.done-Store.now()
    if left>0 then status(m,"Ready in "..math.ceil(left).."s"); return end
    if inRace() or inForge() then status(m,"Paused for minigame"); return end
    status(m,"Collecting "..recipeName(brew.id))
    act(m,"brewCollect")
end)
-- Coordinate native button, one shop purchase per button cycle, timed potions, and native auto-sell.
hub.potions={normal={},rush={},always={}}
local boostCycle={key=nil,bought=false,attempted=false,lastNow=0}
local function boostState(s)
    local now=Store.now()
    local b=s and s.boost or {}
    local _,event=EventConfig.active(now)
    return now,b,now<(b.untilT or 0),event=="goldRush"
end
local function syncCycle(now,b,active)
    local ready=b.readyAt or 0
    if boostCycle.key==nil then
        boostCycle.key=ready
    elseif ready~=boostCycle.key then
        -- A newly started native cooldown opens a new cycle. A shop extension during
        -- the previous cooldown must not rearm the purchase.
        if now>=boostCycle.key and ready>now and not boostCycle.buying then
            boostCycle.bought=false; boostCycle.attempted=false
        end
        boostCycle.key=ready
    end
    boostCycle.lastNow=now
end
hub.modules.boost.step=function(m)
    local s=Store.state; if not s or not s.boost then status(m,"Boost state unavailable"); return end
    local now,b,active=boostState(s)
    syncCycle(now,b,active)
    if active then status(m,"Boost active: "..math.ceil(b.untilT-now).."s"); return end
    if now<(b.readyAt or 0) then status(m,"Cooldown "..math.ceil(b.readyAt-now).."s"); return end
    status(m,"Activating ready boost")
    if act(m,"boost") then boostCycle.bought=false; boostCycle.attempted=false end
end
hub.modules.boost.interval=1.5
register("shopboost","Candy Boost","80 canes / once per native cooldown",2,function(m)
    local s=Store.state; if not s or not s.boost then status(m,"Waiting for boost state"); return end
    local now,b,active=boostState(s)
    syncCycle(now,b,active)
    if active then status(m,"Boost already active"); return end
    if now>=(b.readyAt or 0) then status(m,"Native button has priority"); return end
    if not b.untilT or b.untilT<=0 then status(m,"Waiting for first native boost"); return end
    if boostCycle.bought or boostCycle.attempted then status(m,"Purchase already attempted this cycle"); return end
    local item=Winter.ShopByKey.boost30
    if not item or not Winter.shopOpen(now) or not s.winter then status(m,"Winter shop unavailable"); return end
    if (s.winter.canes or 0)<item.cost then status(m,"Need "..item.cost.." candy canes"); return end
    status(m,"Buying one 30m boost")
    boostCycle.buying=true
    local ok=act(m,"wBuy",item.key)
    boostCycle.buying=false
    if ok~=nil then boostCycle.attempted=true end -- do not retry an uncertain purchase
    if ok then boostCycle.bought=true; status(m,"Purchased once") end
end)
-- Maintenance takes precedence over one-dose-per-event modes.
do
    local potionWindows={normal={key=nil,done={}},rush={key=nil,done={}}}
    local pending={}
    local function potionWindow(k,key)
        local w=potionWindows[k]
        if w.key~=key then w.key=key; w.done={} end
        return w
    end
    function hub.hasMaintainedPotion()
        for id,on in pairs(hub.potions.always) do
            local r=Alchemy.ById[id]
            if on and r and r.buff then return true end
        end
        return false
    end
    local function maintenanceDue(r,remaining)
        local dose=(tonumber(r.mins) or 0)*60
        local cap=tonumber(Alchemy.MaxBuffSeconds) or 7200
        if dose<=0 or cap<=0 then return false end
        return remaining<=math.max(0,math.min(dose,cap-dose))
    end
    register("potions","Auto Drink","Event doses or continuous effects",1.5,function(m)
        local s=Store.state; if not s or type(s.materials)~="table" then return end
        local now,b,active,rush=boostState(s)
        local normal=potionWindow("normal",active and b.untilT or nil)
        local gold=potionWindow("rush",rush and RSStorage:GetAttribute("EventEnd") or nil)
        local waiting,held,maintained=false,false,false
        local due=nil
        for _,r in ipairs(Alchemy.Recipes) do
            if r.buff and hub.potions.always[r.id] then
                maintained=true
                local expiry=tonumber(s.buffs and s.buffs[r.id]) or 0
                local remaining=math.max(0,expiry-now)
                local p=pending[r.id]
                if p and p.awaiting and expiry>p.expiry then pending[r.id]=nil; p=nil end
                if p and not p.awaiting and os.clock()>=p.retryAt then pending[r.id]=nil; p=nil end
                if p then held=true
                elseif maintenanceDue(r,remaining) then
                    if hub.v3.available(s,r.id,false)>=1 then
                        if not due or remaining<due.remaining then due={r=r,expiry=expiry,remaining=remaining} end
                    else waiting=true end
                end
            end
        end
        if due then
            local r=due.r
            status(m,"Extending effect: "..recipeName(r.id))
            local ok,res=act(m,"drinkBuff",r.id)
            if ok~=nil then
                if ok or not (res and res.ok==false and res.msg and res.msg~="Connection problem") then
                    pending[r.id]={awaiting=true,expiry=due.expiry}
                else pending[r.id]={awaiting=false,retryAt=os.clock()+15} end
            end
            return
        end
        if not m.maintenanceOnly then
            for _,r in ipairs(Alchemy.Recipes) do
                local n=active and hub.potions.normal[r.id] and not normal.done[r.id]
                local g=rush and hub.potions.rush[r.id] and not gold.done[r.id]
                if r.buff and not hub.potions.always[r.id] and not pending[r.id] and (n or g) then
                    if (s.buffs and s.buffs[r.id] or 0)>now then
                        if n then normal.done[r.id]=true end
                        if g then gold.done[r.id]=true end
                    elseif hub.v3.available(s,r.id,false)>0 then
                        status(m,"Drinking "..recipeName(r.id))
                        local ok=act(m,"drinkBuff",r.id)
                        if ok~=nil then
                            if n then normal.done[r.id]=true end
                            if g then gold.done[r.id]=true end
                        end
                        return
                    else waiting=true end
                end
            end
        end
        if held then status(m,"Waiting for effect confirmation")
        elseif waiting then status(m,maintained and "Effect reserve: waiting for potions" or "Selected potion unavailable")
        elseif maintained then status(m,"Continuous effects maintained")
        elseif not active and not rush then status(m,"Waiting for boost / Gold Rush")
        else status(m,"Selected potions handled / none selected") end
    end,function() pending={} end)
end
local function anyPotion(s,now)
    for id,untilT in pairs(s.buffs or {}) do
        local r=Alchemy.ById[id]
        if r and r.buff and untilT>now then return true end
    end
    return false
end
register("autosell","Boost Auto-Sell","Native auto-sell only while boost + potion",1.5,function(m)
    local s=Store.state; if not s or not s.autoSell then status(m,"Waiting for auto-sell state"); return end
    local now,b,active,rush=boostState(s)
    local conflict=hub.v3.saleConflict(s)
    local wanted=m.enabled and not conflict and (active or rush) and anyPotion(s,now)
    local current=s.autoSell.on==true
    if conflict and not m.owns then status(m,"Reserve conflict: "..conflict..(current and " / set KEEP manually" or " / auto-sell blocked")); return end
    if wanted then
        if not m.owns and current then status(m,"Already ON (manual)"); return end
        if not current then
            status(m,"Enabling native auto-sell")
            local ok,res=act(m,"autoSell","on")
            if ok then m.owns=true; m.cleanup=not m.enabled
            elseif ok==false and (not res or res.msg=="Connection problem") then
                m.enabled=false; status(m,"Uncertain auto-sell result; check in game")
            end
        else status(m,"Active: boost + potion") end
    elseif m.owns then
        if current then
            status(m,"Restoring auto-sell OFF")
            local ok,res=act(m,"autoSell","on")
            if ok then m.owns=false; m.cleanup=false
            elseif ok==false and (not res or res.msg=="Connection problem") then
                m.owns=false; m.cleanup=false; m.enabled=false
                status(m,"Uncertain restore; check auto-sell in game")
            end
        else m.owns=false; m.cleanup=false; status(m,m.enabled and "Waiting for boost + potion" or "Off") end
    else m.cleanup=false; status(m,m.enabled and "Waiting for boost + potion" or "Off") end
end)
-- Keep meteor claims above the game's configured minGap.
hub.modules.meteors.interval=math.max(0.65,EventConfig.Meteor.minGap+0.05)
-- Navigation arbiter. Active minigames > special gift events > boss > meteor > blast > race.
-- Ordinary presents never request a page switch.
-- Mining/alchemy use existing state/action functions and do not steal focus.
local lastJoin=-math.huge
-- A result popup is created by SledView only after the server's end event.
-- Close exactly that popup, then let the existing race-entry path join again.
local raceResultHandled=weak()
local function raceResultClose(m,current)
    if not m.enabled or not current or not byText(current,"RACE AGAIN") then return false end
    local titleFound=false
    local closeButton
    for _,o in ipairs(current:GetDescendants()) do
        if o:IsA("TextLabel") and o.Text=="SLED RACE" then titleFound=true end
        if o:IsA("GuiButton") and o:GetAttribute("Skin")=="close" and visible(o) then closeButton=o end
    end
    if not titleFound or not closeButton then return false end
    if raceResultHandled[current] then return true end
    -- The stock close handler destroys the popup after its 0.16s animation.
    -- Retry only if sending the close signal itself fails.
    local ok=pcall(firesignal,closeButton.Activated)
    if ok then
        raceResultHandled[current]=true
        lastJoin,lastRaceJoin=-math.huge,-math.huge
        resetRace()
        status(m,"Finished | next race pending")
    end
    return true
end
-- A scheduled spawn window is not proof that the boss is still alive.
-- Observe the same read-only event as AdventureView; never send a boss-state request here.
local finishedBossCycle
local function bossCycle(now)
    local bc=Adventure.Boss
    return math.floor((now-bc.offset)/bc.every)
end
local function observeBoss(packet)
    if type(packet)~="table" then return end
    if packet.t=="start" then finishedBossCycle=nil
    elseif packet.t=="end" then finishedBossCycle=bossCycle(Store.now()) end
end
local bossRemote=find(find(RSStorage,"Remotes"),"WorldBoss")
if bossRemote and bossRemote:IsA("RemoteEvent") then
    connect(bossRemote.OnClientEvent,observeBoss)
end
local function bossFinishedUI(o)
    if not o or not o.Parent then return false end
    -- The stock AdventureView draws this label only in its inactive branch.
    for _,label in ipairs(o:GetDescendants()) do
        if label:IsA("TextLabel") and label.Text:match("^Next boss in ") then
            return true
        end
    end
    return false
end
-- v2.6: Forge orders; only normal crafting UI and inventory actions.
do
    local F=require(cfg.Forging)
    local R=require(cfg.Rarities)
    local Minigame=require(gameUI.ForgeMinigame)
    local Q=env.PixelForgeOrders or {queue={},done={},protected={}}
    Q.queue=Q.queue or {}; Q.done=Q.done or {}; Q.protected=Q.protected or {}
    env.PixelForgeOrders=Q; hub.smithOrders=Q
    local category={Weapons="weapon",Armor="armor",Accessories="accessory"}
    for k,list in pairs(F.Kinds) do for _,v in ipairs(list) do category[v[1]]=k end end
    local function quality(q) local d=R.QualityById[q]; return d and R.Info[d.rarity].index end
    local function check(q,s)
        -- Native auto-sell sells before a new UID becomes visible. Never risk an order.
        if type(s.forge)~="table" then return false,"Waiting for native forge state" end
        for _,sell in pairs(s.forge.sell or {}) do
            if sell then return false,"Disable native Forge AUTO SELL first" end
        end
        local result,err=F.evaluate(q.ores)
        if not result then return false,err end
        if not result.tier or result.tier>(s.forgeLevel or 0) then return false,"Forge level too low" end
        if category[q.kind]=="accessory" and result.tier<F.AccessoryTier then return false,"Jewelry needs Silver+" end
        if not Items.ById[result.metal.."_"..q.kind] then return false,"Invalid item" end
        for id,n in pairs(q.ores) do
            if hub.v3.available(s,id,false)<n then return false,"Need unreserved "..Materials.ById[id].name.." x"..(n-hub.v3.available(s,id,false)) end
        end
        return true,result
    end
    local function page()
        return hub.pageReady("Forge")
    end
    local function textExists(o,t)
        if not o then return false end
        for _,d in ipairs(o:GetDescendants()) do if d:IsA("TextLabel") and d.Text==t then return true end end
        return false
    end
    local function oreRow(p,id)
        local mat=Materials.ById[id]
        if not mat then return end
        for _,d in ipairs(p:GetDescendants()) do
            if d:IsA("TextLabel") and d.Text==mat.name and d.Parent and byText(d.Parent,"+10") and byText(d.Parent,"-10") then
                local r=d.Parent
                for _,n in ipairs(r:GetChildren()) do
                    if n:IsA("TextLabel") and n.Text:match("^%d+$") then return r,tonumber(n.Text) end
                end
            end
        end
    end
    local function closeResult(m,p)
        if not textExists(p,"FORGED!") then return false end
        local b=buttonBy(p,function(o) return o:GetAttribute("Skin")=="close" end)
        return b and emit(m,b)
    end
    local attempt,prepared,verify=Q.pending,nil,nil
    local nativePending,nPrepared,nVerify,nSetup=Q.nativePending,nil,nil,nil
    local nativeMode
    local function nativeSellSafe(q,s)
        if type(s.forge)~="table" then return false,"Waiting for native forge state" end
        local want=quality(q.quality)
        if not want then return false,"Unknown target quality" end
        for id,sell in pairs(s.forge.sell or {}) do
            if sell and (not quality(id) or quality(id)>=want) then
                return false,"Native AUTO SELL: set "..tostring(id).." to KEEP"
            end
        end
        return true
    end
    local function nativeCheck(q,s)
        if not q or not s or not s.materials then return false,"Waiting for recipe / inventory" end
        if q.quality~="Rare" and q.quality~="Epic" and q.quality~="Legendary" and q.quality~="Mythic" then
            return false,"Native AUTO supports Rare / Epic / Legendary / Mythic"
        end
        -- AUTO skips the exact accuracy screen. Only a grade can prove its lower bound.
        local possible=false
        for _,g in ipairs(F.Grades) do if g.min*100+0.00001>=q.accuracy then possible=true end end
        if not possible then return false,"Native AUTO: accuracy above highest grade is unverifiable" end
        local safe,why=nativeSellSafe(q,s); if not safe then return false,why end
        for id in pairs(q.ores) do if hub.v3.reserve(id)>0 then return false,"Protected ore: use classic smith for "..id end end
        local result,err=F.evaluate(q.ores); if not result then return false,err end
        if not result.tier or result.tier>(s.forgeLevel or 0) then return false,"Forge level too low" end
        if category[q.kind]=="accessory" and result.tier<F.AccessoryTier then return false,"Jewelry needs Silver+" end
        if not Items.ById[result.metal.."_"..q.kind] then return false,"Invalid item" end
        for id,n in pairs(q.ores) do
            if hub.v3.available(s,id,false)<n then return false,"Need unreserved "..Materials.ById[id].name.." x"..(n-hub.v3.available(s,id,false)) end
        end
        return true,result
    end
    local function nativeHalt(m,msg)
        if nativePending then Minigame.stopped=true; nativePending.stopRequested=true end
        m.enabled=false; status(m,msg)
    end
    local function nativeRelease()
        nativePending=nil; Q.nativePending=nil; nPrepared=nil; nVerify=nil; nSetup=nil
        hub.raceAfterSmith=true; hub.v3.queueChanged()
    end
    hub.nativeCraftBusy=function()
        return nativePending~=nil and (nativeMode and nativeMode.enabled or Minigame.active or inForge()
            or (not nativePending.resolved and os.clock()-(nativePending.lastActivity or nativePending.started)<2))
    end
    hub.nativeStop=function()
        if nativePending then
            Minigame.stopped=true
            nativePending.stopRequested=true
        end
    end
    local function halt(m,msg)
        m.enabled=false; status(m,msg); hub.modules.gearsell.enabled=false
    end
    hub.smithControlsForge=function()
        return (attempt~=nil and hub.modules.smith.enabled)
            or (nativePending~=nil and nativeMode and nativeMode.enabled) or false
    end
    hub.smithWantsPage=function()
        local m=hub.modules.smith; local s=Store.state
        if not s or not s.materials then return false end
        if nativeMode and nativeMode.enabled and not m.enabled and not attempt then
            return nativePending~=nil or nSetup~=nil or (Q.queue[1]~=nil and nativeCheck(Q.queue[1],s)==true)
        end
        if not m.enabled or nativePending then return false end
        if attempt then return true end
        return Q.queue[1]~=nil and check(Q.queue[1],s)==true
    end
    hub.smithPending=function() return attempt~=nil or nativePending~=nil end
    hub.smithModeBlocked=function(id)
        if id=="smith" then return nativePending~=nil or (nativeMode and nativeMode.enabled) end
        if id=="smithnative" then return attempt~=nil or hub.modules.smith.enabled end
        return false
    end
    local smith=register("smith","Auto Blacksmith","FIFO orders; lock completed gear",0.20,function(m)
        if nativePending or (nativeMode and nativeMode.enabled) then status(m,"Stop Native Blacksmith first"); return end
        local s=Store.state
        if not s or not s.items or not s.materials then status(m,"Waiting for inventory"); return end
        if attempt then
            local a=attempt
            local f=find(root(),"ForgeMinigame",true)
            if visible(f) then
                for _,d in ipairs(f:GetDescendants()) do
                    if d:IsA("TextLabel") then
                        local v=d.Text:match("^ACCURACY%s+([%d%.]+)%%")
                        if v then a.accuracy=tonumber(v) end
                    end
                end
                local b=byText(f,"CONTINUE")
                if b and a.accuracy and not a.continued then
                    a.continued=emit(m,b); if a.continued then a.continuedAt=os.clock() end
                end
                status(m,a.accuracy and ("Accuracy: "..a.accuracy.."%") or "Forging order...")
                return
            end
            local pop=modal()
            if pop and not textExists(pop,"FORGED!") then status(m,"Waiting for other dialog"); return end
            if Minigame.active then return end
            if not pop and a.continuedAt and os.clock()-a.continuedAt<2 then return end
            local candidates={}
            for uid,it in pairs(s.items) do
                local def=Items.ById[it.id]
                if not a.before[uid] and def and def.material==a.metal and category[def.type]==category[a.order.kind] then
                    candidates[#candidates+1]={uid=uid,it=it,def=def}
                end
            end
            if #candidates==0 then
                if os.clock()-a.started>120 then halt(m,"Unconfirmed craft; review inventory") else status(m,"Waiting for craft result") end
                return
            end
            if #candidates~=1 then halt(m,"Ambiguous new gear; review manually"); return end
            local c=candidates[1]; local q=a.order
            hub.v3.forgeResult(a,c.it.q)
            local qi=quality(c.it.q); local want=quality(q.quality)
            if not qi or not want or not a.accuracy then halt(m,"Unknown quality/accuracy; review manually"); return end
            local gradeMin
            for _,g in ipairs(F.Grades) do if q.accuracy>=g.min*100-0.00001 then gradeMin=g.min; break end end
            local actualGrade
            for _,g in ipairs(F.Grades) do if c.it.g==g.id then actualGrade=g.min; break end end
            if gradeMin and gradeMin>0 and actualGrade==nil then halt(m,"Unknown forge grade; review manually"); return end
            local match=c.def.type==q.kind and qi>=want and a.accuracy>=q.accuracy
                and (not gradeMin or gradeMin==0 or actualGrade>=gradeMin) and hub.v3.matches(q,c.it)
            if match then
                Q.protected[c.uid]=true -- before any request; sale never wins the race
                if not c.it.lk then
                    if a.lockSent then
                        if os.clock()-a.lockSent>12 then halt(m,"Lock unconfirmed; gear protected") end
                        return
                    end
                    local ok=act(m,"lockItem",c.uid)
                    if ok~=nil then a.lockSent=os.clock(); if not ok then halt(m,"Lock failed; gear protected") end end
                    status(m,"Locking completed order"); return
                end
                if not a.recorded then
                    table.insert(Q.done,{name=c.def.name,quality=c.it.q,accuracy=a.accuracy,uid=c.uid})
                    if Q.queue[1]==q then table.remove(Q.queue,1) end
                    a.recorded=true
                    hub.v3.queueChanged()
                end
            end
            if pop then closeResult(m,pop); status(m,"Closing forge result"); return end
            attempt=nil; Q.pending=nil; prepared=nil; verify=nil; hub.raceAfterSmith=true; hub.v3.queueChanged()
            status(m,match and "Order complete / locked" or "Retrying order")
            return
        end
        local q=Q.queue[1]
        if not q then status(m,"Queue empty"); return end
        local good,result=check(q,s)
        if not good then status(m,result); return end
        if inRace() or inForge() or Minigame.active or modal() then status(m,"Waiting for free interface"); return end
        local p=page(); if not p then status(m,"Waiting for unobstructed Forge page"); return end
        local kind=category[q.kind]; local title=kind=="accessory" and "JEWELRY" or kind:upper()
        local cat=buttonBy(p,function(o) return o:IsA("TextButton") and textExists(o,title) and o.Parent==p end)
        if not cat then status(m,"Category button unavailable"); return end
        local stroke=cat:FindFirstChildOfClass("UIStroke")
        if prepared~=q or (stroke and stroke.Color~=require(cfg.Theme).Colors.Gold) then
            if emit(m,cat) then prepared=q; verify=nil end
            return
        end
        -- Read actual GUI counts; confirm each action before another.
        if verify then
            local _,n=oreRow(p,verify.id)
            if n==verify.expected then verify=nil
            elseif os.clock()-verify.at>3 then halt(m,"Ore count did not update; check crucible") end
            return
        end
        local sum=0; local rows={}
        for _,id in ipairs(F.OreOrder) do
            local r,n=oreRow(p,id); local want=q.ores[id] or 0
            if not r then if want>0 then status(m,"Ore row not loaded: "..id); return end
            else sum=sum+n; rows[#rows+1]={id=id,r=r,n=n,want=want} end
        end
        for _,direction in ipairs({-1,1}) do
            for _,a in ipairs(rows) do
                local diff=a.want-a.n
                if diff*direction>0 then
                    local step=math.abs(diff)>=10 and 10 or 1
                    local delta=direction*step
                    local t=delta==10 and "+10" or delta==-10 and "-10" or delta==1 and "+" or "-"
                    local b=byText(a.r,t)
                    if b and emit(m,b) then verify={id=a.id,expected=a.n+delta,at=os.clock()} end
                    status(m,"Crucible: "..Materials.ById[a.id].name.." "..a.n.."/"..a.want); return
                end
            end
        end
        if not textExists(p,("CRUCIBLE  %d ORES"):format(sum)) or sum~=result.n then status(m,"Verifying crucible total"); return end
        -- Native AUTO repeats by quality only and can silently consume the next order's ores.
        local nativeAuto=buttonBy(p,function(o) return o:IsA("TextButton") and o.Text:match("^AUTO:%s*")~=nil end)
        if nativeAuto then status(m,"Set native Forge AUTO to OFF first"); return end
        local b=byText(p,"FORGE!"); if not b then status(m,"Forge button unavailable"); return end
        if actionBusy or hub.v3.saving then status(m,"Waiting for active request"); return end
        if Store.state~=s or not hub.pageReady("Forge") or modal() then
            status(m,"Rechecking forge state"); return
        end
        local safe,reason=check(q,Store.state)
        if not safe then status(m,reason); return end
        local before={}; for uid in pairs(s.items) do before[uid]=true end
        attempt={before=before,order=q,metal=result.metal,started=os.clock()}; Q.pending=attempt
        hub.v3.queueChanged()
        hub.v3.forgeStats.starts=hub.v3.forgeStats.starts+1
        if not emit(m,b) then attempt=nil; Q.pending=nil; halt(m,"Craft start failed"); hub.v3.queueChanged() else status(m,"Craft started") end
    end)
    -- v2.14: drive the native AUTO loop; inspect only its final result, then refill
    -- the same FIFO order if its item type/grade is wrong. Never modify SELL toggles.
    local function nativeAutoButton(p)
        return buttonBy(p,function(o)
            return o:IsA("TextButton") and (o.Text=="AUTO" or o.Text:match("^AUTO:%s*%u+$")~=nil)
        end)
    end
    local function resultInfo(pop,a)
        local kind=category[a.order.kind]
        local def,qual,grade,sold
        for _,k in ipairs(F.Kinds[kind] or {}) do
            local d=Items.ById[a.metal.."_"..k[1]]
            if d and textExists(pop,d.name) then
                if def then return nil end
                def=d
            end
        end
        for _,r in ipairs(R.Qualities) do
            if textExists(pop,r.id:upper().." QUALITY") then
                if qual then return nil end
                qual=r.id
            end
        end
        for _,d in ipairs(pop:GetDescendants()) do
            if d:IsA("TextLabel") then
                local g=d.Text:match("^GRADE%s+(%u)%f[^%u]")
                if g then grade=g end
                if d.Text:match("^AUTO%-SOLD FOR ") then sold=true end
            end
        end
        if not def or not qual then return nil end
        local lower
        for _,g in ipairs(F.Grades) do if g.id==grade then lower=g.min*100 end end
        return {def=def,quality=qual,grade=grade,lower=lower,sold=sold==true}
    end
    local function nativeResolve(m,a,pop,s)
        if a.resolved then
            if os.clock()-(a.closeAt or -math.huge)>=0.25 then
                if closeResult(m,pop) then a.closeAt=os.clock() end
            end
            return
        end
        a.resultAt=a.resultAt or os.clock()
        local r=resultInfo(pop,a)
        if not r then
            if os.clock()-a.resultAt>8 then nativeHalt(m,"Unknown native result; review manually")
            else status(m,"Reading native forge result") end
            return
        end
        local q=a.order
        hub.v3.forgeResult(a,r.quality)
        local qualityOK=quality(r.quality)>=quality(q.quality)
        local gradeOK=q.accuracy==0 or (r.lower~=nil and r.lower+0.00001>=q.accuracy)
        local match=r.def.type==q.kind and qualityOK and gradeOK
        if match then
            if r.sold then nativeHalt(m,"Target was auto-sold; review SELL settings"); return end
            local candidates={}
            for uid,it in pairs(s.items) do
                local d=Items.ById[it.id]
                if not a.before[uid] and d and d.material==a.metal and d.type==q.kind
                    and it.q==r.quality and (r.grade==nil or it.g==r.grade) then
                    candidates[#candidates+1]={uid=uid,it=it,def=d}
                end
            end
            if #candidates==0 then
                if os.clock()-a.resultAt>15 then nativeHalt(m,"Native gear not confirmed; review inventory")
                else status(m,"Waiting for native gear in inventory") end
                return
            end
            for _,c in ipairs(candidates) do Q.protected[c.uid]=true end
            if #candidates~=1 then nativeHalt(m,"Ambiguous new gear; protected for review"); return end
            local c=candidates[1]
            if not hub.v3.matches(q,c.it) then
                a.resolved=true; a.matched=false; a.resultName=r.def.name
                if closeResult(m,pop) then a.closeAt=os.clock() end
                status(m,"Retry: target stat below minimum"); return
            end
            if not c.it.lk then
                if a.lockSent then
                    if os.clock()-a.lockSent>12 then nativeHalt(m,"Lock unconfirmed; gear protected") end
                    return
                end
                local ok=act(m,"lockItem",c.uid)
                if ok~=nil then a.lockSent=os.clock(); if not ok then nativeHalt(m,"Lock rejected; gear protected") end end
                status(m,"Locking native forge target"); return
            end
            if not a.recorded then
                table.insert(Q.done,{name=c.def.name,quality=c.it.q,accuracy=r.lower or 0,grade=r.grade,native=true,uid=c.uid})
                if Q.queue[1]==q then table.remove(Q.queue,1) end
                a.recorded=true
                hub.v3.queueChanged()
            end
        end
        a.resolved=true; a.matched=match; a.resultName=r.def.name
        if closeResult(m,pop) then a.closeAt=os.clock() end
        status(m,match and "Native order complete / locked" or ("Retry: "..r.def.name.." / "..r.quality..(r.grade and " / "..r.grade or "")))
    end
    nativeMode=register("smithnative","Native Auto Blacksmith","Native AUTO + SELL; refill FIFO orders",0.06,function(m)
        local s=Store.state
        if not s or not s.items or not s.materials then status(m,"Waiting for inventory"); return end
        if attempt or hub.modules.smith.enabled then status(m,"Stop Auto Blacksmith first"); return end
        if nativePending then
            local a=nativePending
            local safe,why=nativeSellSafe(a.order,s)
            if not safe and not a.resolved then nativeHalt(m,why); return end
            if Minigame.active or inForge() then
                a.lastActivity=os.clock()
                status(m,"Native AUTO: "..Items.Types[a.order.kind].name.." / "..a.order.quality)
                return
            end
            local pop=modal()
            if pop and textExists(pop,"FORGED!") then nativeResolve(m,a,pop,s); return end
            if pop then status(m,"Waiting for other dialog"); return end
            if a.resolved then
                local stop=Minigame.stopped and not a.resumeRequested
                local matched=a.matched
                nativeRelease()
                if stop then m.enabled=false; status(m,"Native AUTO stopped; enable to resume")
                else status(m,matched and "Order complete / locked" or "Refilling same recipe") end
                return
            end
            -- Native AUTO schedules the next minigame after 0.5s. Do not start a
            -- second craft or navigate in that gap, even if the overlay disappeared.
            if os.clock()-(a.lastActivity or a.started)>25 then
                nativeHalt(m,"Native result missing; review inventory / recovery")
            else status(m,"Waiting for native repeat / final result") end
            return
        end
        local q=Q.queue[1]
        if not q then status(m,"Queue empty"); return end
        local good,result=nativeCheck(q,s)
        if not good then status(m,result); return end
        if Minigame.active or inForge() or inRace() then status(m,"Waiting for free interface"); return end
        local p=page(); local pop=modal()
        if nSetup then
            if nSetup.order~=q then nSetup=nil; status(m,"Order changed; review AUTO dialog"); return end
            if os.clock()-nSetup.at>8 then nSetup=nil; nativeHalt(m,"Native AUTO setup timeout; review dialog"); return end
            if nSetup.phase=="closing" then
                if not pop then nSetup=nil else status(m,"Closing native AUTO settings"); return end
            elseif pop then
                if not textExists(pop,"AUTO FORGE") or (nSetup.pop and nSetup.pop~=pop) then
                    nSetup=nil; nativeHalt(m,"Unexpected AUTO dialog; review manually"); return
                end
                nSetup.pop=pop
                if not nSetup.selected then
                    local b=byText(pop,q.quality:upper())
                    if b and emit(m,b) then nSetup.selected=true end
                    status(m,"Setting native AUTO: "..q.quality); return
                end
                local b=buttonBy(pop,function(o) return o:GetAttribute("Skin")=="close" end)
                if b and emit(m,b) then nSetup.phase="closing" end
                return
            else status(m,"Opening native AUTO settings"); return end
        end
        if pop or not p then status(m,"Waiting for unobstructed Forge page"); return end
        local auto=nativeAutoButton(p)
        if not auto then status(m,"Native AUTO button unavailable"); return end
        if auto.Text~="AUTO: "..q.quality:upper() then
            if emit(m,auto) then nSetup={order=q,at=os.clock(),phase="opening"} end
            return
        end
        local kind=category[q.kind]; local title=kind=="accessory" and "JEWELRY" or kind:upper()
        local cat=buttonBy(p,function(o) return o:IsA("TextButton") and textExists(o,title) and o.Parent==p end)
        if not cat then status(m,"Category button unavailable"); return end
        local stroke=cat:FindFirstChildOfClass("UIStroke")
        if nPrepared~=q or (stroke and stroke.Color~=require(cfg.Theme).Colors.Gold) then
            -- Reselect even the current category: native AUTO clears the crucible
            -- internally, and this forces the displayed counts to refresh.
            if emit(m,cat) then nPrepared=q; nVerify=nil end
            return
        end
        if nVerify then
            local _,n=oreRow(p,nVerify.id)
            if n==nVerify.expected then nVerify=nil
            elseif os.clock()-nVerify.at>3 then nativeHalt(m,"Ore count unconfirmed; check crucible")
            else status(m,"Confirming ore count") end
            if nVerify then return end
        end
        local sum,rows=0,{}
        for _,id in ipairs(F.OreOrder) do
            local r,n=oreRow(p,id); local want=q.ores[id] or 0
            if not r then if want>0 then status(m,"Ore row not loaded: "..id); return end
            else sum=sum+n; rows[#rows+1]={id=id,r=r,n=n,want=want} end
        end
        -- One ordinary +10/-10 action per confirmed tick; no burst or remote spam.
        for _,direction in ipairs({-1,1}) do
            for _,a in ipairs(rows) do
                local diff=a.want-a.n
                if diff*direction>0 then
                    local delta=direction*(math.abs(diff)>=10 and 10 or 1)
                    local t=delta==10 and "+10" or delta==-10 and "-10" or delta==1 and "+" or "-"
                    local b=byText(a.r,t)
                    if b and emit(m,b) then nVerify={id=a.id,expected=a.n+delta,at=os.clock()} end
                    status(m,"Refill: "..Materials.ById[a.id].name.." "..a.n.."/"..a.want); return
                end
            end
        end
        if sum~=result.n or not textExists(p,("CRUCIBLE  %d ORES"):format(sum)) then status(m,"Verifying crucible total"); return end
        if actionBusy or hub.v3.saving or Store.state~=s or not hub.pageReady("Forge") or modal() then status(m,"Rechecking forge state"); return end
        local safe,reason=nativeCheck(q,Store.state)
        if not safe then status(m,reason); return end
        local b=byText(p,"FORGE!"); if not b then status(m,"Forge button unavailable"); return end
        local before={}; for uid in pairs(s.items) do before[uid]=true end
        nativePending={before=before,order=q,metal=result.metal,started=os.clock(),lastActivity=os.clock()}
        Q.nativePending=nativePending
        hub.v3.queueChanged()
        hub.v3.forgeStats.starts=hub.v3.forgeStats.starts+1
        if not emit(m,b) then nativeRelease(); nativeHalt(m,"Native craft start failed"); hub.v3.queueChanged()
        else status(m,"Native AUTO started / "..q.quality) end
    end,function()
        nPrepared=nil; nVerify=nil; nSetup=nil
        if nativeMode and not nativeMode.enabled then hub.nativeStop()
        elseif nativePending then nativePending.resumeRequested=true end
    end)
    register("gearsell","Sell below Mythic","Only unlocked, unequipped crafted gear",2,function(m)
        local s=Store.state
        if not s or not s.items then return end
        if attempt or nativePending or Minigame.active or inForge() or modal() then status(m,"Waiting for forge / lock"); return end
        local worn={}; for _,uid in pairs(s.equipped or {}) do worn[uid]=true end
        for uid,it in pairs(s.items) do
            local def=Items.ById[it.id]; local qi=quality(it.q)
            if def and category[def.type] and qi and qi<6 and not it.lk and not worn[uid] and not Q.protected[uid] then
                local ok=act(m,"sellItem",uid)
                if ok==false then m.enabled=false; status(m,"Sale rejected; check inventory") elseif ok then status(m,"Sold "..def.name) end
                return
            end
        end
        status(m,"No unprotected low-quality gear")
    end)
    hub.smithAdd=function(kind,qual,acc,ores,minStat,minValue)
        if not category[kind] or not quality(qual) or type(acc)~="number" or acc~=acc or acc<0 or acc>100 then return false,"Invalid target" end
        local recipe={}
        for id,n in pairs(ores) do
            if not F.OreMult[id] or type(n)~="number" or n<0 or n>F.MaxOres or n%1~=0 then return false,"Invalid ore amount" end
            if n>0 then recipe[id]=n end
        end
        local r,err=F.evaluate(recipe); if not r then return false,err end
        if category[kind]=="accessory" and (r.tier or 0)<F.AccessoryTier then return false,"Jewelry needs Silver+" end
        local allowed={atk=true,hp=true,def=true,speed=true,crit=true,critDmg=true,atkPct=true,hpPct=true,defPct=true,ability=true}
        if minStat and (not allowed[minStat] or type(minValue)~="number" or minValue<0 or minValue~=minValue or minValue==math.huge) then return false,"Invalid stat filter" end
        if #Q.queue>=100 then return false,"Queue limit: 100 orders" end
        table.insert(Q.queue,{kind=kind,quality=qual,accuracy=acc,ores=recipe,minStat=minStat,minValue=minValue}); hub.v3.queueChanged(); return true,"Added "..Items.Types[kind].name
    end
    hub.smithAbandon=function()
        if hub.modules.smith.enabled or nativeMode.enabled or Minigame.active or inForge() then return false end
        local a=attempt or nativePending
        if not a then return false end
        -- Do not abandon during the native scheduled 0.5s inter-craft gap.
        if nativePending and not modal() and os.clock()-(a.lastActivity or a.started)<3 then return false end
        local s=Store.state; if not s or not s.items then return false end
        for uid,it in pairs(s.items) do if not a.before[uid] then Q.protected[uid]=true end end
        if nativePending then
            hub.nativeStop(); nativeRelease(); status(nativeMode,"Abandoned tracking; new gear protected")
        else
            attempt=nil; Q.pending=nil; prepared=nil; verify=nil
            status(hub.modules.smith,"Abandoned tracking; new gear protected")
        end
        hub.v3.queueChanged()
        return true
    end
    hub.smithRemove=function(i)
        if (attempt or nativePending or nSetup) and i==1 then return false end
        table.remove(Q.queue,i); prepared=nil; verify=nil; nPrepared=nil; nVerify=nil; hub.v3.queueChanged(); return true
    end
end

-- v2.9: dismiss known offers and the informational changelog only, when enabled.
do
    local seen = weak()
    local titles = {["LIMITED OFFER"]="Pack offer", ["LIMITED OFFER!"]="Pet offer"}
    if type(ChangeLog.Title)=="string" and ChangeLog.Title~="" then titles[ChangeLog.Title]="Update news" end
    register("ads", "Auto Close Ads", "Close offers and update news", 0.35, function(m)
        local r = Popup.root
        if not r then status(m,"Waiting for UI"); return end
        for _, overlay in ipairs(r:GetChildren()) do
            if overlay==modal() then
                for _, panel in ipairs(overlay:GetChildren()) do
                    if panel:IsA("GuiObject") and panel:GetAttribute("Skin")=="stone" and visible(panel) then
                        local offer, closeButton
                        for _, child in ipairs(panel:GetChildren()) do
                            if child:GetAttribute("Skin")=="banner" and visible(child) then
                                for _, title in ipairs(child:GetChildren()) do
                                    if title:IsA("TextLabel") and visible(title) and titles[title.Text] then
                                        offer=titles[title.Text]
                                    end
                                end
                            elseif child:IsA("GuiButton") and child:GetAttribute("Skin")=="close" and visible(child) then
                                closeButton=child
                            end
                        end
                        if offer and closeButton then
                            if seen[overlay] then return end
                            if emit(m,closeButton) then
                                seen[overlay]=true
                                status(m,"Closed: "..offer)
                            end
                            return
                        end
                    end
                end
            end
        end
        status(m,"Waiting for offers / news")
    end, function() seen=weak() end)
end

-- Abyssal Raid controls (DelveView, build 17:19:46).
do
    local Theme=require(cfg.Theme).Colors
    local Delve=require(cfg.Delve)
    local function cardInfo(card)
        if not card:IsA("TextButton") or card.Text~="" then return nil end
        if card.Size.Y.Scale~=0 or card.Size.Y.Offset~=58 then return nil end
        local own,down,out,taps,goal,left=false,false,false,nil,nil,nil
        for _,label in ipairs(card:GetChildren()) do
            if label:IsA("TextLabel") then
                if label.Text:match(" %(you%)$") then own=true end
                local a,b,c=label.Text:match("^DOWN! TAP (%d+)/(%d+).-(%d+)s$")
                if a then down=true; taps=tonumber(a); goal=tonumber(b); left=tonumber(c) end
                if label.Text:match("^OUT") or label.Text=="LEFT" then out=true end
            end
        end
        return {own=own,down=down,out=out,taps=taps,goal=goal,left=left}
    end
    local function cards(r)
        local own,others=nil,{}
        for _,o in ipairs(r:GetDescendants()) do
            if visible(o) then
                local info=cardInfo(o)
                if info then
                    if info.own then own=info elseif info.down and info.left>0 and info.taps<info.goal then
                        info.card=o; others[#others+1]=info
                    end
                end
            end
        end
        return own,others
    end
    local function canAct(r,m)
        if not r then status(m,"Enter an Abyssal Raid manually"); return false end
        if modal() then status(m,"Waiting for dialog"); return false end
        local own,others=cards(r)
        if not own then status(m,"Waiting for party cards"); return false end
        if own.down or own.out then status(m,"Downed / out"); return false end
        return true,others
    end
    local function dodgeReady(r)
        local b=byText(r,"DODGE!")
        if b and b.BackgroundColor3==Theme.Good then return b end
    end
    register("raiddodge","Auto Dodge","Only when DODGE turns green",0.035,function(m)
        local r=raidRoot()
        if not canAct(r,m) then return end
        local b=dodgeReady(r)
        if b then
            if emit(m,b) then status(m,"Dodge requested") end
        else status(m,"Waiting for green dodge window") end
    end)
    register("raidstrike","Auto Strike","Native stagger combo; ordinary attacks are automatic",0.08,function(m)
        local r=raidRoot()
        if not canAct(r,m) then return end
        if hub.modules.raiddodge.enabled and dodgeReady(r) then status(m,"Dodge first"); return end
        local b=byText(r,"STRIKE!")
        if b then
            if emit(m,b) then status(m,"Strike requested") end
        else status(m,"Waiting for STRIKE") end
    end)
    local sent=weak()
    register("raidrevive","Auto Revive","Revive allies at native tap gap",0.03,function(m)
        local r=raidRoot()
        local ready,others=canAct(r,m)
        if not ready then sent=weak(); return end
        if hub.modules.raiddodge.enabled and dodgeReady(r) then status(m,"Dodge first"); return end
        -- STRIKE remains independently scheduled; do not block revive on a stale strike label.
        -- Prune cards that are no longer down to prevent reusing a previous down's history.
        local active={}
        for _,a in ipairs(others) do active[a.card]=true end
        for card in pairs(sent) do if not active[card] then sent[card]=nil end end
        table.sort(others,function(a,b) if a.left~=b.left then return a.left<b.left end; return a.taps>b.taps end)
        if #others==0 then status(m,"No downed allies"); return end
        local now=os.clock()
        for _,a in ipairs(others) do
            local prev=sent[a.card]
            if not prev or a.taps<prev.taps then prev={taps=a.taps,pending={}}; sent[a.card]=prev end
            -- Reconcile confirmed taps. A delayed 0.2s game tick must not block every input.
            local confirmed=math.min(#prev.pending,math.max(0,a.taps-prev.taps))
            for i=1,confirmed do table.remove(prev.pending,1) end
            prev.taps=a.taps
            -- Retry only missing taps once a confirmation has had time to arrive.
            while prev.pending[1] and now-prev.pending[1]>=0.45 do table.remove(prev.pending,1) end
            if a.taps+#prev.pending<a.goal then
                if pacedTap(m,a.card) then
                    prev.pending[#prev.pending+1]=m.lastTap
                    status(m,string.format("Revive: %d/%d (+%d pending) | %ds",a.taps,a.goal,#prev.pending,a.left))
                end
                return
            end
        end
        status(m,"Revive taps sent | awaiting confirmation")
    end,function() sent=weak() end)
    hub.modules.raidrevive.tapGap=positiveRate(Delve.ReviveTapGap,0.12)

    -- Replay is armed only by a real raid end packet; no auto-join or auto-invite.
    local replay,party,original=nil,nil,nil
    local replayRemote=find(find(RSStorage,"Remotes"),"Delve")
    local function topRaidOverlay()
        local top
        if not Popup.root then return nil end
        for _,o in ipairs(Popup.root:GetChildren()) do
            if o:IsA("TextButton") and visible(o) and o.ZIndex>=50 then
                if not top or o.ZIndex>=top.ZIndex then top=o end
            end
        end
        return top
    end
    local function raidTitle(o,title)
        if not o then return false end
        for _,d in ipairs(o:GetDescendants()) do
            if d:IsA("TextLabel") and d.Text==title and d.Parent and d.Parent:GetAttribute("Skin")=="banner" then return true end
        end
        return false
    end
    local function resultOverlay(o,won)
        if not o or o.ZIndex~=50 then return false end
        if not won then return raidTitle(o,"DEFEATED") end
        for _,diff in ipairs(Delve.Diffs) do
            if raidTitle(o,diff.name.." CLEARED!") then return true end
        end
        return false
    end
    local function raidEggOverlay(o)
        if not o or o.ZIndex~=80 then return false end
        for _,d in ipairs(o:GetDescendants()) do
            if d:IsA("TextLabel") and d.Text:match("^RAID GIFTED YOU %d+ EGGS!$") then return true end
        end
        return false
    end
    local function rosterKey(p)
        if type(p)~="table" or type(p.members)~="table" then return nil end
        local ids={}
        for _,v in ipairs(p.members) do
            if type(v)~="table" or v.id==nil then return nil end
            ids[#ids+1]=tostring(v.id)
        end
        table.sort(ids); return table.concat(ids,",")
    end
    local function replayStop(m,msg)
        replay=nil; status(m,msg); m.replayHalted=true
    end
    local repeatRaid=register("raidrepeat","Auto Replay","Repeat completed raids as party leader",0.25,function(m)
        local a=replay
        if not replayRemote then status(m,"Raid event monitor unavailable"); return end
        if not a then
            if not m.replayHalted then status(m,raidRoot() and "Waiting for raid result" or "Start the first raid manually") end
            return
        end
        local now=os.clock()
        if now-a.ended>90 then replayStop(m,"Raid replay timed out; start manually"); return end
        if now<a.next or raidRoot() or not hub.layoutReady() then return end
        local o=topRaidOverlay()
        if raidEggOverlay(o) and a.rewardPet then
            local b=byText(o,"OK")
            if b and not a.eggPressed and emit(m,b) then a.eggPressed=true; a.next=now+0.6 end
            status(m,"Waiting for raid pet reward"); return
        end
        if resultOverlay(o,a.won) then
            if not a.resultPressed then
                local b=byText(o,a.won and "AWESOME!" or "OK")
                if b and emit(m,b) then a.resultPressed=true; a.next=now+0.7 end
            end
            status(m,"Closing raid result"); return
        end
        if not o then status(m,"Waiting for raid lobby"); return end
        if not raidTitle(o,"ABYSSAL RAID") then status(m,"Waiting for other dialog"); return end
        if a.startPressed then status(m,"Waiting for raid start"); return end
        if not party then
            if byText(o,"CREATE LOBBY") then replayStop(m,"Raid lobby missing; start manually")
            else status(m,"Waiting for raid lobby") end
            return
        end
        if tostring(party.owner)~=tostring(Players.LocalPlayer.UserId) then replayStop(m,"Waiting for party leader"); return end
        if not a.roster or not a.diff or party.diff~=a.diff or rosterKey(party)~=a.roster then
            replayStop(m,"Raid party or difficulty changed; start manually"); return
        end
        if party.running then status(m,"Waiting for raid lobby"); return end
        local b=byText(o,"START!")
        if b and emit(m,b) then a.startPressed=true; a.next=now+1; status(m,"Waiting for raid start") end
    end,function()
        local m=hub.modules.raidrepeat
        m.replayHalted=false
        if not m.enabled then replay=nil end
    end)
    if replayRemote and replayRemote:IsA("RemoteEvent") then connect(replayRemote.OnClientEvent,function(p)
        if type(p)~="table" then return end
        if p.t=="lobby" then party=p.party
        elseif p.t=="start" then
            original={diff=(party and party.diff),roster=rosterKey(party)}
            -- When the initial lobby packet is absent, fail closed rather than guess.
            replay=nil; repeatRaid.replayHalted=false
        elseif p.t=="end" then
            if repeatRaid.enabled then
                local now=os.clock()
                replay={ended=now,next=now+(p.won and 1.8 or 1.1),won=p.won==true,
                    diff=p.diff or (original and original.diff) or (party and party.diff),
                    roster=(original and original.roster) or rosterKey(party),
                    rewardPet=type(p.reward)=="table" and p.reward.pets~=nil}
                repeatRaid.next=0; repeatRaid.replayHalted=false
            end
            original=nil
        end
    end) end
    hub.raidReplayPending=function() return repeatRaid.enabled and replay~=nil and os.clock()-replay.ended<=90 end
end

-- v3 advisory tools, explicit user-triggered loadout changes, bounded logs.
do
    local V=hub.v3
    local Pet=require(cfg.Pets)
    local F=require(cfg.Forging)
    local Codex=require(shared.Codex)
    local Siege=require(cfg.Siege)
    V.Pet,V.F,V.Codex,V.Siege=Pet,F,Codex,Siege
    function V.dps(h) return h.atk*h.atkSpeed*(1+h.crit*(h.critDmg-1)) end
    function V.gearScore(s,goal)
        local h=Formula.heroStats(s)
        if goal=="Speed" then return h.speed,h end
        if goal=="Tank" then return h.hp+2*h.def,h end
        if goal=="Raid" then return h.power,h end
        return V.dps(h),h
    end
    function V.petPlan(s,goal)
        if not s or not s.pets or not s.pets.owned then return {},nil end
        local list={}; local temp=copy(s); temp.pets=copy(s.pets)
        for id,n in pairs(s.pets.owned) do
            if n>0 and Pet.ById[id] then
                temp.pets.equipped={id}; local b=Pet.bonus(temp)
                local v=goal=="raid" and (b.damage-1)+.6*(b.hp-1) or (b[goal] or 1)-1
                list[#list+1]={id=id,score=v,name=Pet.ById[id].name,stars=Pet.stars(s,id),trait=Pet.traitOf(s,id),bonus=b}
            end
        end
        table.sort(list,function(a,b) if a.score==b.score then return a.id<b.id end return a.score>b.score end)
        local ids={}; for i=1,math.min(Pet.slots(s),#list) do ids[i]=list[i].id end
        temp.pets.equipped=ids; return ids,Pet.bonus(temp),list
    end
    function V.gearPlan(s,goal)
        if not s or not s.items or not s.equipped then return nil end
        local slots={"Weapon","Helmet","Chestplate","Gloves","Pants","Boots","Shield","Amulet","Ring1","Ring2"}
        local t=copy(s); t.equipped=copy(s.equipped)
        local old=V.gearScore(t,goal)
        for _=1,2 do
            for _,slot in ipairs(slots) do
                local want=(slot=="Ring1" or slot=="Ring2") and "Ring" or slot
                local keep=t.equipped[slot]; local best=V.gearScore(t,goal)
                local used={}; for k,uid in pairs(t.equipped) do if k~=slot then used[uid]=true end end
                for uid,it in pairs(s.items) do
                    local d=Items.ById[it.id]
                    if d and d.slot==want and not used[uid] then
                        t.equipped[slot]=uid; local sc=V.gearScore(t,goal)
                        if sc>best then best=sc; keep=uid end
                    end
                end
                t.equipped[slot]=keep
            end
        end
        local score,h=V.gearScore(t,goal); return t.equipped,score,old,h
    end
    -- One explicit apply button starts a finite state-verified queue. No auto equip on startup.
    register("loadouts","Apply loadout","Explicit pet / gear plan",1.1,function(m)
        local s=Store.state; local q=V.apply
        if not q then m.enabled=false; status(m,"Off"); return end
        if not s or modal() then status(m,"Waiting for free interface"); return end
        if q.wait then
            local w=q.wait; local confirmed=false
            if w.kind=="pet" then
                local found=false; for _,id in ipairs(s.pets.equipped or {}) do if id==w.id then found=true end end
                confirmed=found==w.wanted
            else confirmed=s.equipped[w.slot]==w.id end
            if confirmed then q.wait=nil
            elseif os.clock()-w.at>8 then m.enabled=false; V.apply=nil; status(m,"Loadout confirmation timeout"); V.log("Loadout","State did not confirm"); return
            else return end
        end
        local id,slot,wanted
        if q.kind=="pet" then
            if not s.pets or not s.pets.equipped then m.enabled=false; return end
            local desired={}; for _,v in ipairs(q.ids) do desired[v]=true end
            local equipped={}; for _,v in ipairs(s.pets.equipped) do equipped[v]=true; if not desired[v] and not id then id=v; wanted=false end end
            if not id then for _,v in ipairs(q.ids) do if not equipped[v] then id=v; wanted=true; break end end end
            if id and wanted and (s.pets.owned[id] or 0)<=0 then m.enabled=false; V.apply=nil; status(m,"Pet no longer owned"); return end
        else
            for k,v in pairs(q.ids) do if s.equipped[k]~=v then slot=k; id=v; break end end
            if id then
                if not s.items[id] then m.enabled=false; V.apply=nil; status(m,"Gear no longer owned"); return end
                -- If a ring is already in its other slot, leave it in place rather than repeatedly swap.
                for k,v in pairs(s.equipped) do if k~=slot and v==id then m.enabled=false; V.apply=nil; status(m,"Conflicting gear slot; equip manually"); return end end
            end
        end
        if not id then m.enabled=false; V.apply=nil; status(m,"Loadout applied"); return end
        if hub.v3.dry then m.enabled=false; V.apply=nil; status(m,"Dry run: no equipment changes"); return end
        local ok
        if q.kind=="pet" then ok=act(m,"equipPet",id) else ok=act(m,"equip",id,slot) end
        if ok then q.wait={kind=q.kind,id=id,slot=slot,wanted=wanted,at=os.clock()}
        elseif ok==false then m.enabled=false; V.apply=nil end
        status(m,ok==false and "Loadout rejected" or "Applying "..tostring(id))
    end,function() if not hub.modules.loadouts.enabled then V.apply=nil end end)
    function V.itemStats(it)
        local def=it and Items.ById[it.id]; if not def then return nil end
        local m=Formula.itemMult(it); local out={}
        for k,n in pairs(def.stats or {}) do out[k]=n*m end
        for _,t in ipairs(it.t or {}) do out[t.s]=(out[t.s] or 0)+t.v end
        return out,def
    end
    function V.matches(q,it)
        if not q.minStat or not q.minValue then return true end
        local stats=V.itemStats(it)
        return stats and (stats[q.minStat] or 0)>=q.minValue
    end
    function V.preview(kind,quality,accuracy,ores)
        local r,err=F.evaluate(ores); if not r then return nil,err end
        local grade=F.Grades[#F.Grades]; for _,g in ipairs(F.Grades) do if accuracy>=g.min*100 then grade=g; break end end
        local it={id=r.metal.."_"..kind,q=quality,b=grade.bonus,m=r.mult,t=r.traits}
        local stats,d=V.itemStats(it); if not stats then return nil,"Invalid target" end
        local cost=0; for id,n in pairs(ores) do cost=cost+n*(Materials.ById[id] and Materials.ById[id].value or 0) end
        return {stats=stats,def=d,grade=grade.id,cost=cost,metal=r.metal,mult=r.mult}
    end
    -- Find lower-resource-cost alternatives, preserving metal and minimum requested stat.
    -- Bounded local substitutions; proposals only, never silently change recipes.
    function V.alternate(kind,quality,acc,ores,s,minStat,minValue)
        local original,why=V.preview(kind,quality,acc,ores); if not original then return nil,why end
        local best,bestCost=nil,math.huge
        local function candidate(x)
            local p=V.preview(kind,quality,acc,x)
            if not p or p.metal~=original.metal or p.mult<original.mult*.95 or (minStat and (p.stats[minStat] or 0)<minValue) then return end
            for id,n in pairs(x) do if V.available(s,id,false)<n then return end end
            if p.cost<bestCost then best,bestCost=x,p.cost end
        end
        candidate(copy(ores))
        for from,n in pairs(ores) do
            for _,to in ipairs(F.OreOrder) do
                if to~=from then
                    for _,q in ipairs({1,5,10,math.floor(n/2),n}) do
                        if q>0 and q<=n then local x=copy(ores); x[from]=n-q; if x[from]==0 then x[from]=nil end; x[to]=(x[to] or 0)+q; candidate(x) end
                    end
                end
            end
        end
        return best,best and V.preview(kind,quality,acc,best) or "No affordable one-material substitute"
    end
    function V.alchemyStock(s,rid)
        local n=(s.materials or {})[rid] or 0
        local a=s.alchemy or {}; if a.brew and a.brew.id==rid then n=n+(a.brew.n or 0) end
        for _,q in ipairs(a.queue or {}) do if q.id==rid then n=n+(q.n or 0) end end
        for _,q in ipairs(hub.queue) do if q.id==rid then n=n+q.n end end
        return n
    end
    register("smartbrew","Stock Planner","Queue only missing potion batches",3,function(m)
        local s=Store.state; if not s or not s.materials then return end
        if #hub.queue>0 then status(m,"Waiting for manual / stock queue"); return end
        for _,r in ipairs(Alchemy.Recipes) do
            local target=V.targets[r.id] or 0; local missing=target-V.alchemyStock(s,r.id)
            if missing>0 then
                for i=#Alchemy.Batches,1,-1 do
                    local n=Alchemy.Batches[i]; local ok=n<=missing
                    for _,need in ipairs(r.needs) do if V.available(s,need[1],true)<need[2]*n then ok=false end end
                    if ok then hub.queue[#hub.queue+1]={id=r.id,n=n}; V.queueChanged(); status(m,"Queued "..r.id.." x"..n); return end
                end
            end
        end
        status(m,"Stock targets met / waiting for materials")
    end)
    -- Passive raid analytics; no extra remote calls. Team combo damage is not attributed to a player.
    V.raid={history={}}
    local raidRemote=find(find(RSStorage,"Remotes"),"Delve")
    if raidRemote then connect(raidRemote.OnClientEvent,function(p)
        if type(p)~="table" then return end
        local R=V.raid; local now=os.clock(); local me=Players.LocalPlayer.UserId
        if p.t=="start" then R.active={start=now,damage=0,taken=0,dodge=0,slams=0,revives=0,floor=1,floors={},floorStart=now}; return end
        local a=R.active
        if not a then return end
        if p.t=="tick" then
            if p.floor~=a.floor and p.floor then a.floors[a.floor]=now-a.floorStart; a.floor=p.floor; a.floorStart=now end
            for _,h in ipairs(p.heroes or {}) do if tostring(h.id)==tostring(me) then a.hp=h.hp; a.max=h.max end end
            for _,e in ipairs(p.ev or {}) do
                if e.k=="hit" and tostring(e.by)==tostring(me) then a.damage=a.damage+(tonumber(e.d) or 0)
                elseif e.k=="ouch" and tostring(e.to)==tostring(me) then a.taken=a.taken+(tonumber(e.d) or 0)
                elseif e.k=="slam" then a.slams=a.slams+1; for _,id in ipairs(e.dodged or {}) do if tostring(id)==tostring(me) then a.dodge=a.dodge+1; break end end
                elseif e.k=="revive" and tostring(e.by)==tostring(me) then a.revives=a.revives+1 end
            end
        elseif p.t=="end" then a.time=now-a.start; a.won=p.won==true; a.floors[a.floor]=now-a.floorStart; R.history[#R.history+1]=a; if #R.history>12 then table.remove(R.history,1) end; R.active=nil end
    end) end
    -- Passive Frost Siege advisor based on the game's live tick packets; no placement automation.
    V.siege={}
    local siegeRemote=find(find(RSStorage,"Remotes"),"Siege")
    if siegeRemote then connect(siegeRemote.OnClientEvent,function(p)
        if type(p)~="table" then return end
        if p.t=="tick" then V.siege.packet=p; V.siege.lastTick=os.clock() elseif p.t=="end" then V.siege.packet=nil; V.siege.lastWave=p.wave elseif p.t=="lobby" and not p.party then V.siege.packet=nil end
    end) end
    function V.siegeActive() return V.siege.packet~=nil and os.clock()-(V.siege.lastTick or 0)<12 end
    function V.siegeAdvice(s)
        local p=V.siegeActive() and V.siege.packet; if not p then return Siege.Enabled and "Join Frost Siege to analyze" or "Frost Siege config disabled; waiting for event" end
        local me=Players.LocalPlayer.UserId; local frost=(p.frost or {})[tostring(me)] or (p.frost or {})[me] or 0
        local best,score,price=nil,0,0; local dps=0
        for _,t in pairs(p.towers or {}) do
            local u=Siege.unit(t.p,t.l); local dm=tonumber(t.dm) or 0
            dps=dps+dm/math.max(.1,u.cd)
            if tostring(t.o)==tostring(me) and t.l and t.l<Siege.MaxLevel then
                local c=Siege.LevelCost(t.l); local gain=dm/math.max(.1,u.cd)*Siege.LevelDamage/(1+Siege.LevelDamage*(t.l-1))
                if c<=frost and gain/c>score then best=t; score=gain/c; price=c end
            end
        end
        local msg="Wave "..tostring(p.wave).." | Lives "..tostring(p.lives).." | Frost "..fmt(frost).."\nNominal tower DPS "..fmt(dps).." (single-target est.)"
        if best then msg=msg.."\nUpgrade: "..tostring(Pet.ById[best.p] and Pet.ById[best.p].name or best.p).." L"..best.l.." ("..price.." frost)" end
        local bestCard,cardScore
        for _,id in ipairs(p.cards or {}) do local c=Siege.CardById[id]; if c then
            local v=(c.dmg or 0)-(c.hp or 0)-(c.speed or 0)+ (c.lives or 0)*(p.lives and p.lives<6 and .4 or .06)+(c.frost or 0)*.35+(c.cash or 0)/1000+(c.ginger or 0)*.2
            if not cardScore or v>cardScore then bestCard=c; cardScore=v end
        end end
        if bestCard then msg=msg.."\nCard: "..bestCard.name end
        local pick,eff=nil,0
        local team=s.siege and s.siege.team or {}
        for _,id in ipairs(team) do
            local d=Pet.ById[id]; local count=0
            for _,t in pairs(p.towers or {}) do if t.p==id and tostring(t.o)==tostring(me) then count=count+1 end end
            if d then
                local c=Siege.PlaceCost[d.rarity]; local u=Siege.unit(id,1)
                local v=(Siege.RarityDamage[d.rarity] or 0)*(1+Siege.StarDamage*(math.max(1,Pet.stars(s,id))-1))*u.mult/u.cd
                if c and c<=frost and count<(Siege.PlaceLimit[d.rarity] or 1) and v/c>eff then pick=id; eff=v/c end
            end
        end
        if pick then
            local u=Siege.unit(pick,1); local bx,by,bc=nil,nil,-1
            local samples={}; for i=1,#Siege.Path-1 do local a,b=Siege.Path[i],Siege.Path[i+1]; local len=math.sqrt((b[1]-a[1])^2+(b[2]-a[2])^2); for k=0,math.ceil(len/24) do local t=k/math.max(1,math.ceil(len/24)); samples[#samples+1]={a[1]+(b[1]-a[1])*t,a[2]+(b[2]-a[2])*t} end end
            local edge=Siege.Edge or 24; local range=u.r or Siege.Range
            for x=edge,1024-edge,32 do for y=edge,576-edge,32 do
                if Siege.pathDist(x,y)>=Siege.PathClear then
                    local legal=true; for _,tower in pairs(p.towers or {}) do if (tower.x-x)^2+(tower.y-y)^2<(Siege.TowerGap or 50)^2 then legal=false; break end end
                    if legal then local c=0; for _,v in ipairs(samples) do if (x-v[1])^2+(y-v[2])^2<=range^2 then c=c+1 end end
                        if c>bc then bx,by,bc=x,y,c end
                    end
                end
            end end
            if bx then msg=msg.."\nPlace "..Pet.ById[pick].name.." near "..math.floor(bx/1024*100).."%, "..math.floor(by/576*100).."% of map (coverage est.)" end
        end
        return msg
    end
    function V.codexAdvice(s)
        local rows={}; for _,p in ipairs(Codex.Pages) do
            local n,total=Codex.count(s,p); local remaining={}; local seen=s.codex and s.codex[p.id] or {}
            for _,id in ipairs(p.ids) do if not seen[id] and #remaining<3 then remaining[#remaining+1]=Items.ById[id] and Items.ById[id].name or id end end
            local goal="Complete"; for _,m in ipairs(Codex.Milestones) do if n<math.ceil(total*m.at) then goal="Next +"..(math.ceil(total*m.at)-n).." discoveries"; break end end
            rows[#rows+1]=p.name.." "..n.."/"..total.." | +"..string.format("%.1f",Codex.pageBonus(s,p)*100).."% "..p.label.."\n"..goal.."; missing: "..table.concat(remaining,", ")
        end; return table.concat(rows,"\n\n")
    end
end

local function navigation()
    if hub.raidReplayPending and hub.raidReplayPending() then return end
    if not hub.alive or not Store.state or inForge() or inRace() or raidRoot() or (hub.v3.siegeActive and hub.v3.siegeActive()) then return end
    if not Store.state.tutorialDone then return end
    local m=hub.modules; local now=Store.now()
    local current=modal()
    if ownedModal and not ownedModal.Parent then ownedModal,ownedType=nil,nil end
    if raceResultClose(m.race,current) then return end
    local bc=Adventure.Boss
    local cycle=bossCycle(now)
    if ownedType=="boss" and bossFinishedUI(ownedModal) then
        finishedBossCycle=cycle
    end
    -- Close only the hub-owned boss window; leave reward cards and manual windows alone.
    if ownedType=="boss" and finishedBossCycle==cycle then
        status(m.boss,"Boss ended | waiting for next spawn")
        if closeOwned() then return end
    end
    if hub.nativeCraftBusy() or (hub.smithPending() and m.smith.enabled) then return end
    -- Resolve the final animation even if the user disabled Blast Master mid-blast.
    local busyBlast=hub.blastInFlight()
    if not busyBlast and hub.finishBlast() then return end
    if current and current~=ownedModal then return end -- other user windows are untouched
    if busyBlast and ownedType=="blast" and current==ownedModal then return end
    if not hub.layoutReady() then return end
    -- No fixed 12-second cooldown: native board reconstruction marks the end.
    if ownedType=="blast" and charges(Store.state)<1 then
        if not busyBlast then
            blastPending=nil; hub.blastSession=nil
            if closeOwned() then status(m.blast,"All dynamite used | closed") end
        end
        return
    end
    local bossWindow=(now-bc.offset)%bc.every<bc.duration and finishedBossCycle~=cycle
    local _,event=EventConfig.active(now)
    local winterActive=Winter.active(now) and Store.state.winter~=nil
    if m.gifts.enabled and winterActive and giftMode() and (hub.v3.eventPolicy~="Boss first" or not (m.boss.enabled and bossWindow)) then
        -- The busy guard above protects a running blast animation.
        if ownedType then closeOwned(); return end
        frostOpen(true); return
    end
    if m.boss.enabled and bossWindow then
        openModal("boss"); return
    end
    if ownedType=="boss" then closeOwned(); return end
    if m.meteors.enabled and event=="meteor" then
        if ownedType=="blast" then closeOwned(); return end
        frostOpen(false); return
    end
    if m.blast.enabled and charges(Store.state)>0 then openModal("blast"); return end
    if ownedType=="blast" then closeOwned(); return end
    local raceReady=m.race.enabled and winterActive and os.clock()-lastJoin>=65 and os.clock()-lastRaceJoin>=15
    if hub.smithWantsPage() and not (raceReady and hub.raceAfterSmith) then openPage("Forge"); return end
    if raceReady then
        if frostOpen(true) then
            local b=buttonBy(find(hub.pageReady("Mine"),"Frostpeak"),function(o) return o.Name=="SledRace" end)
            if b and screen(b) then
                lastJoin=os.clock(); lastRaceJoin=lastJoin; raceSeen[b]=true
                if emit(m.race,b) then hub.raceAfterSmith=false end
            end
        end
        return
    end
    -- Normal gifts are collected only if Frostpeak is already visible.
    -- State-based modules run in the background; no navigation for them.
end

-- GUI: eight compact tabs, foldouts and session dashboard.
-- Restore once, before GUI creation and before any module is enabled.
do
    local V=hub.v3
    local q=V.savedQueues
    if type(q)=="table" then
        for _,a in ipairs(type(q.brew)=="table" and q.brew or {}) do
            if type(a)=="table" and Alchemy.ById[a.id] and table.find(Alchemy.Batches,a.n) and #hub.queue<30 then
                hub.queue[#hub.queue+1]={id=a.id,n=a.n}
            end
        end
        -- A same-session restart reuses the live forge queue. Never append duplicates.
        if #hub.smithOrders.queue==0 and not hub.smithPending() then
            for _,a in ipairs(type(q.forge)=="table" and q.forge or {}) do
                if type(a)=="table" and type(a.ores)=="table" then
                    hub.smithAdd(a.kind,a.quality,a.accuracy,a.ores,a.minStat,a.minValue)
                end
            end
        end
    end
    function V.blockedQueue(id)
        return (V.queueHold.forge and (id=="smith" or id=="smithnative" or id=="gearsell"))
            or (V.queueHold.brew and (id=="brew" or id=="smartbrew"))
    end
end
-- v3.10: display-only localization; game UI strings and internal IDs are never translated.
do
    local L={records=setmetatable({}, {__mode="k"}),cache={},cacheCount=0,buckets={}}
    hub.locale=L
    local words={
        ["Independent | 20 taps/s max"]="Независимо; до 20 нажатий/с",
        ["Hitting | 20 taps/s max"]="Удары: до 20 нажатий/с",
        ["Event doses or continuous effects"]="По событиям или постоянный эффект",
        ["Automatic potion use"]="Автоупотребление зелий",
        ["Always"]="Всегда",
        ["Always: renew with one dose of time left. Requires Auto Drink and available potions."]="Всегда: продление при остатке в одну дозу. Нужны автозелья и запас зелий.",
        ["Extending effect"]="Продление эффекта",
        ["Waiting for effect confirmation"]="Ожидание подтверждения эффекта",
        ["Effect reserve: waiting for potions"]="Запас эффекта: ожидание зелий",
        ["Continuous effects maintained"]="Постоянные эффекты поддерживаются",
        ["Auto Replay"]="Автоповтор рейда",
        ["Repeat completed raids as party leader"]="Повтор рейда, если ты лидер группы",
        ["Raid event monitor unavailable"]="Монитор рейда недоступен",
        ["Raid replay timed out; start manually"]="Повтор не подтверждён; запусти вручную",
        ["Raid party or difficulty changed; start manually"]="Состав или сложность изменились; запусти вручную",
        ["Raid lobby missing; start manually"]="Лобби отсутствует; запусти вручную",
        ["Waiting for party leader"]="Ожидание лидера",
        ["Waiting for raid result"]="Ожидание результата рейда",
        ["Start the first raid manually"]="Запусти первый рейд вручную",
        ["Waiting for raid pet reward"]="Ожидание награды питомцем",
        ["Closing raid result"]="Закрытие результата рейда",
        ["Waiting for raid lobby"]="Ожидание лобби рейда",
        ["Waiting for raid start"]="Ожидание запуска рейда",
        ["Independent | 3x tap target"]="Независимо; цель ×3 по нажатиям",
        ["Batches reserve all hires before selling. Refunds reduce net cost, not the safety budget. Dry run pauses batch spending."]="Бюджет найма резервируется до продажи. Возврат снижает чистую цену. Тест не тратит ресурсы.",
        ["Does not slow down forge timing, boss taps or raid reactions. Smaller beam and slower GUI refresh."]="Не замедляет ковку, босса и рейды. Меньше расчётов и обновлений GUI.",
        ["Uses current inventory, approximate item formulas. No ore spent during preview."]="Подбор по запасам и приближённым формулам. Без расхода руды.",
        ["Hub spending respects reserve. For reserved ores, select classic smith."]="Расходы учитывают резерв. Для защищённой руды выбери обычного кузнеца.",
        ["Native AUTO: accuracy above highest grade is unverifiable"]="Игровая AUTO не подтверждает точность выше высшего ранга",
        ["Native AUTO supports Rare / Epic / Legendary / Mythic"]="Игровая AUTO: редкое / эпик / легенда / мифик",
        ["Native stagger combo; ordinary attacks are automatic"]="Комбо; обычные атаки автоматические",
        ["Review accepted. Enable desired switches manually."]="Проверка принята. Включи нужные функции вручную.",
        ["Native result missing; review inventory / recovery"]="Нет результата; проверь инвентарь / восстановление",
        ["Interrupted roster change; review before enabling"]="Замена прервана; проверь состав",
        ["Finish or abandon active tracking before review"]="Закончи или сбрось активный заказ",
        ["Uses heroStats, crit cap and equipped bonuses."]="Учитывает статы героя, лимит крита и бонусы.",
        ["Brew reply uncertain; review queue in Settings"]="Варка не подтверждена; проверь очередь",
        ["Frost Siege config disabled; waiting for event"]="Морозная осада неактивна; ожидание",
        ["Stop other smith / recover pending order first"]="Останови другого кузнеца / восстанови заказ",
        ["Batch roster planning; final-tier levels only"]="Групповая замена; уровни только топ-шахтёров",
        ["Choose a goal, then preview your owned pets."]="Выбери цель и рассчитай набор питомцев.",
        ["Finish active work / restore auto-sell first"]="Закончи задачи и восстанови автопродажу",
        ["Interrupted order: review queues in Settings"]="Прерванный заказ: проверь очереди в настройках",
        ["Selected timed potions / boost or Gold Rush"]="Выбранные зелья во время буста или лихорадки",
        ["Miner changed / final tier only; replanning"]="Шахтёр изменился; перерасчёт",
        ["Native gear not confirmed; review inventory"]="Предмет не подтверждён; проверь инвентарь",
        ["Native auto-sell only while boost + potion"]="Продажа только при бусте и зелье",
        ["Uncertain restore; check auto-sell in game"]="Восстановление не подтверждено",
        ["Target was auto-sold; review SELL settings"]="Цель продана; проверь SELL",
        ["Stop forge / brew before changing reserve"]="Останови ковку и варку перед изменением резерва",
        ["Uncertain auto-sell result; check in game"]="Автопродажа не подтверждена; проверь",
        ["Stock targets met / waiting for materials"]="Запас достигнут или нет материалов",
        ["Unknown quality/accuracy; review manually"]="Неизвестное качество / точность; проверь",
        ["Recovery: turn both Blacksmith modes off"]="Восстановление: выключи кузнецов",
        ["Profile contains conflicting smith modes"]="В профиле конфликт режимов кузнеца",
        ["All modules idle. Select a tab to begin."]="Все модули выключены. Выбери вкладку.",
        ["Selected potions handled / none selected"]="Зелья использованы или не выбраны",
        ["Waiting for native repeat / final result"]="Ожидание повтора / результата",
        ["Revive taps sent | awaiting confirmation"]="Нажатия оживления отправлены; ожидание",
        ["Ore count did not update; check crucible"]="Руда не обновилась; проверь тигель",
        ["Ambiguous new gear; protected for review"]="Неоднозначные вещи защищены для проверки",
        ["Native AUTO setup timeout; review dialog"]="Тайм-аут AUTO; проверь окно",
        ["Native skipped results are not counted."]="Пропущенные игрой результаты не учитываются.",
        ["Initial hire rejected; review new shaft"]="Найм отклонён; проверь новую шахту",
        ["Unexpected AUTO dialog; review manually"]="Неожиданное окно AUTO; проверь",
        ["Native AUTO + SELL; refill FIFO orders"]="Игровые AUTO и SELL; повтор рецепта",
        ["Only unlocked, unequipped crafted gear"]="Только свободные незаблокированные вещи",
        ["Team combo excluded from personal DPS."]="Командное комбо не входит в личный DPS.",
        ["Memory only: executor has no writefile"]="Только память: нет writefile",
        ["No recurring cash / no affordable gain"]="Нет регулярного дохода или доступного прироста",
        ["Board animation stuck; reopen Dig Site"]="Анимация зависла; открой раскопки",
        ["Abandoned tracking; new gear protected"]="Отслеживание сброшено; вещи защищены",
        ["Unknown native result; review manually"]="Неизвестный результат; проверь",
        ["Unlock not confirmed; review manually"]="Открытие не подтверждено; проверь",
        ["Purchase already attempted this cycle"]="Покупка уже выполнена в этом цикле",
        ["Native AUTO stopped; enable to resume"]="Игровая AUTO остановлена; включи для продолжения",
        ["Conflicting gear slot; equip manually"]="Конфликт слота; надень вручную",
        ["Ore count unconfirmed; check crucible"]="Руда не подтверждена; проверь тигель",
        ["No affordable one-material substitute"]="Нет доступной замены одного материала",
        ["Waiting for unobstructed normal Mine"]="Ожидание обычной шахты",
        ["Replacement uncertain; check workers"]="Замена не подтверждена; проверь шахтёров",
        ["Waiting for Blast Master tab / board"]="Ожидание вкладки / доски",
        ["Disable native Forge AUTO SELL first"]="Выключи игровую AUTO SELL",
        ["Protected ore: use classic smith for"]="Руда защищена; выбери обычного кузнеца для",
        ["Waiting for native gear in inventory"]="Ожидание предмета в инвентаре",
        ["Unknown forge grade; review manually"]="Неизвестный ранг; проверь вручную",
        ["80 canes / once per native cooldown"]="80 леденцов; раз за откат",
        ["Quantity (1–20) / stat in raw units"]="Кол-во (1–20) / значение стата",
        ["Reserve full replacement cost first"]="Сначала накопим полный бюджет замены",
        ["Unconfirmed craft; review inventory"]="Ковка не подтверждена; проверь инвентарь",
        ["Waiting for unobstructed Forge page"]="Ожидание свободной кузницы",
        ["Boss ended | waiting for next spawn"]="Босс завершён; ожидание появления",
        ["Ambiguous new gear; review manually"]="Неоднозначный предмет; проверь вручную",
        ["Waiting for unobstructed Mine page"]="Ожидание свободного окна шахты",
        ["Set native Forge AUTO to OFF first"]="Выключи игровую AUTO FORGE",
        ["Queue only missing potion batches"]="Добавляет только недостающие зелья",
        ["Stop smith and finish craft first"]="Останови кузнеца и закончи ковку",
        ["recipes; retries require more ore"]="рецептов; повторы требуют руды",
        ["Join a raid to track the session."]="Войди в рейд для сбора статистики.",
        ["Batch reserved; confirming roster"]="Бюджет зарезервирован; проверка состава",
        ["Unlock budget changed; replanning"]="Бюджет открытия изменился; перерасчёт",
        ["Recovering stuck board; reopening"]="Доска зависла; переоткрытие",
        ["Order changed; review AUTO dialog"]="Заказ изменился; проверь AUTO",
        ["Passive normally; event priority"]="Фоновый сбор; приоритет события",
        ["All 63 cells | gold + Mega Blast"]="Все 63 клетки; золото и мегавзрыв",
        ["FIFO orders; lock completed gear"]="Очередь заказов; блокировка готовых вещей",
        ["ABANDON TRACKING / KEEP NEW GEAR"]="СБРОСИТЬ / СОХРАНИТЬ ВЕЩИ",
        ["DPS / Tank / Raid recipe builder"]="Рецепты DPS / танк / рейд",
        ["Auto-saved locally (per account)"]="Автосохранение на устройстве",
        ["Batch budget changed; replanning"]="Бюджет изменился; перерасчёт",
        ["No beneficial target / measuring"]="Нет выгодной цели / замер",
        ["Retry: target stat below minimum"]="Повтор: стат ниже минимума",
        ["Waiting for manual / stock queue"]="Ожидание ручной очереди / запасов",
        ["Lock unconfirmed; gear protected"]="Блокировка не подтверждена; вещь защищена",
        ["Collect visible meteors in Mine"]="Сбор метеоритов в открытой шахте",
        ["Revive allies at native tap gap"]="Оживление союзников с игровым интервалом",
        ["Planning horizon / search depth"]="Горизонт / глубина поиска",
        ["Optimize actual owned equipment"]="Подбор имеющейся экипировки",
        ["Codex progress / next milestone"]="Кодекс / следующий бонус",
        ["Lookahead: baseline / measuring"]="Планирование: замер базового дохода",
        ["Waiting for roster confirmation"]="Ожидание подтверждения состава",
        ["Winter event ended during batch"]="Зимнее событие завершилось при замене",
        ["Saving for new shaft first hire"]="Копим на первый найм в новой шахте",
        ["Hire rejected; check empty slot"]="Найм отклонён; проверь слот",
        ["Waiting for server confirmation"]="Ожидание ответа сервера",
        ["No unprotected low-quality gear"]="Нет свободных вещей низкого качества",
        ["1. Custom order / stat filters"]="1. Заказ и фильтры статов",
        ["QUEUE COMPLETE SWIFT DPS BUILD"]="В ОЧЕРЕДЬ ВЕСЬ СЕТ DPS",
        ["Tracking reset; gear protected"]="Отслеживание сброшено; вещи защищены",
        ["recipes (first-attempt budget)"]="рецептов (бюджет первых попыток)",
        ["Maintain stock / desired total"]="Поддерживать запас зелий",
        ["Stock targets / estimated cost"]="Запасы и оценка стоимости",
        ["Preview / save a loadout first"]="Сначала рассчитай или сохрани комплект",
        ["Named loadouts / explicit save"]="Именованные комплекты",
        ["Waiting for fresh server state"]="Ожидание свежих данных сервера",
        ["Dry run / pending batch paused"]="Тест: замена приостановлена",
        ["Waiting for first native boost"]="Ожидание первого буста",
        ["Waiting for native forge state"]="Ожидание данных кузницы",
        ["Waiting for recipe / inventory"]="Ожидание рецепта / инвентаря",
        ["Native order complete / locked"]="Заказ выполнен и заблокирован",
        ["Native AUTO button unavailable"]="Кнопка AUTO недоступна",
        ["Sale rejected; check inventory"]="Продажа отклонена; проверь инвентарь",
        ["Enter an Abyssal Raid manually"]="Войди в рейд вручную",
        ["Waiting for green dodge window"]="Ожидание зелёного окна",
        ["Independent | native max rate"]="Независимо, максимальная скорость",
        ["Optimize equipped pet bonuses"]="Подбор бонусов питомцев",
        ["Raid analytics / previous run"]="Аналитика рейда / прошлый заход",
        ["Save a set of active switches"]="Сохранить набор переключателей",
        ["Profiles require manual apply"]="Профили применяются вручную",
        ["Compatibility & recent errors"]="Совместимость и ошибки",
        ["Racing | approaching obstacle"]="Гонка: приближение препятствия",
        ["Memory only: disk unavailable"]="Только память: диск недоступен",
        ["Waiting for sale confirmation"]="Ожидание подтверждения продажи",
        ["Unlock rejected; review mines"]="Открытие отклонено; проверь шахты",
        ["Waiting for boost / Gold Rush"]="Ожидание буста / золотой лихорадки",
        ["Dry run: no equipment changes"]="Тест: экипировка не меняется",
        ["Lock rejected; gear protected"]="Блокировка отклонена; вещь защищена",
        ["Adaptive jumps | auto repeat"]="Адаптивные прыжки и автоповтор",
        ["Close offers and update news"]="Закрытие предложений и новостей",
        ["Type / quality: tap to cycle"]="Нажми для смены типа / качества",
        ["SWIFT DPS / Mythic + S (95%)"]="СКОРОСТЬ / МИФИК + S (95%)",
        ["Open next mine + hire budget"]="Открывать шахты с наймом",
        ["Planning & optional spending"]="Планирование и расходы",
        ["Analyzing available upgrades"]="Анализ доступных улучшений",
        ["Another roster change active"]="Другая замена уже активна",
        ["New mine staffed; replanning"]="Шахтёр нанят; перерасчёт",
        ["Sale rejected; check workers"]="Продажа отклонена; проверь шахтёров",
        ["Finished | next race pending"]="Финиш; ожидание гонки",
        ["Stop Native Blacksmith first"]="Сначала останови встроенного кузнеца",
        ["Closing native AUTO settings"]="Закрытие настроек AUTO",
        ["Opening native AUTO settings"]="Открытие настроек AUTO",
        ["Loadout confirmation timeout"]="Тайм-аут подтверждения комплекта",
        ["Brew the first queued batch"]="Варка первого заказа в очереди",
        ["Only when DODGE turns green"]="Только в зелёное окно уклонения",
        ["Potion use / boost settings"]="Зелья и бусты",
        ["Forge queue / locked orders"]="Очередь / готовые заказы",
        ["Dry run (mining / loadouts)"]="Тест без трат (шахты / сеты)",
        ["Generated recipe candidates"]="Подбор рецептов",
        ["Equipment state unavailable"]="Данные экипировки недоступны",
        ["Passive | no page switching"]="Фоновый режим; без смены вкладок",
        ["Buying to accelerate saving"]="Покупка для ускорения накопления",
        ["Blast unconfirmed; retrying"]="Взрыв не подтверждён; повтор",
        ["Waiting for blast animation"]="Ожидание анимации взрыва",
        ["Selected potion unavailable"]="Выбранное зелье недоступно",
        ["Waiting for auto-sell state"]="Ожидание данных автопродажи",
        ["Category button unavailable"]="Кнопка категории недоступна",
        ["Reading native forge result"]="Чтение результата ковки",
        ["Locking native forge target"]="Блокировка нужного предмета",
        ["Join Frost Siege to analyze"]="Войди в морозную осаду для анализа",
        ["Lock failed; gear protected"]="Ошибка блокировки; вещь защищена",
        ["Collect only finished brew"]="Сбор готовых зелий",
        ["QUEUE FULL SWIFT ARMOR SET"]="В ОЧЕРЕДЬ СЕТ БРОНИ",
        ["review roster, then enable"]="проверь состав и включи",
        ["Roster changed; replanning"]="Состав изменился; перерасчёт",
        ["Batch complete; replanning"]="Замена завершена; перерасчёт",
        ["All dynamite used | closed"]="Динамит израсходован; закрыто",
        ["Retrying unconfirmed blast"]="Повтор неподтверждённого взрыва",
        ["Native button has priority"]="Приоритет игровой кнопки",
        ["Waiting for boost + potion"]="Ожидание буста и зелья",
        ["Waiting for free interface"]="Ожидание свободного интерфейса",
        ["Waiting for active request"]="Ожидание текущего запроса",
        ["Stop Auto Blacksmith first"]="Сначала останови обычного кузнеца",
        ["Attack at native cooldown"]="Атаки с игровым интервалом",
        ["Settings & session queues"]="Настройки и очереди",
        ["Raid/Siege packet monitor"]="Монитор событий рейда / осады",
        ["switches and saved queues"]="переключателей и очереди",
        ["Replacement shaft missing"]="Шахта для замены отсутствует",
        ["Dry run / no mining spend"]="Тест без расходов",
        ["Alchemy locked (level 10)"]="Алхимия закрыта (10 ур.)",
        ["Enabling native auto-sell"]="Включение автопродажи",
        ["Waiting for offers / news"]="Ожидание рекламы / новостей",
        ["Native craft start failed"]="Не удалось начать игровую AUTO",
        ["Explicit pet / gear plan"]="Выбранный набор питомцев и вещей",
        ["Equipment & pet profiles"]="Профили вещей и питомцев",
        ["Minimum material reserve"]="Мин. резерв материалов",
        ["Join a raid to track it."]="Войди в рейд для статистики.",
        ["Settings encoding failed"]="Ошибка кодирования настроек",
        ["Waiting for player state"]="Ожидание данных игрока",
        ["Slot changed; replanning"]="Слот изменился; перерасчёт",
        ["Waiting for Blast Master"]="Ожидание динамита",
        ["Waiting for other dialog"]="Ожидание закрытия другого окна",
        ["Waiting for craft result"]="Ожидание результата ковки",
        ["Verifying crucible total"]="Проверка количества руды",
        ["Forge button unavailable"]="Кнопка ковки недоступна",
        ["Waiting for forge / lock"]="Ожидание ковки / блокировки",
        ["Activate ready 2x boost"]="Активация готового буста ×2",
        ["MATERIALS / 10–200 ores"]="МАТЕРИАЛЫ / 10–200 РУД",
        ["QUEUE SWIFT JEWELRY SET"]="В ОЧЕРЕДЬ УКРАШЕНИЯ",
        ["Loadout already running"]="Комплект уже применяется",
        ["Waiting for Frost Siege"]="Ожидание морозной осады",
        ["Capture a profile first"]="Сначала запомни профиль",
        ["Waiting for ready boost"]="Ожидание буста",
        ["Waiting for Mother Lode"]="Ожидание мать-геода",
        ["Waiting for active lode"]="Ожидание активного геода",
        ["No selected ore revenue"]="Нет дохода от выбранной руды",
        ["Buying selected upgrade"]="Покупка улучшения",
        ["Waiting for blast state"]="Ожидание данных взрыва",
        ["Boost state unavailable"]="Данные буста недоступны",
        ["Waiting for boost state"]="Ожидание данных буста",
        ["Winter shop unavailable"]="Зимний магазин недоступен",
        ["Restoring auto-sell OFF"]="Выключение автопродажи",
        ["Locking completed order"]="Блокировка готового предмета",
        ["Order complete / locked"]="Заказ выполнен и заблокирован",
        ["Waiting for party cards"]="Ожидание карточек команды",
        ["Selected auto-sell ores"]="Выбранные руды автопродажи",
        ["Queue limit: 100 orders"]="Лимит: 100 заказов",
        ["Start forging manually"]="Запусти ковку вручную",
        ["Aim for PERFECT; start forging manually"]="Цель: PERFECT; начни ковку вручную",
        ["PERFECT target"]="Цель: PERFECT",
        ["Native Auto Blacksmith"]="Встроенный автокузнец",
        ["2. Recipe / calculator"]="2. Рецепт и калькулятор",
        ["Build calculator error"]="Ошибка расчёта билда",
        ["verify active switches"]="проверь активные функции",
        ["Siege data unavailable"]="Данные осады недоступны",
        ["Paused for Frost Siege"]="Пауза: морозная осада",
        ["Paused for open window"]="Пауза: открыто окно",
        ["Waiting for later jump"]="Ожидание прыжка",
        ["Waiting for race entry"]="Ожидание входа в гонку",
        ["Open active World Boss"]="Открой активного мирового босса",
        ["Waiting for Blast page"]="Ожидание страницы динамита",
        ["Native brew queue full"]="Игровая очередь варки заполнена",
        ["Activating ready boost"]="Активация буста",
        ["Active: boost + potion"]="Активно: буст и зелье",
        ["Unknown target quality"]="Неизвестное качество цели",
        ["Rechecking forge state"]="Повторная проверка кузницы",
        ["of map (coverage est.)"]="карты (оценка покрытия)",
        ["Drink on mining boost"]="Пить при бусте добычи",
        ["Expand full warehouse"]="Расширять полный склад",
        ["Calculate a set first"]="Сначала рассчитай комплект",
        ["Pet state unavailable"]="Данные питомцев недоступны",
        ["Resume saved switches"]="Восстановить переключатели",
        ["Saved switch profiles"]="Профили переключателей",
        ["Jump | delayed timing"]="Прыжок с задержкой",
        ["Lode button not found"]="Кнопка геода не найдена",
        ["No saved settings yet"]="Сохранённых настроек нет",
        ["Old snapshot missing."]="Старое сохранение отсутствует.",
        ["Winter event inactive"]="Зимнее событие неактивно",
        ["Waiting for new shaft"]="Ожидание новой шахты",
        ["Finishing replacement"]="Завершение замены",
        ["Jewelry needs Silver+"]="Украшения требуют серебро или выше",
        ["Native AUTO SELL: set"]="Игровая AUTO SELL: выбери",
        ["Waiting for inventory"]="Ожидание инвентаря",
        ["Refilling same recipe"]="Повторное заполнение рецепта",
        ["State did not confirm"]="Состояние не подтверждено",
        ["Max ATK Swift Dagger"]="Скоростной кинжал (макс. урон)",
        ["Swift DPS Chestplate"]="Скоростной нагрудник DPS",
        ["APPLY SWITCH PROFILE"]="ПРИМЕНИТЬ ПРОФИЛЬ",
        ["insufficient samples"]="недостаточно данных",
        ["Racing | clear track"]="Гонка: путь свободен",
        ["Boost already active"]="Буст уже активен",
        ["Buying one 30m boost"]="Покупка буста на 30 мин",
        ["Closing forge result"]="Закрытие результата ковки",
        ["Confirming ore count"]="Подтверждение количества руды",
        ["Gear no longer owned"]="Предмет отсутствует",
        ["Manual sale estimate"]="Оценка ручной продажи",
        ["Shiny Ember Wyrmling"]="Блестящий огненный дракончик",
        ["Invalid stat filter"]="Неверный фильтр стата",
        ["Raids won / tracked"]="Рейды выигр. / всего",
        ["Crafting statistics"]="Статистика ковки",
        ["QUEUE PREVIEWED SET"]="ДОБАВИТЬ РАССЧИТАННЫЙ СЕТ",
        ["Equipment optimizer"]="Оптимизатор экипировки",
        ["use Settings > Save"]="Настройки > Сохранить",
        ["Frost Siege advisor"]="Советник морозной осады",
        ["Paused for minigame"]="Пауза: мини-игра",
        ["Waiting for meteors"]="Ожидание метеоритов",
        ["Placed at best cell"]="Выбрана лучшая клетка",
        ["Already ON (manual)"]="Уже включено вручную",
        ["Forge level too low"]="Низкий уровень кузницы",
        ["Native AUTO started"]="Игровая AUTO запущена",
        ["Setting native AUTO"]="Настройка AUTO",
        ["Pet no longer owned"]="Питомец отсутствует",
        ["Interface language"]="Язык интерфейса",
        ["Minimum accuracy %"]="Мин. точность %",
        ["Gold / hour (obs.)"]="Золото / час",
        ["Sampling every 15s"]="Замер каждые 15 с",
        ["Build DPS (theory)"]="DPS билда (теория)",
        ["Auto-sell conflict"]="Конфликт автопродажи",
        ["tutorial / loading"]="обучение / загрузка",
        ["Accelerates saving"]="Ускоряет накопление",
        ["Waiting for circle"]="Ожидание кольца",
        ["Racing | jump sent"]="Гонка: прыжок выполнен",
        ["restoring switches"]="восстановление функций",
        ["finish replacement"]="закончить замену",
        ["Ore row not loaded"]="Строка руды не загружена",
        ["Craft start failed"]="Не удалось начать ковку",
        ["Invalid ore amount"]="Неверное количество руды",
        ["Waiting for dialog"]="Ожидание окна",
        ["Waiting for STRIKE"]="Ожидание STRIKE",
        ["single-target est."]="оценка по одной цели",
        ["Connection problem"]="Ошибка соединения",
        ["Sell below Mythic"]="Продажа ниже мифика",
        ["Brew queue (FIFO)"]="Очередь варки",
        ["Swift DPS Greaves"]="Скоростные поножи DPS",
        ["Swift DPS presets"]="Скоростные пресеты DPS",
        ["Upgrade transport"]="Улучшать транспорт",
        ["Waiting for state"]="Ожидание данных",
        ["Waiting for Codex"]="Ожидание кодекса",
        ["Confirmed min ore"]="Мин. расход руды",
        ["Codex unavailable"]="Кодекс недоступен",
        ["Waiting for forge"]="Ожидание ковки",
        ["opening Frostpeak"]="Открытие Морозного пика",
        ["waiting for gifts"]="ожидание подарков",
        ["Race UI not found"]="Интерфейс гонки не найден",
        ["Saving for target"]="Накопление на цель",
        ["Waiting for board"]="Ожидание доски",
        ["set KEEP manually"]="вручную выбери KEEP",
        ["auto-sell blocked"]="автопродажа заблокирована",
        ["Nominal tower DPS"]="Расчётный DPS башен",
        ["Berserker Draught"]="Зелье берсерка",
        ["Northstar Phoenix"]="Феникс Полярной звезды",
        ["Detecting layout"]="Определение экрана",
        ["ADD CUSTOM ORDER"]="ДОБАВИТЬ ЗАКАЗ",
        ["Invalid accuracy"]="Неверная точность",
        ["Swift DPS Gloves"]="Скоростные перчатки DPS",
        ["Swift DPS Helmet"]="Скоростной шлем DPS",
        ["Swift DPS Shield"]="Скоростной щит DPS",
        ["Swift DPS Amulet"]="Скоростной амулет DPS",
        ["SESSION OVERVIEW"]="СВОДКА СЕССИИ",
        ["Observed gold in"]="Получено золота",
        ["Resource Manager"]="Менеджер ресурсов",
        ["Performance mode"]="Режим экономии",
        ["Ready to collect"]="Можно собрать",
        ["Reserve conflict"]="Конфликт резерва",
        ["Forging order..."]="Ковка заказа...",
        ["Strike requested"]="Удар отправлен",
        ["No downed allies"]="Нет павших союзников",
        ["Loadout rejected"]="Комплект отклонён",
        ["Brakka Stonefist"]="Бракка Каменный Кулак",
        ["Boost Auto-Sell"]="Автопродажа с бустом",
        ["Auto Blacksmith"]="Автокузнец",
        ["Cauldron: empty"]="Котёл пуст",
        ["NEW FORGE ORDER"]="НОВЫЙ ЗАКАЗ КОВКИ",
        ["Max Speed Boots"]="Ботинки (макс. скорость)",
        ["Swift Crit Ring"]="Скоростное кольцо на крит",
        ["BALANCE HISTORY"]="ИСТОРИЯ БАЛАНСА",
        ["Dry run enabled"]="Включён тест без трат",
        ["Save to persist"]="Сохрани для перезахода",
        ["Visible results"]="Видимые результаты",
        ["Damage received"]="Получено урона",
        ["Paused for raid"]="Пауза: рейд",
        ["collected input"]="нажатие выполнено",
        ["Settings loaded"]="Настройки загружены",
        ["before enabling"]="перед включением",
        ["Need unreserved"]="Нужно свободных",
        ["Dodge requested"]="Уклонение отправлено",
        ["Loadout applied"]="Комплект применён",
        ["Void Dragonling"]="Дракончик пустоты",
        ["Crimson Warlord"]="Багровый военачальник",
        ["Adaptive Forge"]="Автоковка",
        ["Auto Close Ads"]="Автозакрытие рекламы",
        ["Projected cash"]="Прогноз дохода",
        ["Potion / batch"]="Зелье / партия",
        ["Queue is empty"]="Очередь пуста",
        ["Invalid amount"]="Неверное количество",
        ["Queued loadout"]="Комплект в очереди",
        ["Event priority"]="Приоритет событий",
        ["observed spend"]="учтённые расходы",
        ["Client modules"]="Модули клиента",
        ["Request failed"]="Ошибка запроса",
        ["No active brew"]="Нет активной варки",
        ["Purchased once"]="Куплено один раз",
        ["Retrying order"]="Повтор заказа",
        ["Invalid target"]="Неверная цель",
        ["Waiting for UI"]="Ожидание интерфейса",
        ["Dragon Crystal"]="Кристалл дракона",
        ["dragon_crystal"]="кристалл дракона",
        ["Greater Potion"]="Большое зелье",
        ["Ironskin Tonic"]="Тоник железной кожи",
        ["Treasure Sense"]="Чутьё сокровищ",
        ["Ember Wyrmling"]="Огненный дракончик",
        ["Meteor Shower"]="Метеоритный дождь",
        ["Apply loadout"]="Применение комплекта",
        ["Stock Planner"]="Планировщик запасов",
        ["Expected gain"]="Прирост дохода",
        ["LOCKED ORDERS"]="ГОТОВЫЕ ЗАКАЗЫ",
        ["Grade unknown"]="Ранг неизвестен",
        ["Orders locked"]="Заказы готовы",
        ["APPLY PREVIEW"]="ПРИМЕНИТЬ",
        ["Optimizer off"]="Оптимизатор выключен",
        ["taps/s target"]="нажатий/с (цель)",
        ["Lode incoming"]="Геод приближается",
        ["Batch selling"]="Групповая продажа",
        ["No legal cell"]="Нет доступной клетки",
        ["Craft started"]="Ковка начата",
        ["unlock + hire"]="открыть и нанять",
        ["Health Potion"]="Зелье здоровья",
        ["Starborn Ilya"]="Звёздный Илья",
        ["Void Revenant"]="Призрак пустоты",
        ["Winter Gifts"]="Зимние подарки",
        ["Mining Boost"]="Буст добычи",
        ["Blast Master"]="Динамит",
        ["Auto Collect"]="Автосбор зелий",
        ["STOP LOADOUT"]="ОСТАНОВИТЬ",
        ["Batch starts"]="Запуски серий",
        ["Stock+queued"]="Запас + очередь",
        ["Ore value/ea"]="Цена руды / шт.",
        ["session only"]="только сессия",
        ["/s (45s avg)"]="/с (сред. 45 с)",
        ["(model only)"]="(только модель)",
        ["Batch budget"]="Бюджет замены",
        ["Storage full"]="Склад полон",
        ["Cart limited"]="Лимит транспорта",
        ["switches OFF"]="функции выключены",
        ["Batch hiring"]="Групповой найм",
        ["Boost active"]="Буст активен",
        ["Invalid item"]="Неверный предмет",
        ["Downed / out"]="Пал / выбыл",
        ["Void Crystal"]="Кристалл пустоты",
        ["Void Essence"]="Эссенция пустоты",
        ["void_crystal"]="кристалл пустоты",
        ["void_essence"]="эссенция пустоты",
        ["Miner's Brew"]="Зелье шахтёра",
        ["Lucky Elixir"]="Эликсир удачи",
        ["Winter Storm"]="Зимняя буря",
        ["Winter Race"]="Зимняя гонка",
        ["Mother Lode"]="Мать-геод",
        ["Winter Mine"]="Зимняя автошахта",
        ["Candy Boost"]="Буст за леденцы",
        ["Auto Strike"]="Автоудар",
        ["Auto Revive"]="Автооживление",
        ["Time to buy"]="До покупки",
        ["Queue empty"]="Очередь пуста",
        ["CHEAPER MIX"]="ДЕШЕВЛЕ",
        ["Queue limit"]="Лимит очереди",
        ["FORGE QUEUE"]="ОЧЕРЕДЬ КОВКИ",
        ["SAVE TARGET"]="СОХРАНИТЬ ЦЕЛЬ",
        ["Pet Manager"]="Менеджер питомцев",
        ["SET RESERVE"]="УСТАНОВИТЬ РЕЗЕРВ",
        ["Gifts first"]="Сначала подарки",
        ["Diagnostics"]="Диагностика",
        ["Mythic seen"]="Получено мификов",
        ["MISSING API"]="НЕТ API",
        ["Est. refund"]="Возврат (оценка)",
        ["Input error"]="Ошибка нажатия",
        ["Obstacle in"]="Препятствие через",
        ["Boost ready"]="Буст готов",
        ["No dynamite"]="Нет динамита",
        ["Adapting to"]="Адаптация под",
        ["candy canes"]="леденцов",
        ["Native AUTO"]="Игровая AUTO",
        ["Dodge first"]="Сначала уклонение",
        ["discoveries"]="открытий",
        ["Midas Tonic"]="Тоник Мидаса",
        ["Void Elixir"]="Эликсир пустоты",
        ["Pebble Pete"]="Камешек Пит",
        ["Gemma Glint"]="Джемма Блеск",
        ["Abyss Kaiju"]="Кайдзю бездны",
        ["Update news"]="Новости обновления",
        ["Waiting..."]="Ожидание...",
        ["World Boss"]="Мировой босс",
        ["Auto Drink"]="Автозелья",
        ["Auto Dodge"]="Автоуклонение",
        ["Sale model"]="Модель продаж",
        ["EQUIP PETS"]="НАДЕТЬ ПЕТОВ",
        ["EQUIP GEAR"]="НАДЕТЬ ВЕЩИ",
        ["Boss first"]="Сначала босс",
        ["ACK REVIEW"]="ПОДТВ. ПРОВЕРКУ",
        ["Lode ended"]="Геод завершён",
        ["Collecting"]="Сбор",
        ["Snowflakes"]="Снежинки",
        ["Greatsword"]="Двуручный меч",
        ["Chestplate"]="Нагрудник",
        ["greatsword"]="двуручный меч",
        ["chestplate"]="нагрудник",
        ["Thunderite"]="Громовит",
        ["thunderite"]="громовит",
        ["Old Kettle"]="Старый Кеттл",
        ["Quick Paws"]="Быстрые лапы",
        ["Shiny Coat"]="Блестящая шерсть",
        ["Queue save"]="Сохранение очереди",
        ["Pack offer"]="Предложение набора",
        ["Auto Mine"]="Автошахта",
        ["Auto Brew"]="Автоварка",
        ["No target"]="Нет цели",
        ["Cash flow"]="Доход",
        ["Transport"]="Транспорт",
        ["Lookahead"]="Планирование",
        ["ore value"]="стоимость руды",
        ["Set added"]="Комплект добавлен",
        ["WORKSPACE"]="АКТИВНЫЕ ЗАДАЧИ",
        ["CALCULATE"]="РАССЧИТАТЬ",
        ["Set KEEP."]="Выбери KEEP (оставлять).",
        ["available"]="доступны",
        ["Hub queue"]="Очередь",
        ["Attacking"]="Атака",
        ["No shafts"]="Нет шахт",
        ["Legendary"]="Легендарное",
        ["Eclipsium"]="Эклипсиум",
        ["Celestium"]="Целестий",
        ["eclipsium"]="эклипсиум",
        ["celestium"]="целестий",
        ["Gold Rush"]="Золотая лихорадка",
        ["Rusty Rae"]="Ржавая Рэй",
        ["Empowered"]="Усиленный",
        ["Yule Wyrm"]="Рождественский змей",
        ["Frostpeak"]="Морозный пик",
        ["Pet offer"]="Предложение питомца",
        ["Settings"]="Настройки",
        ["SETTINGS"]="НАСТРОЙКИ",
        ["Language"]="Язык",
        ["Required"]="Требуется",
        ["2x boost"]="Буст ×2",
        ["Recovery"]="Восстановление",
        ["Captured"]="Сохранён",
        ["Restored"]="Восстановлено",
        ["end rate"]="итог. доход",
        ["Ready in"]="Готово через",
        ["no reply"]="нет ответа",
        ["Rejected"]="Отклонено",
        ["Cooldown"]="Откат",
        ["Drinking"]="Использование зелья",
        ["Accuracy"]="Точность",
        ["Crucible"]="Тигель",
        ["Applying"]="Применение",
        ["Complete"]="Завершено",
        ["Uncommon"]="Необычное",
        ["Platinum"]="Платина",
        ["Obsidian"]="Обсидиан",
        ["Sapphire"]="Сапфир",
        ["platinum"]="платина",
        ["obsidian"]="обсидиан",
        ["sapphire"]="сапфир",
        ["Guardian"]="Защитник",
        ["Ascended"]="Вознесённый",
        ["Govarnie"]="Говарни",
        ["AutoSave"]="Автосохранение",
        ["Alchemy"]="Алхимия",
        ["English"]="English",
        ["Русский"]="Русский",
        ["Unknown"]="Неизвестно",
        ["ALL OFF"]="ВЫКЛ. ВСЁ",
        ["Balance"]="Баланс",
        ["Missing"]="Не хватает",
        ["Payback"]="Окупаемость",
        ["DETAILS"]="ПОДРОБНЕЕ",
        ["3x rush"]="Буст ×3",
        ["critDmg"]="крит. урон",
        ["ability"]="способность",
        ["PREVIEW"]="ПРОСМОТР",
        ["CAPTURE"]="ЗАПОМНИТЬ",
        ["Stopped"]="Остановлено",
        ["Applied"]="Применён",
        ["CLEARED"]="ПРОЙДЕНО",
        ["Hit DPS"]="DPS ударов",
        ["Revives"]="Оживления",
        ["present"]="есть",
        ["missing"]="отсутствует",
        ["Passive"]="Фоновый режим",
        ["Hitting"]="Удары",
        ["Brewing"]="Варка",
        ["to KEEP"]="на KEEP",
        ["pending"]="в ожидании",
        ["Upgrade"]="Улучшить",
        ["Replace"]="Заменить",
        ["Greaves"]="Поножи",
        ["Mithril"]="Мифрил",
        ["Emerald"]="Изумруд",
        ["Eclipse"]="Эклипс",
        ["mithril"]="мифрил",
        ["emerald"]="изумруд",
        ["Hoarder"]="Накопитель",
        ["Krampus"]="Крампус",
        ["Profile"]="Профиль",
        ["Reserve"]="Резерв",
        ["Loadout"]="Комплект",
        ["Mining"]="Шахты",
        ["Events"]="События",
        ["active"]="активно",
        ["Potion"]="Зелье",
        ["atkPct"]="урон %",
        ["defPct"]="защита %",
        ["Queued"]="В очереди",
        ["mining"]="добыча",
        ["damage"]="урон",
        ["Custom"]="Свой",
        ["FAILED"]="ПРОВАЛ",
        ["Damage"]="Урон",
        ["Dodges"]="Уклонения",
        ["(est.)"]="(оценка)",
        ["Queues"]="Очереди",
        ["Review"]="Проверь",
        ["review"]="проверь",
        ["Mine #"]="Шахта №",
        ["Refill"]="Заполнение",
        ["Closed"]="Закрыто",
        ["Revive"]="Оживление",
        ["budget"]="бюджет",
        ["target"]="цель",
        ["Normal"]="Обычное",
        ["Common"]="Обычное",
        ["Mythic"]="Мифическое",
        ["Dagger"]="Кинжал",
        ["Hammer"]="Молот",
        ["Helmet"]="Шлем",
        ["Gloves"]="Перчатки",
        ["Shield"]="Щит",
        ["Amulet"]="Амулет",
        ["dagger"]="кинжал",
        ["hammer"]="молот",
        ["helmet"]="шлем",
        ["gloves"]="перчатки",
        ["shield"]="щит",
        ["amulet"]="амулет",
        ["Copper"]="Медь",
        ["Silver"]="Серебро",
        ["copper"]="медь",
        ["silver"]="серебро",
        ["Sturdy"]="Крепкий",
        ["Fierce"]="Свирепый",
        ["Digger"]="Копатель",
        ["Forge"]="Ковка",
        ["Raids"]="Рейды",
        ["Tools"]="Инструм.",
        ["TOOLS"]="ИНСТРУМЕНТЫ",
        ["Phone"]="Телефон",
        ["CLEAR"]="ОЧИСТИТЬ",
        ["speed"]="скорость",
        ["hpPct"]="здоровье %",
        ["Grade"]="Ранг",
        ["steps"]="шага",
        ["Speed"]="Скорость",
        ["Power"]="Сила",
        ["Floor"]="Этаж",
        ["Owned"]="В наличии",
        ["State"]="Состояние",
        ["ready"]="готово",
        ["Error"]="Ошибка",
        ["ore/s"]="руд/с",
        ["net +"]="чистыми +",
        ["per s"]="в сек.",
        ["forge"]="ковка",
        ["batch"]="партия",
        ["chain"]="цепочка",
        ["Retry"]="Повтор",
        ["Lives"]="Жизни",
        ["Frost"]="Мороз",
        ["Place"]="Разместить",
        ["Level"]="Уровень",
        ["Stock"]="Запас",
        ["Sword"]="Меч",
        ["Spear"]="Копьё",
        ["Pants"]="Поножи",
        ["Boots"]="Ботинки",
        ["sword"]="меч",
        ["spear"]="копьё",
        ["pants"]="поножи",
        ["boots"]="ботинки",
        ["Stone"]="Камень",
        ["stone"]="камень",
        ["Lucky"]="Удачливый",
        ["Alpha"]="Альфа",
        ["Build"]="Билд",
        ["Added"]="Добавлено",
        ["Home"]="Главная",
        ["Tall"]="Вертикальный",
        ["Wide"]="Широкий",
        ["Stat"]="Стат",
        ["none"]="нет",
        ["crit"]="шанс крита",
        ["Tank"]="Танк",
        ["Raid"]="Рейд",
        ["gold"]="золото",
        ["drop"]="дроп",
        ["raid"]="рейд",
        ["Farm"]="Фарм",
        ["SAVE"]="СОХРАНИТЬ",
        ["LIVE"]="В БОЮ",
        ["Free"]="Доступно",
        ["Disk"]="Диск",
        ["snow"]="снежинки",
        ["Spot"]="Позиция",
        ["brew"]="варка",
        ["Sell"]="Продать",
        ["Hire"]="Нанять",
        ["hire"]="нанять",
        ["Need"]="Нужно",
        ["Sold"]="Продано",
        ["Wave"]="Волна",
        ["near"]="около",
        ["Card"]="Карта",
        ["Next"]="Следующий",
        ["with"]="на",
        ["Gold"]="Золото",
        ["Drop"]="Дроп",
        ["Crit"]="Крит",
        ["Fine"]="Хорошее",
        ["Rare"]="Редкое",
        ["Epic"]="Эпическое",
        ["Ring"]="Кольцо",
        ["ring"]="кольцо",
        ["Iron"]="Железо",
        ["Ruby"]="Рубин",
        ["iron"]="железо",
        ["ruby"]="рубин",
        ["Greg"]="Грег",
        ["Save"]="Сохранение",
        ["Gear"]="Экипировка",
        ["OFF"]="ВЫКЛ",
        ["Off"]="Выкл.",
        ["ADD"]="ДОБАВИТЬ",
        ["atk"]="урон",
        ["def"]="защита",
        ["min"]="мин",
        ["Net"]="Чистая цена",
        ["u/s"]="ед/с",
        ["ATK"]="АТК",
        ["DEF"]="ЗАЩ",
        ["DPS"]="DPS",
        ["Axe"]="Топор",
        ["axe"]="топор",
        ["Tin"]="Олово",
        ["tin"]="олово",
        ["ON"]="ВКЛ",
        ["hp"]="здоровье",
        ["Q:"]="Оч.:",
        ["Lv"]="ур.",
        ["HP"]="ОЗ",
    }
    for en,ru in pairs(words) do
        local first=en:sub(1,1)
        local b=L.buckets[first] or {}; L.buckets[first]=b
        b[#b+1]={en,ru}
    end
    for _,b in pairs(L.buckets) do table.sort(b,function(a,c) return #a[1]>#c[1] end) end
    local function word(c) return c~="" and c:match("[%w_]")~=nil end
    function L.translate(raw)
        if hub.v3.language~="ru" or type(raw)~="string" or raw=="" then return raw end
        if words[raw] then return words[raw] end
        if L.cache[raw] then return L.cache[raw] end
        local out,i={},1
        while i<=#raw do
            local match
            for _,p in ipairs(L.buckets[raw:sub(i,i)] or {}) do
                local en=p[1]; local last=i+#en-1
                if raw:sub(i,last)==en
                    and (not word(en:sub(1,1)) or not word(raw:sub(i-1,i-1)) or i==1)
                    and (not word(en:sub(-1)) or not word(raw:sub(last+1,last+1))) then match=p; break end
            end
            if match then out[#out+1]=match[2]; i=i+#match[1]
            else out[#out+1]=raw:sub(i,i); i=i+1 end
        end
        local result=table.concat(out)
        if L.cacheCount>=1024 then L.cache={}; L.cacheCount=0 end
        L.cache[raw]=result; L.cacheCount=L.cacheCount+1
        return result
    end
    function L.raw(o)
        local r=L.records[o]
        if r and o.Text==r.rendered then return r.raw end
        return o.Text
    end
    local function render(o,r)
        local t=L.translate(r.raw)
        -- Normalize standalone scientific-notation values in both languages.
        -- Do not modify IDs or editable TextBoxes.
        if t:find("[eE]") then
            t=t:gsub("%f[%w_]%d+%.?%d*[eE][%+%-]?%d+%f[^%w_]",function(token)
                local n=tonumber(token)
                if n and n<math.huge and n>=1000 then return fmt(n) end
                return token
            end)
        end
        r.rendered=t
        if o.Text~=t then o.Text=t end
    end
    function L.bind(o)
        if not (o:IsA("TextLabel") or o:IsA("TextButton")) then return end
        local r={raw=o.Text,rendered=o.Text}; L.records[o]=r
        o:GetPropertyChangedSignal("Text"):Connect(function()
            if o.Text==r.rendered then return end
            r.raw=o.Text; render(o,r)
        end)
        render(o,r)
    end
    function L.refresh()
        for o,r in pairs(L.records) do
            if o.Parent then
                if o.Text~=r.rendered then r.raw=o.Text end
                render(o,r)
            end
        end
    end
end

local function buildHubUI()
local groups={Events={"gifts","meteors","race","boss","boost","shopboost","lode","blast","ads"},Mining={"mine","wintermine","autosell"},Alchemy={"brew","collectbrew","potions","smartbrew"},Forge={"forge","smith","smithnative","gearsell"},Raids={"raiddodge","raidstrike","raidrevive","raidrepeat"}}
local tabs={"Home","Mining","Forge","Events","Alchemy","Raids","Tools","Settings"}
local order={"forge","gifts","meteors","race","boss","boost","shopboost","potions","autosell","lode","mine","wintermine","blast","collectbrew","brew","smith","smithnative","gearsell","ads","raiddodge","raidstrike","raidrevive","raidrepeat","smartbrew","loadouts"}
local C={bg=Color3.fromRGB(19,22,28),card=Color3.fromRGB(32,37,46),text=Color3.fromRGB(240,243,248),muted=Color3.fromRGB(147,159,175),accent=Color3.fromRGB(255,154,66),on=Color3.fromRGB(34,150,108),off=Color3.fromRGB(60,68,82)}
local function new(class,parent,props)
    local o=Instance.new(class)
    for k,v in pairs(props or {}) do o[k]=v end
    o.Parent=parent; hub.locale.bind(o); return o
end
local function corner(o,r) new("UICorner",o,{CornerRadius=UDim.new(0,r)}) end
local function label(p,t,x,y,w,h,size,col,bold)
    return new("TextLabel",p,{Text=t,Position=UDim2.fromOffset(x,y),Size=UDim2.fromOffset(w,h),BackgroundTransparency=1,TextColor3=col or C.text,Font=bold and Enum.Font.GothamBold or Enum.Font.Gotham,TextSize=size,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd})
end
local function btn(p,t,x,y,w,h,col)
    local b=new("TextButton",p,{Text=t,Position=UDim2.fromOffset(x,y),Size=UDim2.fromOffset(w,h),BackgroundColor3=col or C.card,BorderSizePixel=0,TextColor3=C.text,Font=Enum.Font.GothamBold,TextSize=13})
    corner(b,9); return b
end
local gui=new("ScreenGui",pg,{Name="PixelHubGUI",ResetOnSpawn=false,DisplayOrder=120,ZIndexBehavior=Enum.ZIndexBehavior.Sibling})
local main=new("Frame",gui,{Position=UDim2.fromOffset(12,65),Size=UDim2.fromOffset(330,510),BackgroundColor3=C.bg,BorderSizePixel=0,ClipsDescendants=true,Active=true})
corner(main,14); new("UIStroke",main,{Color=C.off,Thickness=1})
local scale=new("UIScale",main,{Scale=1})
local header=new("Frame",main,{Size=UDim2.fromOffset(330,60),BackgroundTransparency=1,Active=true})
label(header,"PIXEL HUB",14,7,210,25,20,C.accent,true)
local layoutLabel=label(header,"v3.10  /  Detecting layout",14,32,232,17,11,C.muted)
local collapse=btn(header,"-",254,12,30,30)
local close=btn(header,"X",290,12,28,30)
local body=new("Frame",main,{Position=UDim2.fromOffset(0,60),Size=UDim2.fromOffset(330,450),BackgroundTransparency=1})
local summary=label(body,"0 / 25 active",14,0,180,25,12,C.muted,true)
local allOff=btn(body,"ALL OFF",238,0,78,25,C.off)
local pages,tabButtons,rows={},{},{}
local selected="Home"
local function switch(name)
    selected=name
    for k,p in pairs(pages) do p.Visible=k==name; tabButtons[k].BackgroundColor3=k==name and C.on or C.card end
end
for i,name in ipairs(tabs) do
    local tab=btn(body,name,10+((i-1)%4)*78,32+math.floor((i-1)/4)*32,74,28,C.card); tab.TextSize=11
    tabButtons[name]=tab
    local scroll=new("ScrollingFrame",body,{Position=UDim2.fromOffset(10,100),Size=UDim2.fromOffset(310,340),BackgroundTransparency=1,BorderSizePixel=0,CanvasSize=UDim2.fromOffset(0,0),AutomaticCanvasSize=Enum.AutomaticSize.Y,ScrollBarThickness=3,ScrollBarImageColor3=C.muted,ScrollingDirection=Enum.ScrollingDirection.Y,Visible=false})
    new("UIListLayout",scroll,{Padding=UDim.new(0,6),SortOrder=Enum.SortOrder.LayoutOrder})
    pages[name]=scroll
    connect(tab.Activated,function() switch(name) end)
end
local function toggle(m,value)
    if m.enabled==value then return end
    if value and hub.v3.blockedQueue(m.id) then status(m,"Interrupted order: review queues in Settings"); return end
    if value and (m.id=="smith" or m.id=="smithnative") and hub.smithModeBlocked(m.id) then
        status(m,"Stop other smith / recover pending order first"); return
    end
    m.enabled=value; m.generation=m.generation+1; m.next=0
    if m.id=="autosell" then m.cleanup=not value and m.owns==true end
    if m.reset then m.reset() end
    m.status=value and "Waiting..." or "Off"
    if m.id=="mine" or m.id=="wintermine" then
        m.planInfo=nil
        if not value and hub.mineTransaction==m then hub.mineTransaction=nil end
        if value and not m.batchPending and hub.v3.mineRecovery and hub.v3.mineRecovery[m.id] then Econ.markBatch(m,false) end
    end
    if m.id=="race" and value then raceSeen=weak(); lastRaceJoin=-math.huge end
    if hub.v3.readyToSave and not hub.v3.closing then hub.v3.nextSaveCheck=0 end
end
local function panel(p,h,ord)
    local f=new("Frame",p,{Size=UDim2.new(1,-5,0,h),LayoutOrder=ord,BackgroundColor3=C.card,BorderSizePixel=0})
    corner(f,10); return f
end
local function fold(p,child,title,ord,open)
    local wrap=panel(p,36,ord); wrap.ClipsDescendants=true
    local b=btn(wrap,title..(open and "  -" or "  +"),5,3,294,30,C.off); b.TextXAlignment=Enum.TextXAlignment.Left
    child.Parent=wrap; child.Position=UDim2.fromOffset(0,36); child.Size=UDim2.new(1,0,0,child.Size.Y.Offset)
    local function resize() child.Visible=open==true; wrap.Size=UDim2.new(1,-5,0,open and child.Size.Y.Offset+36 or 36); b.Text=title..(open and "  -" or "  +") end
    connect(b.Activated,function() open=not open; resize() end)
    connect(child:GetPropertyChangedSignal("Size"),resize); resize(); return wrap
end
for name,ids in pairs(groups) do
    for i,id in ipairs(ids) do
        local m=hub.modules[id]
        local isMine=id=="mine" or id=="wintermine"
        local h=isMine and 98 or ((name=="Mining" or id=="blast") and 98 or 72)
        local row=panel(pages[name],h,name=="Alchemy" and i or i)
        label(row,m.title,11,5,220,20,14,C.text,true)
        label(row,m.description,11,27,280,17,10,C.muted)
        local st=label(row,"Off",11,48,238,20,11,C.muted)
        local count=label(row,"0",250,48,39,20,11,C.muted); count.TextXAlignment=Enum.TextXAlignment.Right
        local sw=btn(row,"OFF",238,6,54,30,C.off)
        local detail
        local tracking
        if isMine then
            row.ClipsDescendants=true
            local goal=label(row,"No target",11,72,280,56,12,C.accent,true)
            goal.TextWrapped=true; goal.TextTruncate=Enum.TextTruncate.None
            local balance=label(row,"Balance: --",11,132,280,20,12,C.text)
            local price=label(row,"Required: --",11,152,280,20,12,C.text)
            local missing=label(row,"Missing: --",11,172,280,20,12,C.text)
            local bar=new("Frame",row,{Position=UDim2.fromOffset(11,196),Size=UDim2.fromOffset(280,7),BackgroundColor3=C.off,BorderSizePixel=0}); corner(bar,4)
            local fill=new("Frame",bar,{Size=UDim2.fromScale(0,1),BackgroundColor3=C.accent,BorderSizePixel=0}); corner(fill,4)
            local income=label(row,"Cash flow: --",11,208,280,20,12,C.muted)
            local eta=label(row,"Time to buy: --",11,228,280,20,12,C.accent,true)
            local gain=label(row,"Expected gain: --",11,248,280,20,12,C.muted)
            local roi=label(row,"Payback: --",11,268,280,20,12,C.muted)
            local potential=label(row,"Sale model: --",11,288,280,20,11,C.muted)
            local forecast=label(row,"Projected cash: --",11,308,280,20,11,C.muted)
            local transport=label(row,"Transport: --",11,328,280,20,11,C.muted)
            local reason=label(row,"",11,348,280,36,11,C.accent)
            reason.TextWrapped=true; reason.TextTruncate=Enum.TextTruncate.None
            tracking={goal=goal,balance=balance,price=price,missing=missing,fill=fill,income=income,eta=eta,gain=gain,roi=roi,potential=potential,forecast=forecast,transport=transport,reason=reason}
            local projected=label(row,"Lookahead: --",11,391,280,58,11,C.accent); projected.TextWrapped=true; tracking.projected=projected
            for _,child in ipairs(row:GetChildren()) do if child:IsA("GuiObject") and child.Position.Y.Offset>=72 then child.Position=child.Position+UDim2.fromOffset(0,27) end end
            local expanded=false; local more=btn(row,"DETAILS +",11,71,280,23,C.off)
            connect(more.Activated,function() expanded=not expanded; row.Size=UDim2.new(1,-5,0,expanded and 485 or 98); more.Text=expanded and "DETAILS -" or "DETAILS +" end)
        elseif h>80 then detail=label(row,"",11,72,280,23,11,C.accent) end
        rows[id]={st=st,count=count,sw=sw,detail=detail,tracking=tracking,page=name}
        connect(sw.Activated,function() toggle(m,not m.enabled) end)
    end
end
local ap=pages.Alchemy
local selector=panel(ap,120,10)
label(selector,"Potion / batch",11,5,275,19,14,C.accent,true)
local choose=btn(selector,recipeName(Alchemy.Recipes[1].id).."  v",10,29,285,32,C.off)
local batchBtns={}
for i,n in ipairs(Alchemy.Batches) do
    local b=btn(selector,"x"..n,10+(i-1)*65,70,60,35,C.off); batchBtns[n]=b
    connect(b.Activated,function() hub.batch=n end)
end
local add=btn(selector,"ADD",210,70,85,35,C.on)
local dropdown=panel(ap,0,11); dropdown.Visible=false
local dropdownOpen=false
connect(choose.Activated,function()
    dropdownOpen=not dropdownOpen; dropdown.Visible=dropdownOpen
    dropdown.Size=UDim2.new(1,-5,0,dropdownOpen and (#Alchemy.Recipes*33+12) or 0)
end)
for i,r in ipairs(Alchemy.Recipes) do
    local b=btn(dropdown,recipeName(r.id),10,6+(i-1)*33,285,30,C.off)
    connect(b.Activated,function()
        hub.selectedRecipe=i; dropdownOpen=false; dropdown.Visible=false; dropdown.Size=UDim2.new(1,-5,0,0)
    end)
end
local queueBox=panel(ap,68,12)
label(queueBox,"Brew queue (FIFO)",11,4,185,24,14,C.accent,true)
local clearQueue=btn(queueBox,"CLEAR",220,4,75,25,C.off)
local queueRows={}
local queueSignature=""
local function redrawQueue()
    local sig=""; for _,q in ipairs(hub.queue) do sig=sig..q.id..":"..q.n..";" end
    if sig==queueSignature then return end
    queueSignature=sig
    for _,r in ipairs(queueRows) do r:Destroy() end; table.clear(queueRows)
    if #hub.queue==0 then
        local l=label(queueBox,"Queue is empty",11,34,280,24,12,C.muted); table.insert(queueRows,l)
    else
        for i,q in ipairs(hub.queue) do
            local row=new("Frame",queueBox,{Position=UDim2.fromOffset(10,32+(i-1)*32),Size=UDim2.fromOffset(285,30),BackgroundTransparency=1})
            table.insert(queueRows,row)
            label(row,i..". "..recipeName(q.id).." x"..q.n,0,0,245,30,12,C.text)
            local del=btn(row,"X",248,2,34,26,C.off)
            -- destroyed queue rows own this connection, no global connection leak
            del.Activated:Connect(function()
                for j,v in ipairs(hub.queue) do
                    if v==q then
                        if j==1 and hub.v3.brewInFlight then return end
                        table.remove(hub.queue,j); hub.v3.queueChanged(); break
                    end
                end
            end)
        end
    end
    queueBox.Size=UDim2.new(1,-5,0,math.max(68,38+#hub.queue*32))
end
connect(add.Activated,function()
    if #hub.queue>=30 then return end
    table.insert(hub.queue,{id=Alchemy.Recipes[hub.selectedRecipe].id,n=hub.batch}); hub.v3.queueChanged()
end)
connect(clearQueue.Activated,function()
    if hub.v3.brewInFlight then for i=#hub.queue,2,-1 do table.remove(hub.queue,i) end
    else table.clear(hub.queue) end
    hub.v3.queueChanged()
end)
queueSignature="!"; redrawQueue()
local brewInfo=panel(ap,74,8)
local brewTitle=label(brewInfo,"Cauldron: empty",11,7,280,24,14,C.text,true)
local brewTime=label(brewInfo,"",11,33,280,22,12,C.muted)
local bar=new("Frame",brewInfo,{Position=UDim2.fromOffset(11,58),Size=UDim2.fromOffset(280,7),BackgroundColor3=C.off,BorderSizePixel=0}); corner(bar,4)
local fill=new("Frame",bar,{Size=UDim2.fromScale(0,1),BackgroundColor3=C.accent,BorderSizePixel=0}); corner(fill,4)
local potionRows={}
local potionPanel=panel(ap,250,14)
label(potionPanel,"Automatic potion use",11,5,280,22,14,C.accent,true)
label(potionPanel,"Potion",11,29,108,20,11,C.muted)
label(potionPanel,"2x",125,29,53,20,11,C.muted)
label(potionPanel,"3x",185,29,53,20,11,C.muted)
label(potionPanel,"Always",245,29,53,20,11,C.muted)
local pi=0
for _,r in ipairs(Alchemy.Recipes) do
    if r.buff then
        pi=pi+1
        local y=50+(pi-1)*44
        local name=label(potionPanel,recipeName(r.id),11,y,110,22,11,C.text)
        name.TextWrapped=true; name.TextTruncate=Enum.TextTruncate.None
        local timer=label(potionPanel,"--",11,y+23,110,17,10,C.muted)
        for j,k in ipairs({"normal","rush","always"}) do
            local b=btn(potionPanel,"OFF",123+(j-1)*59,y+4,55,30,C.off)
            table.insert(potionRows,{b=b,id=r.id,k=k,timer=j==1 and timer or nil})
            connect(b.Activated,function()
                hub.potions[k][r.id]=not hub.potions[k][r.id]
                hub.modules.potions.next=0
                hub.v3.queueChanged()
            end)
        end
    end
end
do
    local tip=label(potionPanel,"Always: renew with one dose of time left. Requires Auto Drink and available potions.",11,52+pi*44,280,42,10,C.muted)
    tip.TextWrapped=true; tip.TextTruncate=Enum.TextTruncate.None
end
potionPanel.Size=UDim2.new(1,-5,0,99+pi*44)
fold(ap,potionPanel,"Potion use / boost settings",14,false)
do
    local F=require(cfg.Forging)
    local R=require(cfg.Rarities)
    local fp=pages.Forge
    local Q=hub.smithOrders
    local types=Items.TypeOrder; local ti,qi=1,#R.Qualities
    local function boxInput(p,t,x,y,w,h)
        local o=new("TextBox",p,{Text=t,ClearTextOnFocus=false,Position=UDim2.fromOffset(x,y),Size=UDim2.fromOffset(w,h),BackgroundColor3=C.off,BorderSizePixel=0,TextColor3=C.text,Font=Enum.Font.GothamMedium,TextSize=14}); corner(o,7); return o
    end
    local p=panel(fp,212,5)
    label(p,"NEW FORGE ORDER",11,5,280,20,14,C.accent,true)
    local tb=btn(p,Items.Types[types[ti]].name,10,30,140,32,C.off)
    local qb=btn(p,R.Qualities[qi].id,155,30,140,32,C.off)
    connect(tb.Activated,function() ti=ti%#types+1; tb.Text=Items.Types[types[ti]].name end)
    connect(qb.Activated,function() qi=qi%#R.Qualities+1; qb.Text=R.Qualities[qi].id end)
    label(p,"Minimum accuracy %",11,68,185,28,12,C.muted)
    local accuracy=boxInput(p,"95",210,68,85,30)
    local msg=label(p,"Type / quality: tap to cycle",11,100,280,22,11,C.muted)
    local statOptions={"none","atk","hp","def","speed","crit","critDmg","atkPct","hpPct","defPct","ability"}; local si=1
    local sb=btn(p,"Stat: none",10,126,140,30,C.off); local minValue=boxInput(p,"0",155,126,140,30)
    connect(sb.Activated,function() si=si%#statOptions+1; sb.Text="Stat: "..statOptions[si] end)
    label(p,"Quantity (1–20) / stat in raw units",11,161,205,28,11,C.muted)
    local quantity=boxInput(p,"1",228,161,67,30)
    local orePanel=panel(fp,150+#F.OreOrder*34,6)
    label(orePanel,"MATERIALS / 10–200 ores",11,5,280,23,14,C.accent,true)
    local inputs={}
    for i,id in ipairs(F.OreOrder) do
        local y=30+(i-1)*34
        label(orePanel,Materials.ById[id].name,11,y,160,29,12,C.text)
        local b=boxInput(orePanel,"0",208,y,85,29); inputs[id]=b
    end
    local yy=30+#F.OreOrder*34
    local add=btn(orePanel,"ADD CUSTOM ORDER",10,yy,285,26,C.on)
    local preview=btn(orePanel,"PREVIEW",10,yy+32,140,26,C.off)
    local alt=btn(orePanel,"CHEAPER MIX",155,yy+32,140,26,C.off)
    local report=label(orePanel,"",11,yy+60,280,53,10,C.muted); report.TextWrapped=true; report.TextTruncate=Enum.TextTruncate.None
    local function readInputs()
        local ores={}
        for id,b in pairs(inputs) do local n=tonumber(b.Text); if not n or n<0 or n%1~=0 or n>200 then return nil,"Invalid amount: "..id end; if n>0 then ores[id]=n end end
        local acc=tonumber(accuracy.Text); if not acc or acc<0 or acc>100 then return nil,"Invalid accuracy" end
        return ores,acc
    end
    local function showPreview(o,acc)
        local v,why=hub.v3.preview(types[ti],R.Qualities[qi].id,acc,o)
        if not v then report.Text=why; return end
        local a={}; for _,k in ipairs({"atk","hp","def","speed","crit","critDmg","atkPct","hpPct","defPct"}) do if v.stats[k] then a[#a+1]=k.." "..fmt(v.stats[k]) end end
        report.Text=v.def.name.." / "..v.grade.." / ore value "..fmt(v.cost).."\n"..table.concat(a," | ")
    end
    connect(add.Activated,function()
        local ores,acc=readInputs(); if not ores then report.Text=acc; return end
        local count=hub.v3.num(quantity.Text,1,20,1); local k=si>1 and statOptions[si] or nil; local val=tonumber(minValue.Text)
        if k and (not val or val<0) then report.Text="Invalid stat filter"; return end
        if #Q.queue+count>100 then report.Text="Queue limit: 100"; return end
        for _=1,count do local ok,why=hub.smithAdd(types[ti],R.Qualities[qi].id,acc,ores,k,val); if not ok then report.Text=why; return end end
        report.Text="Queued x"..count; msg.Text=hub.locale.raw(report)
    end)
    connect(preview.Activated,function() local o,a=readInputs(); if o then showPreview(o,a) else report.Text=a end end)
    connect(alt.Activated,function()
        local o,a=readInputs(); if not o then report.Text=a; return end
        local k=si>1 and statOptions[si] or nil; local val=tonumber(minValue.Text); if k and (not val or val<0) then report.Text="Invalid stat filter"; return end
        if not Store.state then report.Text="Waiting for inventory"; return end
        local x,why=hub.v3.alternate(types[ti],R.Qualities[qi].id,a,o,Store.state,k,val)
        if not x then report.Text=why; return end
        for id,b in pairs(inputs) do b.Text=tostring(x[id] or 0) end; showPreview(x,a)
    end)
    fold(fp,p,"1. Custom order / stat filters",5,false)
    fold(fp,orePanel,"2. Recipe / calculator",6,false)
    -- Swift DPS build: maximum Swift, strong raw dagger damage, full damage/crit traits on armor.
    -- Boots prioritize maximum movement; ring prioritizes critical damage among tested mixes.
    local templates={
        {"Max ATK Swift Dagger","dagger",{eclipsium=63,mithril=27}},
        {"Max Speed Boots","boots",{mithril=60,obsidian=60,eclipsium=59,thunderite=21}},
        {"Swift DPS Gloves","gloves",{mithril=3,eclipsium=3,void_crystal=3,dragon_crystal=1}},
        {"Swift DPS Helmet","helmet",{mithril=6,eclipsium=6,void_crystal=6,dragon_crystal=2}},
        {"Swift DPS Greaves","pants",{mithril=9,eclipsium=9,void_crystal=9,dragon_crystal=3}},
        {"Swift DPS Shield","shield",{mithril=12,eclipsium=12,void_crystal=12,dragon_crystal=4}},
        {"Swift DPS Chestplate","chestplate",{mithril=15,eclipsium=15,void_crystal=15,dragon_crystal=5}},
        {"Swift Crit Ring","ring",{mithril=60,obsidian=60,eclipsium=59,void_crystal=10,thunderite=11}},
        {"Swift DPS Amulet","amulet",{mithril=9,eclipsium=9,void_crystal=9,dragon_crystal=3}}
    }
    local t=panel(fp,134+#templates*34,7)
    label(t,"SWIFT DPS / Mythic + S (95%)",11,5,280,22,14,C.accent,true)
    for i,v in ipairs(templates) do
        local b=btn(t,v[1].."  +",10,29+(i-1)*34,285,30,C.off)
        connect(b.Activated,function() local ok,why=hub.smithAdd(v[2],"Mythic",95,v[3]); msg.Text=why end)
    end
    local function addRange(first,last)
        for i=first,last do local v=templates[i]; local ok,why=hub.smithAdd(v[2],"Mythic",95,v[3]); if not ok then msg.Text=why; return end end
        msg.Text="Set added"
    end
    local y=29+#templates*34
    local set=btn(t,"QUEUE FULL SWIFT ARMOR SET",10,y,285,30,C.on)
    connect(set.Activated,function() addRange(2,7) end)
    local jewelry=btn(t,"QUEUE SWIFT JEWELRY SET",10,y+34,285,30,C.on)
    connect(jewelry.Activated,function() addRange(8,9) end)
    local full=btn(t,"QUEUE COMPLETE SWIFT DPS BUILD",10,y+68,285,30,C.on)
    connect(full.Activated,function() addRange(1,9) end)
    fold(fp,t,"Swift DPS presets",7,false)
    local recovery=panel(fp,75,8)
    label(recovery,"Recovery: turn both Blacksmith modes off",11,5,280,19,10,C.muted)
    local abandon=btn(recovery,"ABANDON TRACKING / KEEP NEW GEAR",10,29,285,32,C.off)
    connect(abandon.Activated,function() msg.Text=hub.smithAbandon() and "Tracking reset; gear protected" or "Stop smith and finish craft first" end)
    fold(fp,recovery,"Recovery",8,false)
    local list=panel(fp,90,9)
    label(list,"FORGE QUEUE",11,5,210,22,14,C.accent,true)
    local clear=btn(list,"CLEAR",230,5,65,24,C.off)
    connect(clear.Activated,function() for i=#Q.queue,1,-1 do hub.smithRemove(i) end end)
    local items=new("Frame",list,{BackgroundTransparency=1,Position=UDim2.fromOffset(10,32),Size=UDim2.fromOffset(285,55)})
    local sig=nil
    hub.drawSmith=function()
        local parts={tostring(#Q.done),tostring(hub.smithPending())}
        for _,q in ipairs(Q.queue) do parts[#parts+1]=tostring(q) end
        local key=table.concat(parts,"|"); if key==sig then return end; sig=key
        items:ClearAllChildren(); local y=0
        for i,q in ipairs(Q.queue) do
            local ores={}; for _,id in ipairs(F.OreOrder) do if q.ores[id] then ores[#ores+1]=Materials.ById[id].name.." "..q.ores[id] end end
            local r=label(items,i..". "..Items.Types[q.kind].name.." / "..q.quality.." / "..q.accuracy.."%"..(q.minStat and (" / "..q.minStat..">="..q.minValue) or ""),0,y,247,22,11,C.text,true)
            local d=label(items,table.concat(ores,", "),0,y+22,247,38,10,C.muted); d.TextWrapped=true
            local b=btn(items,"X",252,y,31,26,C.off); b.Activated:Connect(function() hub.smithRemove(i) end); y=y+62
        end
        if #Q.queue==0 then label(items,"Queue empty",0,y,280,22,12,C.muted); y=y+24 end
        label(items,"LOCKED ORDERS: "..#Q.done,0,y,280,22,12,C.accent,true); y=y+25
        for i=math.max(1,#Q.done-9),#Q.done do local d=Q.done[i]; local v=label(items,d.name.." / "..d.quality.." / "..(d.native and (d.grade and ("Grade "..d.grade) or "Grade unknown") or (d.accuracy.."%")),0,y,280,23,11,C.text); y=y+24 end
        items.Size=UDim2.fromOffset(285,y); list.Size=UDim2.new(1,-5,0,y+40)
    end
    fold(fp,list,"Forge queue / locked orders",9,true)
end

-- V3 GUI TOOLS
do
    local V=hub.v3
    local completedAtStart=#hub.smithOrders.done
    local function textBlock(p,t,x,y,w,h,size,col)
        local l=label(p,t,x,y,w,h,size,col); l.TextWrapped=true; l.TextTruncate=Enum.TextTruncate.None; l.TextYAlignment=Enum.TextYAlignment.Top; return l
    end
    local function input(p,t,x,y,w,h)
        local o=new("TextBox",p,{Text=t,ClearTextOnFocus=false,Position=UDim2.fromOffset(x,y),Size=UDim2.fromOffset(w,h),BackgroundColor3=C.off,BorderSizePixel=0,TextColor3=C.text,Font=Enum.Font.GothamMedium,TextSize=13}); corner(o,7); return o
    end
    local function cycle(p,values,initial,x,y,w,h,fn)
        local i=1; for j,v in ipairs(values) do if v==initial then i=j end end
        local b=btn(p,tostring(values[i]).."  >",x,y,w,h,C.off)
        connect(b.Activated,function() i=i%#values+1; b.Text=tostring(values[i]).."  >"; fn(values[i]) end)
        return b
    end
    local function option(p,k,title,y)
        label(p,title,10,y,220,29,12,C.text)
        local b=btn(p,V[k] and "ON" or "OFF",235,y,60,29,V[k] and C.on or C.off)
        connect(b.Activated,function() V[k]=not V[k]; b.Text=V[k] and "ON" or "OFF"; b.BackgroundColor3=V[k] and C.on or C.off end)
        return b
    end
    -- Home: only four compact metrics, chart, and links. No wall of switch rows.
    local home=pages.Home
    local overview=panel(home,132,1)
    label(overview,"SESSION OVERVIEW",11,5,280,22,13,C.accent,true)
    label(overview,"Observed gold in",11,32,136,18,11,C.muted)
    local gold=label(overview,"--",11,48,136,25,19,C.text,true)
    label(overview,"Gold / hour (obs.)",151,32,143,18,11,C.muted)
    local rate=label(overview,"--",151,48,143,25,19,C.text,true)
    label(overview,"Orders locked",11,79,136,17,11,C.muted)
    local crafts=label(overview,"0",11,96,136,25,19,C.text,true)
    label(overview,"Raids won / tracked",151,79,143,17,11,C.muted)
    local raids=label(overview,"0 / 0",151,96,143,25,19,C.text,true)
    local history=panel(home,96,2)
    label(history,"BALANCE HISTORY",11,4,280,20,12,C.accent,true)
    local bars={}; for i=1,16 do local f=new("Frame",history,{BackgroundColor3=C.accent,BorderSizePixel=0,AnchorPoint=Vector2.new(0,1),Position=UDim2.fromOffset(11+(i-1)*17.5,73),Size=UDim2.fromOffset(12,2)}); corner(f,3); bars[i]=f end
    local chartNote=label(history,"Sampling every 15s",11,74,280,19,10,C.muted)
    local quick=panel(home,110,3)
    label(quick,"WORKSPACE",11,4,280,22,13,C.accent,true)
    local states=textBlock(quick,"",11,30,280,48,11,C.muted)
    local tools=btn(quick,"TOOLS",10,77,140,26,C.off); connect(tools.Activated,function() switch("Tools") end)
    local settings=btn(quick,"SETTINGS",155,77,140,26,C.off); connect(settings.Activated,function() switch("Settings") end)
    -- Mining options with explicit opt-ins. Existing two switches remain visible at top.
    local mp=pages.Mining; local mo=panel(mp,233,6)
    label(mo,"Planning horizon / search depth",11,4,280,22,12,C.accent,true)
    local hvals={"5 min","15 min","60 min"}; local hmap={["5 min"]=300,["15 min"]=900,["60 min"]=3600}
    cycle(mo,hvals,V.horizon==300 and "5 min" or V.horizon==3600 and "60 min" or "15 min",10,30,140,30,function(v) V.horizon=hmap[v] end)
    cycle(mo,{"3 steps","4 steps","5 steps"},V.depth.." steps",155,30,140,30,function(v) V.depth=tonumber(v:sub(1,1)) end)
    option(mo,"transport","Upgrade transport",66)
    option(mo,"storage","Expand full warehouse",99)
    option(mo,"unlock","Open next mine + hire budget",132)
    option(mo,"dry","Dry run (mining / loadouts)",165)
    textBlock(mo,"Batches reserve all hires before selling. Refunds reduce net cost, not the safety budget. Dry run pauses batch spending.",11,199,280,30,10,C.muted)
    fold(mp,mo,"Planning & optional spending",6,false)
    -- Forge session statistics and generated build recommendations (not claimed global maxima).
    local fp=pages.Forge
    local fs=panel(fp,77,0)
    local fStats=textBlock(fs,"",11,8,280,62,12,C.muted)
    fold(fp,fs,"Crafting statistics",0,false)
    local builds=panel(fp,170,10)
    label(builds,"Generated recipe candidates",11,5,280,22,13,C.accent,true)
    local buildGoal="DPS"; cycle(builds,{"DPS","Tank","Raid","Speed"},buildGoal,10,31,140,30,function(v) buildGoal=v; V.buildPlan=nil end)
    local calc=btn(builds,"CALCULATE",155,31,140,30,C.off)
    local buildText=textBlock(builds,"Uses current inventory, approximate item formulas. No ore spent during preview.",11,66,280,61,11,C.muted)
    local queueBuild=btn(builds,"QUEUE PREVIEWED SET",10,131,285,30,C.on)
    local function buildCandidate(s,goal)
        local F=V.F; local plan={}; local kinds={"dagger","helmet","chestplate","gloves","pants","boots","shield","ring","amulet"}
        local supply={}; for _,id in ipairs(F.OreOrder) do supply[id]=V.available(s,id,false) end
        local function score(p)
            local z=p.stats
            if goal=="Tank" then return (z.hp or 0)+2*(z.def or 0)+10000*((z.hpPct or 0)+(z.defPct or 0)) end
            if goal=="Speed" then return (z.speed or 0)*1000+(z.atk or 0) end
            if goal=="Raid" then return (z.atk or 0)*4+(z.hp or 0)*.5+(z.def or 0)*2+10000*((z.atkPct or 0)+(z.hpPct or 0)*.5+(z.crit or 0)+(z.critDmg or 0)*.3) end
            return (z.atk or 0)*(p.def.atkSpeed or 1)+10000*((z.atkPct or 0)+(z.crit or 0)+(z.critDmg or 0)*.3)
        end
        -- Evaluate pure materials and common 70/30 mixes at two quantities.
        -- Greedy reservation across the set prevents proposing more than current stock for the first attempts.
        for _,kind in ipairs(kinds) do
            local best,bscore=nil,-math.huge
            local function test(ores)
                for id,n in pairs(ores) do if supply[id]<n then return end end
                local r=F.evaluate(ores); if not r or r.tier>(s.forgeLevel or 0) then return end
                if (kind=="ring" or kind=="amulet") and r.tier<F.AccessoryTier then return end
                local p=V.preview(kind,"Mythic",95,ores); if not p then return end
                local n=score(p); if n>bscore then best={kind=kind,ores=ores,name=p.def.name}; bscore=n end
            end
            for _,id in ipairs(F.OreOrder) do
                for _,n in ipairs({10,30,90,200}) do
                    test({[id]=n})
                    for _,mix in ipairs(F.OreOrder) do if mix~=id and F.Traits[mix] then local m=math.floor(n*.3); test({[id]=n-m,[mix]=m}) end end
                end
            end
            if best then for id,n in pairs(best.ores) do supply[id]=supply[id]-n end; plan[#plan+1]=best end
        end
        return plan
    end
    connect(calc.Activated,function()
        local s=Store.state; if not s or not s.materials then buildText.Text="Waiting for inventory"; return end
        local ok,result=pcall(buildCandidate,s,buildGoal)
        if not ok then V.log("Build",result); buildText.Text="Build calculator error"; return end
        V.buildPlan=result; local a={}; for _,q in ipairs(result) do a[#a+1]=q.name end
        buildText.Text=#result.." / 9 recipes (first-attempt budget)\n"..table.concat(a,", ")
    end)
    connect(queueBuild.Activated,function()
        if not V.buildPlan then buildText.Text="Calculate a set first"; return end
        if #hub.smithOrders.queue+#V.buildPlan>100 then buildText.Text="Queue limit: 100"; return end
        for _,q in ipairs(V.buildPlan) do local ok,why=hub.smithAdd(q.kind,"Mythic",95,q.ores); if not ok then buildText.Text=why; return end end
        buildText.Text="Queued "..#V.buildPlan.." recipes; retries require more ore"; V.buildPlan=nil
    end)
    fold(fp,builds,"DPS / Tank / Raid recipe builder",10,false)
    -- Stock planner targets: edit one selected potion; no massive list of inputs.
    local sp=panel(ap,142,15); local rid=Alchemy.Recipes[1].id
    label(sp,"Maintain stock / desired total",11,4,280,22,12,C.accent,true)
    local choices={}; local idByName={}; for _,r in ipairs(Alchemy.Recipes) do local n=recipeName(r.id); choices[#choices+1]=n; idByName[n]=r.id end
    local stockInput=input(sp,tostring(V.targets[rid] or 0),205,31,90,31)
    cycle(sp,choices,choices[1],10,31,190,31,function(n) rid=idByName[n]; stockInput.Text=tostring(V.targets[rid] or 0) end)
    local stock=label(sp,"--",11,65,280,21,11,C.muted)
    local stockSave=btn(sp,"SAVE TARGET",10,91,285,30,C.on)
    connect(stockSave.Activated,function() V.targets[rid]=V.num(stockInput.Text,0,100000,0); stockInput.Text=tostring(V.targets[rid]); V.log("Stock",rid.." target "..stockInput.Text) end)
    fold(ap,sp,"Stock targets / estimated cost",15,false)
    -- Tools are accordions. Explicit preview and apply, so no incidental gear changes.
    local tp=pages.Tools; local petPanel=panel(tp,240,1)
    label(petPanel,"Optimize equipped pet bonuses",11,4,280,23,12,C.accent,true)
    cycle(petPanel,{"mining","damage","gold","drop","hp","raid"},V.petGoal,10,31,140,30,function(g) V.petGoal=g; V.petPreview=nil end)
    local petCalc=btn(petPanel,"PREVIEW",155,31,140,30,C.off)
    local petText=textBlock(petPanel,"Choose a goal, then preview your owned pets.",11,67,280,120,11,C.muted)
    local petApply=btn(petPanel,"APPLY PREVIEW",10,194,285,32,C.on)
    local loadText
    local function beginApply(q)
        local m=hub.modules.loadouts
        if m.enabled or m.busy then return false,"Loadout already running" end
        if hub.v3.dry then return false,"Dry run enabled" end
        if not q or not q.ids or not next(q.ids) then return false,"Preview / save a loadout first" end
        V.apply=q; toggle(m,true); return true,"Queued loadout"
    end
    connect(petCalc.Activated,function()
        local s=Store.state; local ok,ids,b,list=pcall(V.petPlan,s,V.petGoal)
        if not ok or not b then petText.Text="Pet state unavailable"; return end
        V.petPreview=ids; local lines={}
        for i=1,#ids do local p=list[i]; lines[#lines+1]=p.name.." ★"..p.stars..(p.trait and " / "..p.trait.name or "") end
        lines[#lines+1]=string.format("Mining x%.2f | ATK x%.2f | HP x%.2f",b.mining,b.damage,b.hp)
        lines[#lines+1]=string.format("Gold x%.2f | Drop x%.2f",b.gold,b.drop)
        petText.Text=table.concat(lines,"\n")
    end)
    connect(petApply.Activated,function() local ok,why=beginApply({kind="pet",ids=V.petPreview}); if not ok then petText.Text=why end end)
    fold(tp,petPanel,"Pet Manager",1,false)
    local gear=panel(tp,190,2)
    label(gear,"Optimize actual owned equipment",11,5,280,22,12,C.accent,true)
    cycle(gear,{"DPS","Tank","Raid","Speed"},V.gearGoal,10,31,140,30,function(g) V.gearGoal=g; V.gearPreview=nil end)
    local gearCalc=btn(gear,"PREVIEW",155,31,140,30,C.off)
    local gearText=textBlock(gear,"Uses heroStats, crit cap and equipped bonuses.",11,67,280,74,11,C.muted)
    local gearApply=btn(gear,"APPLY PREVIEW",10,148,285,31,C.on)
    connect(gearCalc.Activated,function()
        local ok,ids,score,old,h=pcall(V.gearPlan,Store.state,V.gearGoal)
        if not ok or not ids then gearText.Text="Equipment state unavailable"; if not ok then V.log("Gear",ids) end; return end
        V.gearPreview=ids; local delta=old>0 and (score/old-1)*100 or 0
        gearText.Text=string.format("%s: %s (%+.1f%%)\nDPS %s | HP %s | DEF %s\nSpeed %.1f | Crit %.1f%% | Power %s",V.gearGoal,fmt(score),delta,fmt(V.dps(h)),fmt(h.hp),fmt(h.def),h.speed,h.crit*100,fmt(h.power))
    end)
    connect(gearApply.Activated,function() local ok,why=beginApply({kind="gear",ids=V.gearPreview}); if not ok then gearText.Text=why end end)
    fold(tp,gear,"Equipment optimizer",2,false)
    local prof=panel(tp,178,3); local profile="Farm"
    label(prof,"Named loadouts / explicit save",11,4,280,22,12,C.accent,true)
    cycle(prof,{"Farm","Speed","DPS","Raid","Tank"},profile,10,31,140,30,function(v) profile=v end)
    local saveProf=btn(prof,"CAPTURE",155,31,140,30,C.off)
    local applyPet=btn(prof,"EQUIP PETS",10,68,140,30,C.on); local applyGear=btn(prof,"EQUIP GEAR",155,68,140,30,C.on)
    loadText=textBlock(prof,"",11,102,280,35,11,C.muted)
    local stopLoad=btn(prof,"STOP LOADOUT",10,139,285,29,C.off)
    connect(saveProf.Activated,function()
        local s=Store.state; if not s or not s.equipped or not s.pets then loadText.Text="Waiting for state"; return end
        V.profiles[profile]={gear=copy(s.equipped),pets=copy(s.pets.equipped or {})}; V.log("Profile","Captured "..profile)
        loadText.Text="Captured "..profile.."; use Settings > Save"
    end)
    connect(applyPet.Activated,function() local d=V.profiles[profile]; local ok,why=beginApply({kind="pet",ids=d and d.pets}); loadText.Text=why end)
    connect(applyGear.Activated,function() local d=V.profiles[profile]; local ok,why=beginApply({kind="gear",ids=d and d.gear}); loadText.Text=why end)
    connect(stopLoad.Activated,function() toggle(hub.modules.loadouts,false); loadText.Text="Stopped" end)
    fold(tp,prof,"Equipment & pet profiles",3,false)
    local res=panel(tp,175,4)
    label(res,"Minimum material reserve",11,4,280,22,12,C.accent,true)
    local ids={}; for _,r in ipairs(Materials.List or {}) do ids[#ids+1]=r.id end
    if #ids==0 then for _,id in ipairs(V.F.OreOrder) do ids[#ids+1]=id end end
    for _,r in ipairs(Alchemy.Recipes) do if not table.find(ids,r.id) then ids[#ids+1]=r.id end end
    if #ids==0 then ids={"stone"} end
    local ore=ids[1]; local reserveInput=input(res,string.format("%.0f",V.reserve(ore)),205,31,90,31)
    cycle(res,ids,ore,10,31,190,31,function(id) ore=id; reserveInput.Text=string.format("%.0f",V.reserve(id)) end)
    local reserveText=textBlock(res,"",11,68,280,54,11,C.muted)
    local reserveSave=btn(res,"SET RESERVE",10,132,285,30,C.on)
    connect(reserveSave.Activated,function()
        if hub.smithPending() or hub.modules.smithnative.enabled or hub.modules.smithnative.busy or hub.modules.brew.busy then reserveText.Text="Stop forge / brew before changing reserve"; return end
        V.reserves[ore]=V.num(reserveInput.Text,0,1e15,0); reserveInput.Text=tostring(V.reserves[ore]); V.log("Reserve",ore.." = "..reserveInput.Text)
    end)
    fold(tp,res,"Resource Manager",4,false)
    local cod=panel(tp,214,5); local codText=textBlock(cod,"Waiting for Codex",11,8,280,199,11,C.muted)
    fold(tp,cod,"Codex progress / next milestone",5,false)
    local siege=panel(tp,212,6); local siegeText=textBlock(siege,"Waiting for Frost Siege",11,8,280,193,11,C.muted)
    fold(tp,siege,"Frost Siege advisor",6,false)
    -- Raid analytics is always passive; toggle automation remains separate.
    local rp=pages.Raids; local analytics=panel(rp,230,5)
    local raidText=textBlock(analytics,"Join a raid to track the session.",11,8,280,212,11,C.muted)
    fold(rp,analytics,"Raid analytics / previous run",5,true)
    -- Settings: event policy, performance, save/recover, diagnostics.
    local st=pages.Settings
    local lang=panel(st,51,0)
    label(lang,"Interface language",11,10,153,30,12,C.text,true)
    local languageButton=btn(lang,V.language=="ru" and "Русский" or "English",171,10,124,30,C.on)
    connect(languageButton.Activated,function()
        V.language=V.language=="ru" and "en" or "ru"
        languageButton.Text=V.language=="ru" and "Русский" or "English"
        hub.locale.refresh()
        V.queueChanged()
    end)
    local pref=panel(st,144,1)
    label(pref,"Event priority",11,5,280,22,12,C.accent,true)
    cycle(pref,{"Boss first","Gifts first"},V.eventPolicy,10,29,285,30,function(v) V.eventPolicy=v end)
    option(pref,"eco","Performance mode",65)
    textBlock(pref,"Does not slow down forge timing, boss taps or raid reactions. Smaller beam and slower GUI refresh.",11,101,280,37,11,C.muted)
    local persistence=panel(st,193,2)
    label(persistence,"Settings & session queues",11,5,280,22,12,C.accent,true)
    local save=btn(persistence,"SAVE",10,31,140,31,C.on)
    local restore=btn(persistence,"ACK REVIEW",155,31,140,31,C.off)
    option(persistence,"resume","Resume saved switches",68)
    local saved=textBlock(persistence,V.saveMessage,11,105,280,80,11,C.muted)
    V.updateSaveLabel=function() saved.Text=V.saveMessage.."\n"..V.queueNotice() end
    connect(save.Activated,function() V.save(true); V.updateSaveLabel() end)
    connect(restore.Activated,function()
        if hub.smithPending() or hub.nativeCraftBusy() or V.brewInFlight or hub.modules.brew.busy then
            saved.Text="Finish or abandon active tracking before review"; return
        end
        if not V.queueHold.forge and not V.queueHold.brew then V.updateSaveLabel(); return end
        -- Explicit review only: player may remove an already fulfilled head in its queue.
        V.queueHold={}; V.queueLegacyLost=false; V.queueChanged()
        saved.Text="Review accepted. Enable desired switches manually."
    end)
    local switches=panel(st,135,3); local switchProfile="Farm"
    label(switches,"Save a set of active switches",11,4,280,22,12,C.accent,true)
    cycle(switches,{"Farm","Forge","Raid","Custom"},switchProfile,10,31,140,30,function(v) switchProfile=v end)
    local captureSwitch=btn(switches,"CAPTURE",155,31,140,30,C.off)
    local applySwitch=btn(switches,"APPLY SWITCH PROFILE",10,67,285,30,C.on)
    local switchMsg=label(switches,"Profiles require manual apply",11,103,280,25,11,C.muted)
    connect(captureSwitch.Activated,function()
        local d={}; for _,id in ipairs(order) do if id~="loadouts" then d[id]=hub.modules[id].enabled end end
        V.switchProfiles[switchProfile]=d; switchMsg.Text="Captured "..switchProfile.."; Save to persist"
    end)
    connect(applySwitch.Activated,function()
        local d=V.switchProfiles[switchProfile]; if type(d)~="table" then switchMsg.Text="Capture a profile first"; return end
        if hub.smithPending() or hub.modules.smith.busy or hub.modules.smithnative.busy or hub.modules.autosell.owns or hub.modules.autosell.busy or hub.modules.loadouts.enabled or hub.modules.brew.busy then switchMsg.Text="Finish active work / restore auto-sell first"; return end
        if d.smith and d.smithnative then switchMsg.Text="Profile contains conflicting smith modes"; return end
        for _,id in ipairs(order) do if id~="loadouts" then toggle(hub.modules[id],false) end end
        for _,id in ipairs(order) do if id~="loadouts" and d[id]==true then toggle(hub.modules[id],true) end end
        switchMsg.Text="Applied "..switchProfile.."; verify active switches"
    end)
    fold(st,switches,"Saved switch profiles",3,false)
    local diag=panel(st,220,4)
    label(diag,"Compatibility & recent errors",11,5,280,22,12,C.accent,true)
    local diagText=textBlock(diag,"",11,32,280,179,11,C.muted)
    fold(st,diag,"Diagnostics",4,false)
    if type(V.savedPotions)=="table" then for _,k in ipairs({"normal","rush","always"}) do if type(V.savedPotions[k])=="table" then for id,on in pairs(V.savedPotions[k]) do if Alchemy.ById[id] then hub.potions[k][id]=on==true end end end end end
    if type(V.savedRecipe)=="number" and Alchemy.Recipes[V.savedRecipe] then hub.selectedRecipe=V.savedRecipe end
    if type(V.savedBatch)=="number" and table.find(Alchemy.Batches,V.savedBatch) then hub.batch=V.savedBatch end
    local lastSlow=0; local refreshCounter=0
    V.refreshUI=function(page)
        local s=Store.state; if not s then return end
        local ss=V.session; local t=os.clock()-ss.started
        if page=="Home" then
            gold.Text=fmt(ss.goldIn); rate.Text=t>5 and fmt(ss.goldIn*3600/t) or "--"
            crafts.Text=tostring(math.max(0,#hub.smithOrders.done-completedAtStart))
            local wins=0; for _,r in ipairs(V.raid.history) do if r.won then wins=wins+1 end end
            raids.Text=wins.." / "..#V.raid.history
            local lines={}; for _,id in ipairs({"mine","wintermine","smithnative","smith","boss","smartbrew"}) do local m=hub.modules[id]; if m.enabled then lines[#lines+1]=m.title..": "..m.status end; if #lines>=3 then break end end
            states.Text=#lines>0 and table.concat(lines,"\n") or "All modules idle. Select a tab to begin."
            local history=V.history; local start=math.max(1,#history-15); local mn,mx=math.huge,-math.huge
            for i=start,#history do mn=math.min(mn,history[i].g); mx=math.max(mx,history[i].g) end
            for i,b in ipairs(bars) do local p=history[start+i-1]; b.Visible=p~=nil; if p then b.Size=UDim2.fromOffset(12,math.max(2,8+38*(p.g-mn)/math.max(1,mx-mn))) end end
            chartNote.Text="Balance "..fmt(s.gold or 0).." | observed spend "..fmt(ss.goldOut)
        elseif page=="Forge" then
            local f=V.forgeStats or {starts=0,visible=0,mythic=0,ore=0}
            fStats.Text="Batch starts: "..f.starts.." | Visible results: "..f.visible.."\nMythic seen: "..f.mythic.." | Confirmed min ore: "..fmt(f.ore).."\nNative skipped results are not counted."
        elseif page=="Alchemy" then
            local r=Alchemy.ById[rid]; local value=0; for _,n in ipairs(r.needs) do value=value+(Materials.ById[n[1]] and Materials.ById[n[1]].value or Items.ById[n[1]] and Items.ById[n[1]].value or 0)*n[2] end
            stock.Text="Stock+queued: "..fmt(V.alchemyStock(s,rid)).." | Ore value/ea "..fmt(value)
        elseif page=="Raids" then
            local a=V.raid.active or V.raid.history[#V.raid.history]
            local ok,h=pcall(Formula.heroStats,s); local theory=ok and ("\nBuild DPS (theory): "..fmt(V.dps(h)).." | Power "..fmt(h.power)) or ""
            if not a then raidText.Text="Join a raid to track it."..theory else
                local elapsed=a.time or os.clock()-a.start; local floor={}; for i,v in ipairs(a.floors) do floor[#floor+1]="F"..i..": "..duration(v) end
                raidText.Text=(a.time and (a.won and "CLEARED" or "FAILED") or "LIVE").." | Floor "..a.floor.." | "..duration(elapsed).."\nHit DPS: "..fmt(a.damage/math.max(1,elapsed)).." | Damage: "..fmt(a.damage).."\nDamage received: "..fmt(a.taken).."\nDodges: "..a.dodge.." / "..a.slams.." | Revives: "..a.revives.."\n"..table.concat(floor,"  ")..theory.."\nTeam combo excluded from personal DPS."
            end
        elseif page=="Tools" and os.clock()-lastSlow>1 then
            local conflict=V.saleConflict(s); reserveText.Text="Owned: "..fmt((s.materials or {})[ore] or 0).." | Free: "..fmt(V.available(s,ore,false)).."\n"..(conflict and ("Auto-sell conflict: "..conflict..". Set KEEP.") or "Hub spending respects reserve. For reserved ores, select classic smith.")
            if hub.modules.loadouts.enabled then loadText.Text=hub.modules.loadouts.status end
            if cod.Visible then local ok,a=pcall(V.codexAdvice,s); codText.Text=ok and a or "Codex unavailable" end
            if siege.Visible then local ok,a=pcall(V.siegeAdvice,s); siegeText.Text=ok and a or "Siege data unavailable" end
            lastSlow=os.clock()
        elseif page=="Settings" and os.clock()-lastSlow>1 then
            local ok=type(Formula.heroStats)=="function" and type(V.F.evaluate)=="function" and type(V.Pet.bonus)=="function" and type(Formula.shaftRate)=="function" and type(Winter.F.mining)=="function" and type(ArtIds.winter_present)=="string" and type(ArtIds.dig_lode)=="string"
            local list={"Client modules: "..(ok and "available" or "MISSING API"),"State: "..(s.tutorialDone and "ready" or "tutorial / loading"),"Disk: "..(type(writefile)=="function" and "available" or "session only"),"Raid/Siege packet monitor: "..(find(find(RSStorage,"Remotes"),"Delve") and "present" or "missing")}
            for i=math.max(1,#V.logs-4),#V.logs do list[#list+1]=V.logs[i] end
            diagText.Text=table.concat(list,"\n"); lastSlow=os.clock()
        end
    end
end


switch("Home")
do
    local V=hub.v3
    if V.resume and type(V.savedSwitches)=="table" then
        local count=0
        for _,id in ipairs(order) do
            -- Queues are already restored. Only interrupted jobs require review.
            if V.mineRecovery and V.mineRecovery[id] then status(hub.modules[id],"Interrupted roster change; review before enabling")
            elseif id~="loadouts" and V.savedSwitches[id]==true then
                toggle(hub.modules[id],true)
                if hub.modules[id].enabled then count=count+1 end
            end
        end
        V.saveMessage="Restored "..count.." switches and saved queues"
    end
    V.readyToSave=true
    V.queueChanged()
    if V.updateSaveLabel then V.updateSaveLabel() end
end
connect(allOff.Activated,function() for _,m in pairs(hub.modules) do toggle(m,false) end end)
local collapsed=false
local function fitHub()
    local cam=workspace.CurrentCamera
    if not cam then return end
    local v=cam.ViewportSize
    local bounds=gui.AbsoluteSize
    local w,h=bounds.X,bounds.Y
    if w<1 or h<1 then w,h=v.X,v.Y end
    local panelHeight=collapsed and 60 or 510
    local factor=math.max(0.05,math.min(1,(w-12)/330,(h-12)/panelHeight))
    scale.Scale=factor
    local x=main.Position.X.Offset; local y=main.Position.Y.Offset
    local cx=math.clamp(x,0,math.max(0,w-330*factor))
    local cy=math.clamp(y,0,math.max(0,h-panelHeight*factor))
    if cx~=x or cy~=y then main.Position=UDim2.fromOffset(cx,cy) end
    layoutLabel.Text="v3.10  /  "..hub.layout.mode.."  /  "..math.floor(v.X).."x"..math.floor(v.Y)
end
connect(collapse.Activated,function()
    collapsed=not collapsed; body.Visible=not collapsed
    main.Size=UDim2.fromOffset(330,collapsed and 60 or 510); collapse.Text=collapsed and "+" or "-"
    fitHub()
end)
local dragging,start,pos,dragInput=false,nil,nil,nil
connect(header.InputBegan,function(i)
    if i.UserInputType==Enum.UserInputType.Touch or i.UserInputType==Enum.UserInputType.MouseButton1 then
        dragging=true; start=i.Position; pos=Vector2.new(main.Position.X.Offset,main.Position.Y.Offset)
        dragInput=i.UserInputType==Enum.UserInputType.Touch and i or nil
    end
end)
connect(UIS.InputChanged,function(i)
    if not dragging or not (i==dragInput or (not dragInput and i.UserInputType==Enum.UserInputType.MouseMovement)) then return end
    local d=i.Position-start; local cam=workspace.CurrentCamera
    if cam then
        local v=gui.AbsoluteSize
        if v.X<1 or v.Y<1 then v=cam.ViewportSize end
        main.Position=UDim2.fromOffset(math.clamp(pos.X+d.X,0,math.max(0,v.X-330*scale.Scale)),math.clamp(pos.Y+d.Y,0,math.max(0,v.Y-(collapsed and 60 or 510)*scale.Scale)))
    end
end)
connect(UIS.InputEnded,function(i)
    if i==dragInput or i.UserInputType==Enum.UserInputType.MouseButton1 then dragging=false end
end)
function hub.Stop()
    if not hub.alive then return end
    for _,id in ipairs({"mine","wintermine"}) do
        local m=hub.modules[id]
        if m.batchPending and (m.enabled or m.busy) then warn("[Pixel Hub] Roster change active; finish or turn off optimizer before closing"); return false end
    end
    if not hub.v3.closing then
        hub.v3.save(true); hub.v3.closing=true
    end
    local a=hub.modules.autosell
    if a.owns or a.busy then
        toggle(a,false)
        warn("[Pixel Hub] Restoring native auto-sell. Close again after status Off.")
        return false
    end
    if hub.modules.smithnative.busy or hub.nativeCraftBusy() then
        toggle(hub.modules.smithnative,false); hub.nativeStop()
        warn("[Pixel Hub] Stopping native AUTO. Close again after current craft ends.")
        return false
    end
    hub.alive=false
    for _,m in pairs(hub.modules) do toggle(m,false) end
    for _,c in ipairs(hub.connections) do c:Disconnect() end
    gui:Destroy()
    if env.PixelHub==hub then env.PixelHub=nil end
end
connect(close.Activated,hub.Stop)
local function run(m,dt)
    if not hub.alive or (not m.enabled and not m.cleanup and not (m.id=="forge" and hub.smithControlsForge())) or m.busy then return end
    if hub.v3.blockedQueue(m.id) then status(m,"Interrupted order: review queues in Settings"); return end
    m.maintenanceOnly=false
    local maintain=m.id=="potions" and hub.hasMaintainedPotion()
    if hub.v3.siegeActive and hub.v3.siegeActive() and m.id~="ads" and m.id~="lode" and not m.cleanup and not m.batchPending then
        if maintain then m.maintenanceOnly=true else status(m,"Paused for Frost Siege"); return end
    end
    if (raidRoot() or (hub.raidReplayPending and hub.raidReplayPending())) and m.id:sub(1,4)~="raid" and m.id~="ads" and m.id~="lode" and not m.cleanup and not m.batchPending then
        if maintain then m.maintenanceOnly=true else status(m,"Paused for raid"); return end
    end
    if m.id~="forge" and m.id~="smith" and m.id~="smithnative" and m.id~="race" and m.id~="ads" and m.id~="lode" and not m.cleanup and not m.batchPending and (inForge() or inRace() or hub.nativeCraftBusy()) then
        if maintain then m.maintenanceOnly=true else status(m,"Paused for minigame"); return end
    end
    m.busy=true
    local ok,err=pcall(m.step,m,dt)
    m.busy=false
    if not ok then
        m.enabled=false
        if m.id=="smithnative" then hub.nativeStop() end
        if m.batchPending then m.batchPending=nil; if hub.mineTransaction==m then hub.mineTransaction=nil end; Econ.markBatch(m,true) end
        hub.v3.log(m.id,err); m.status="Error: "..tostring(err); warn("[Pixel Hub] "..m.id..": "..tostring(err))
    end
end
local forgeQueued=false
connect(RS.RenderStepped,function(dt)
    if (not forge.enabled and not hub.smithControlsForge()) or forgeQueued then return end
    forgeQueued=true; local generation=forge.generation
    task.defer(function()
        forgeQueued=false
        if forge.generation==generation then run(forge,dt) end
    end)
end)
local guiNext,navNext,navBusy=0,0,false
hub.refreshLayout(os.clock()); fitHub()
connect(RS.Heartbeat,function(dt)
    local now=os.clock()
    hub.refreshLayout(now)
    -- Schedule the separate overlay before expensive planning and UI tasks.
    do
        local m=hub.modules.lode
        if m.enabled and not m.busy and now>=m.next then
            m.next=now+m.interval
            local generation=m.generation
            task.spawn(function() if m.generation==generation then run(m,dt) end end)
        end
    end
    sampleCash(Store.state)
    hub.v3.stats(Store.state)
    if Store.state and Store.state.boost then
        local t,b,active=boostState(Store.state); syncCycle(t,b,active)
    end
    for _,id in ipairs(order) do
        local m=hub.modules[id]
        if id~="forge" and id~="lode" and (m.enabled or m.cleanup) and not m.busy and now>=m.next then
            m.next=now+m.interval
            local generation=m.generation
            task.spawn(function() if m.generation==generation then run(m,dt) end end)
        end
    end
    if now>=navNext and not navBusy then
        navNext=now+0.6; navBusy=true
        task.spawn(function()
            local ok,err=pcall(navigation); navBusy=false
            if not ok then warn("[Pixel Hub] Navigation: "..tostring(err)); navNext=os.clock()+4 end
        end)
    end
    if hub.v3.readyToSave and not hub.v3.closing and now>=(hub.v3.nextSaveCheck or 0) then
        hub.v3.nextSaveCheck=now+1
        task.defer(function()
            if not hub.alive or hub.v3.closing then return end
            local ok,err=pcall(hub.v3.save,false)
            if not ok then hub.v3.log("AutoSave",err) end
            if hub.v3.updateSaveLabel and selected=="Settings" then hub.v3.updateSaveLabel() end
        end)
    end
    if now>=guiNext then
        guiNext=now+(hub.v3.eco and .6 or .25)
        local n=0
        for _,id in ipairs(order) do
            local m,r=hub.modules[id],rows[id]
            if m.enabled then n=n+1 end
            if r and r.page==selected and not collapsed then
            r.sw.Text=m.enabled and "ON" or "OFF"; r.sw.BackgroundColor3=m.enabled and C.on or C.off
            r.st.Text=m.status; r.count.Text=tostring(m.count)
            if r.detail then r.detail.Text=m.detail or "" end
            if r.tracking then
                local t=r.tracking
                local p=m.enabled and m.planInfo or nil
                local currency=id=="wintermine" and " snow" or " gold"
                local function amount(v) return v and fmt(v)..currency or "--" end
                t.goal.Text=p and p.target or (m.enabled and "Analyzing available upgrades" or "Optimizer off")
                t.balance.Text="Balance: "..amount(p and p.money)
                t.price.Text="Required: "..amount(p and p.need)
                t.missing.Text="Missing: "..amount(p and p.missing)
                t.fill.Size=UDim2.fromScale(p and p.need and (p.need<=0 and 1 or math.clamp(p.money/p.need,0,1)) or 0,1)
                t.income.Text="Cash flow: "..(p and (p.measured and (amount(p.real).."/s (45s avg)") or "insufficient samples") or "--")
                t.eta.Text="Time to buy: "..(p and duration(p.wait) or "--")
                t.gain.Text="Expected gain: "..(p and p.gain and ("+"..amount(p.gain).."/s") or "--")
                t.roi.Text="Payback: "..(p and p.payback and (duration(p.payback)..(p.conversion==0 and " (model only)" or " (est.)")) or "--")
                local model=p and p.model
                t.potential.Text="Sale model: "..(model and (amount(model.current).."/s") or "--")
                t.forecast.Text="Projected cash: "..(p and p.forecast and (amount(p.forecast).."/s") or "--")
                t.transport.Text="Transport: "..(model and (fmt(model.total).." / "..fmt(model.transport).." ore/s") or "--")
                t.reason.Text=p and p.package and ("Batch budget: "..amount(p.package.gross).." | Est. refund: "..amount(p.package.refund).." | Net: "..amount(p.package.net)) or p and p.bridge and ("Accelerates saving: "..p.bridge.." / "..duration(p.bridgeTime)) or model and (model.mode..(model.stored>=model.cap and " / Storage full" or model.total>model.transport and " / Cart limited" or "")) or ""
                t.projected.Text=p and p.pathCount and (p.pathCount.." steps / "..duration(p.horizon).." | end rate "..fmt(p.projected).."/s | net +"..fmt(p.netHorizon)) or "Lookahead: baseline / measuring"
                if p and p.projections then t.projected.Text=hub.locale.raw(t.projected).."\n5/15/60m: "..fmt(p.projections[300]).." / "..fmt(p.projections[900]).." / "..fmt(p.projections[3600]).." per s" end
            end
            end
        end
        summary.Text=n.." / "..#order.." active"
        if selected=="Alchemy" and not collapsed then
        choose.Text=recipeName(Alchemy.Recipes[hub.selectedRecipe].id)..(dropdownOpen and "  ^" or "  v")
        for k,b in pairs(batchBtns) do b.BackgroundColor3=k==hub.batch and C.on or C.off end
        for _,r in ipairs(potionRows) do
            local on=hub.potions[r.k][r.id]
            r.b.Text=on and "ON" or "OFF"; r.b.BackgroundColor3=on and C.on or C.off
            if r.timer then
                local s=Store.state
                local left=s and math.max(0,(tonumber(s.buffs and s.buffs[r.id]) or 0)-Store.now()) or 0
                local count=s and (s.materials and s.materials[r.id] or 0) or 0
                r.timer.Text=string.format("%d:%02d | x%d",math.floor(left/60),math.floor(left%60),count)
            end
        end
        redrawQueue()
        end
        if selected=="Forge" and not collapsed then hub.drawSmith() end
        if hub.v3.refreshUI and not collapsed then local ok,err=pcall(hub.v3.refreshUI,selected); if not ok then hub.v3.log("UI",err) end end
        if selected=="Alchemy" and not collapsed then
        local s=Store.state; local brew=s and s.alchemy and s.alchemy.brew
        if brew then
            local remaining=math.max(0,brew.done-Store.now()); local recipe=Alchemy.ById[brew.id]
            brewTitle.Text=recipeName(brew.id).." x"..tostring(brew.n)
            brewTime.Text=remaining>0 and ("Ready in "..math.ceil(remaining).." s") or "Ready to collect"
            fill.Size=UDim2.fromScale(recipe and math.clamp(1-remaining/(recipe.secs*brew.n),0,1) or 0,1)
        else brewTitle.Text="Cauldron: empty"; brewTime.Text="Hub queue: "..#hub.queue; fill.Size=UDim2.fromScale(0,1) end
        if brew then brewTime.Text=hub.locale.raw(brewTime).." | Q:"..#(s.alchemy.queue or {}) end
        end
        fitHub()
    end
end)
print("[Pixel Hub v3.10] Ready. Adaptive Tall / Wide / Phone; saved switches restored if enabled.")

end
buildHubUI()
