using System.Net;
using System.Security.Authentication;
using MoonSharp.Interpreter;
using NativeCoop;
using RemotePlay;

if (args is ["--trial-check"])
{
    TrialReportTests.Run((ok,name)=>{ if (!ok) throw new Exception(name); Console.WriteLine("PASS "+name); });
    return;
}

if (args is ["--room-lobby"])
{
    await CampaignTests.RoomLobbies((ok,message)=>{
        if (!ok) throw new Exception(message);
        Console.WriteLine("PASS "+message);
    });
    return;
}

if (args is ["--party-jump"])
{
    try
    {
        JumpGroupTests.Run((ok,name)=>{
            if (!ok) throw new InvalidOperationException(name);
            Console.WriteLine("PASS "+name);
        });
    }
    catch (ScriptRuntimeException e)
    {
        Console.Error.WriteLine(e.DecoratedMessage);
        Environment.ExitCode=1;
    }
    return;
}

if (args is ["--dual-live" or "--dual-solo",var rootDirectory,var privateSource,.. var profile])
{
    try { await DualLive.Run(rootDirectory,privateSource,NetworkSimulation.Parse(profile),args[0]=="--dual-solo"); }
    catch (OperationCanceledException) when (File.Exists(Path.Combine(rootDirectory,"stop"))) { }
    catch (Exception ex)
    {
        Console.Error.WriteLine($"Dual game test failed. {ex.Message}");
        Environment.ExitCode=1;
    }
    return;
}

if (args is ["--paired-lobby" or "--paired-guest", ..])
{
    try { await PairedLobby.Run(args[0] == "--paired-lobby", args[1..]); }
    catch (Exception e)
    {
        Console.Error.WriteLine($"Paired test failed ({args[0]}). {e.Message}");
        Environment.ExitCode = 1;
    }
    return;
}

if (args is ["--trace-fixture", var traceFile])
{
    File.WriteAllText(traceFile, TraceTests.Capture(Path.ChangeExtension(traceFile, ".session.e33trace")));
    return;
}

if (args is ["--shadow-demo"])
{
    ShadowTests.Demo();
    return;
}

if (args is ["--shadow-atlas", var shadowFile])
{
    ShadowTests.ReplayAtlas(shadowFile);
    return;
}

if (args is ["--lean-decisions", var filename])
{
    LeanDecisions.Compare(filename);
    return;
}

int count = 0;
void Check(bool value, string name)
{
    if (!value) throw new Exception($"Failed: {name}");
    Console.WriteLine($"ok  {++count,2}  {name}");
}
void Bad(Action fn, string name)
{
    try { fn(); }
    catch (Exception ex) when (ex is InvalidDataException or FormatException or ArgumentException)
    { Check(true, name); return; }
    throw new Exception("Unexpected success: " + name);
}
static State World(int x) => State.Parse($"Lumiere W Verso_C {x} 0 0 0 45 0 0 46");
var screen=new DualWindows.Bounds { Left=-63, Top=40, Right=1856, Bottom=1080 };
var leftWindow=DualWindows.Half(screen,true);
var rightWindow=DualWindows.Half(screen,false);
Check(leftWindow.Left==screen.Left && leftWindow.Top==screen.Top && leftWindow.Width==959 &&
      leftWindow.Right==rightWindow.Left && rightWindow.Right==screen.Right && rightWindow.Height==1040,
      "dual windows tile an odd-width work area without gaps or overlap");
var padFlags=DualWindows.Options(leftWindow,true);
var keyboardFlags=DualWindows.Options(rightWindow,false);
var large=new DualWindows.Bounds { Right=3840, Bottom=2160 };
var smallLeft=DualWindows.Compact(DualWindows.Half(large,true),true);
var smallRight=DualWindows.Compact(DualWindows.Half(large,false),false);
Check(smallLeft is { Width:1280, Height:720, Left:640, Top:720 } &&
    smallRight is { Width:1280, Height:720, Right:3200, Top:720 } && smallLeft.Right==smallRight.Left,
    "compact test requests two adjacent 720p windows centered on a 4K desktop");
Check(DualWindows.Inside(DualWindows.Compact(leftWindow,true),leftWindow) &&
    DualWindows.Inside(DualWindows.Compact(rightWindow,false),rightWindow),
    "compact test respects smaller work areas and negative monitor origins");
Check(DualWindows.NeedsRepair(large,smallRight,false) && !DualWindows.NeedsRepair(large,smallRight,true) &&
    !DualWindows.NeedsRepair(smallLeft,smallLeft,false) && DualWindows.NeedsRepair(smallLeft,smallRight,false),
    "repair fullscreen loads and wrong screen halves without disturbing minimized or correctly placed windows");
Check(padFlags.Contains("-WinX=-63 -WinY=40") && !padFlags.Contains("-NoGamepad") &&
      padFlags.Contains("Slate.RequireFocusForGamepadInput=0") && keyboardFlags.Contains("-NoGamepad") &&
      keyboardFlags.Contains("-ResX=960 -ResY=1040 -WinX=896 -WinY=40") && !keyboardFlags.Contains("Slate.") &&
      keyboardFlags.Contains("-DefaultViewportMouseCaptureMode=NoCapture"),
      "only the keyboard window disables gamepads");
Bad(()=>DualWindows.Half(default,true),"reject invalid work area before launching games");
var navigation=new DualWindows.Navigation();
Check(navigation.Step(4,3)=="" && navigation.Step(0,3)=="" && navigation.Step(2,3)=="1 2 focus" &&
      navigation.Step(2,3)=="" && navigation.Step(0,3)=="" && navigation.Step(4,3)=="2 2 select",
      "keyboard test ignores held keys and accepts one selection per press");
Check(DualWindows.Inside(rightWindow,rightWindow) && !DualWindows.Inside(screen,rightWindow) &&
      !DualWindows.Inside(leftWindow,rightWindow),"only release confinement inside the keyboard window");
foreach (bool probe in new[]{true,false})
{
    var vm=new Script();
    var wrapper=File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"DualMenu.lua"));
    vm.Globals["TEST_MENU"]=probe;
    vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"BridgeFixture.lua")));
    vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"MenuFixture.lua")));
    vm.Globals["menu"]=vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge","menu.lua")));
    vm.DoString("""
        function LoopAsync() end
        local find=StaticFindObject
        function StaticFindObject(...)
            local lib=find(...)
            function lib:SetInputMode_GameAndUIEx(pc,target,lock,hide,flush)
                pc.unlocked=lock==0 and not hide and not flush
            end
            return lib
        end
        local open=io.open
        io.open=function(path,...)
            if path=="navigate.txt" or path=="keyboard.txt" then
                return {read=function() return command end,
                    write=function(self,...) result=table.concat({...}) end,close=function() end}
            end
            return open(path,...)
        end
        local id=string.rep("a",32)
        lobby="1000 "..id.." 0 guests join Local test\n"
        function exercise()
            menu.read("")
            menu.draw(world,pc,true,20)
            assert(pc.unlocked and pc.bShowMouseCursor)
            command=id.." 1 2 focus\n"
            menu.read("")
            if not TEST_MENU then return not result end
            assert(result=="Focused Check Pads\n")
            menu.draw(world,pc,true,22)
            verifyRow(2,">  Check Pads  <",1)
            verifyRow(1,"Player Names",0.48)
            command=id.." 2 2 select\n"
            assert(menu.read("").note:find("Selected Check Pads") and result=="Selected Check Pads\n")
            menu.draw(world,pc,true,24)
            verifyRow(2,"[ Check Pads ]  OK",1)
            command=id.." 3 3 focus\n"
            menu.read("")
            menu.draw(world,pc,true,26)
            verifyRow(2,"Check Pads",0.48)
            verifyRow(3,">  Back  <",1)
            menu.draw(world,pc,false,28)
            command=id.." 4 1 focus\n"
            menu.read("")
            return result=="Focused Back\n"
        end
        """);
    vm.DoString(wrapper+"\nsetupKeyboard({role='join',folder='',id=string.rep('a',32)})");
    Check(vm.DoString("return exercise()").Boolean,probe ?
        "dual menu accepts guest keyboard selections and leaves the mouse free" :
        "dual campaign requests a free cursor and leaves gameplay keys to the game");
}
var fight = State.Parse("Arena B 4 choose:Lune_C.2:-:0 Goblu_C.0:530.5:0:0:4.25 Lune_C.2:120:4.5:1:50");
var drift = State.Parse("Arena B 4 choose:Lune_C.2:-:0 Goblu_C.0:501:0:0:3.75 Lune_C.2:90:3:1:50");
var other = State.Parse("Arena B 4 act:Goblu_C.0:Smash:1 Goblu_C.0:501:0:1:4 Lune_C.2:90:3:0:50");
Check(World(0).Matches(World(100)), "small position drift allowed");
Check(!World(0).Matches(World(2501)), "large displacement stops sync");
Check(!World(0).Matches(State.Parse("Other W Verso_C 0 0 0 0 45 0 0 46")), "map mismatch");
Check(!World(0).Matches(fight), "different phases");
Check(fight.Matches(drift) && !fight.Matches(other), "match actor IDs and turn, reconcile HP and AP");
Check(!fight.Matches(State.Parse("Arena B 4 choose:Lune_C.2:-:0 Goblu_C.0:0:0:0:4 Lune_C.2:90:3:1:50")), "KO mismatch");
Check(!fight.Matches(State.Parse(fight.Text.Replace("B 4", "B 6"))), "turn count mismatch");
Bad(() => State.Parse("Arena B 4 act:Goblu_C.0:Smash:1 Goblu_C.0:1:2:0:0 Goblu_C.0:2:1:0:0"), "duplicate slot");
Bad(() => State.Parse("World W Pawn NaN 1 2 3 4 5 6 7"), "invalid coordinates");
Bad(() => State.Parse("Arena B 1 act:None:Test:0 None:-1:4:1:0"), "invalid HP");
Bad(() => State.Parse("Arena B 1 act:None:Test:0 None:1:4:1:NaN"), "invalid initiative");
Bad(() => State.Parse("Arena B 1 act:Invalid:Test:0 bad;input:1:4:0:0"), "unsupported ID");
Bad(() => Invite.Parse("e33-v2/8.8.8.8:3334/" + new string('a', 64) + "/" + new string('b', 64)), "public endpoint denied");
Bad(() => new Server(new(IPAddress.Any, 3334)), "wildcard listener denied");
var predictor = new Prediction();
predictor.Ahead(World(0), 100, 100);
Check(predictor.Ahead(World(50), 150, 100).Position![0] == 100, "predict half an RTT");
Check(predictor.Ahead(World(100), 200, 400).Position![0] == 175, "bound prediction");
Check(predictor.Ahead(World(500), 250, 40).Position![0] == 500, "do not extrapolate teleports");
var p1 = new PadState(0x1000, 1, 2, 13, -30, short.MinValue, short.MaxValue);
var p2 = new PadState(0x0010, 60, 20, -120, 50, 1, -1);
var menu = State.Parse("Lumiere M pause");
var loading = State.Parse("Lumiere@1 M loading");
var firstLoad = State.Parse(World(20).Text.Replace("Lumiere", "Lumiere@1"));
var secondLoad = State.Parse(World(20).Text.Replace("Lumiere", "Lumiere@2"));
Check(!menu.Matches(menu) && !menu.Matches(World(20)) && !loading.Matches(loading),
    "paused and loading frames never relay controls, even with both menus open");
Check(!firstLoad.Matches(secondLoad) && firstLoad.Difference(secondLoad).Contains("different loads"),
    "a second load at the same location is distinct from the first");
Bad(() => State.Parse("Lumiere@0 M pause"), "reject zero load number");
Bad(() => State.Parse("Lumiere@1@2 M loading"), "reject multiple load numbers");
Bad(() => State.Parse("Lumiere M select"), "reject remote menu commands");
var loadingGame = new Fake(firstLoad, default);
var loadLog = new List<string>();
var loadSession = new Session(false, loadingGame, loadLog.Add);
loadSession.Step(2000, new(100, 1960, p1, firstLoad));
loadSession.Step(2050, new(150, 2010, p1, menu));
Check(loadingGame.Output == default && loadingGame.Update == null && loadLog.Last().Contains("other game paused"),
    "host pause immediately releases the guest virtual pad and stops corrections");
loadSession.Step(2100, new(200, 2060, p1, secondLoad));
Check(loadingGame.Output == default && loadingGame.Update == null && loadLog.Last().Contains("different loads"),
    "missed transient menu does not allow a correction into the previous load");
loadingGame.Scene = secondLoad;
loadSession.Step(2150, new(250, 2110, p1, secondLoad));
Check(loadingGame.Output == p1 && loadingGame.Update == secondLoad, "live play resumes after both PCs catch up");
var choosing=State.Parse("Lumiere@1 B 1 choose:Verso_C:-:0 !H:1:12:p:a:0:-:-:-:-:t1:- Verso_C:12:3:1:1000");
var enteringGame=new Fake(firstLoad,default);
LinkStatus? entry=null;
var enteringSession=new Session(false,enteringGame,_=>{},s=>entry=s);
enteringSession.Step(1000,new(100,970,p1,choosing));
Check(entry?.Phase=="enter" && Lobby.ConnectionNote(entry).Contains("Enter the same encounter") &&
    enteringGame.Output==default && enteringGame.Update==null,
    "the world player gets the encounter prompt with input and corrections paused");
var awaitingGame=new Fake(choosing,default);
var awaitingSession=new Session(true,awaitingGame,_=>{},s=>entry=s);
awaitingSession.Step(1000,new(100,970,p1,firstLoad));
Check(entry?.Phase=="entering" && awaitingGame.Output==default,
    "the player already choosing an attack waits for the other game");
enteringGame.Scene=State.Parse(firstLoad.Text+" !1:1:-");
enteringSession.Step(1050,new(150,1020,p1,choosing));
Check(entry?.Phase=="finishing","the first player back in the world never gets a second entry prompt");
enteringGame.Scene=secondLoad;
enteringSession.Step(1100,new(200,1070,p1,choosing));
Check(entry?.Phase=="mismatch","different loads cannot trigger battle entry instructions");
var travel = new MovementTiming();
travel.Record(4960, new(90000, 4870, default, World(0)));
travel.Record(5190, new(90050, 4880, default, World(25)));
Check(!travel.Fresh(5190, 90050) && travel.BaselineRtt == 90,
    "queue estimate tolerates different clock origins across a bucket boundary");
travel.Record(5190, new(90230, 4880, default, World(100)));
Check(travel.Fresh(5190, 90230) && !travel.Fresh(5291, 90230),
    "a fresh packet in the same burst recovers and expires without another packet");
travel.Record(16000, new(100730, 15700, default, World(250)));
Check(travel.Fresh(16000, 100730) && travel.BaselineRtt == 300,
    "a lasting change in path delay ages out of the baseline");

var walker = new Fake(World(0), default);
var walking = new Session(false, walker, _ => {});
walking.Step(1000, new(100, 910, p1, World(0)));
walking.Step(1200, new(150, 920, p1, World(50)));
Check(walker.Update == null && walker.Output == p1, "queued positions cannot rewind exploration");
walking.Step(1200, new(300, 920, p1, World(200)));
Check(walker.Update?.Position![0] == 245, "fresh movement resumes with stable prediction despite a late acknowledgment");
walking.Step(1301);
Check(walker.Update == null, "do not keep writing an old world position between packets");
walking.Step(1451);
Check(walker.Update == null && walker.Output == default, "exploration still releases held input after silence");
walking.Step(1500, new(600, 990, p1, World(350)));
Check(walker.Update == null && walker.Output == default, "late echoes still suspend exploration");
walker.Scene = fight;
walking.Step(1550, new(610, 1160, p1, drift));
Check(walker.Update == drift, "world delay filter does not change battle reconciliation");
var secondHit = State.Parse(other.Text.Replace("Smash:1", "Smash:2"));
var differentSkill = State.Parse(other.Text.Replace("Smash", "Slam"));
var noOwner = State.Parse(other.Text.Replace("act:Goblu_C.0:Smash:1", "wait:-:-:0"));
Check(!other.Matches(secondHit) && other.Difference(secondHit).Contains("hit"), "separate hits within a single turn");
Check(!other.Matches(differentSkill) && other.Difference(differentSkill).Contains("skills"), "different skills cannot reconcile");
Check(!noOwner.Matches(noOwner), "no input or correction between turns");
Bad(() => State.Parse(other.Text.Replace("act:Goblu_C.0:", "act:Missing:")), "owner must be in the roster");
Bad(() => State.Parse(other.Text.Replace("act:", "choose:")), "choosing a skill has no hit number");
Bad(() => Invite.Parse("e33-v1/127.0.0.1:3334/" + new string('a', 64) + "/" + new string('b', 64)), "incompatible session format");

var timing = new CombatInput();
var tap = new PadState(0x0200, 0, 0, 0, 0, 0, 0);
timing.Sample(100, other, other, default);
Check(timing.Sample(110, other, secondHit, tap) == default, "one-hit lead buffers a defensive tap");
Check(timing.Sample(115, other, secondHit, default) == default, "press and release wait for the local hit");
Check(timing.Sample(180, secondHit, secondHit, default) == tap, "matched hit delivers the deferred tap");
Check(timing.Sample(203, secondHit, secondHit, default) == tap &&
    timing.Sample(204, secondHit, secondHit, default) == default, "tap remains visible for 24 ms then clears");
Check(timing.Sample(212, secondHit, secondHit, default) == default, "no duplicate tap on repeated state");
timing.Sample(300, other, other, default);
timing.Sample(310, other, secondHit, tap);
timing.Sample(320, other, secondHit, default);
Check(timing.Sample(431, secondHit, secondHit, default) == default, "drop a tap older than 120 ms");
timing.Sample(500, other, other, default);
timing.Sample(510, other, secondHit, p2);
Check(timing.Sample(540, secondHit, secondHit, default) == default, "never defer START or sticks");
timing.Sample(600, other, other, default);
timing.Sample(610, other, secondHit, tap);
timing.Sample(620, other, differentSkill, default);
Check(timing.Sample(630, secondHit, secondHit, default) == default, "discard buffered input on skill change");
Check(timing.Sample(700, other, other, tap) == tap && timing.Sample(701, other, other, default) == tap,
    "preserve a press and release arriving in one network burst");
Check(timing.Sample(702, fight, fight, default) == default, "do not hold defensive buttons into a menu");
Check(timing.Sample(710, World(0), World(0), tap) == tap &&
    timing.Sample(711, World(0), World(0), default) == default, "exploration input is never stretched");

var encoded = new Packet(210, 54, p1, fight).Encode();
var decoded = await Packet.Read(new MemoryStream(encoded), default);
Check(decoded.Pads.First == p1 && decoded.Tick == 210 && decoded.Echo == 54 && decoded.State == fight, "wire round trip");
encoded[19] = 0x04;
Bad(() => Packet.Read(new MemoryStream(encoded), default).GetAwaiter().GetResult(), "reserved gamepad bits rejected");
encoded[1] = 0xff;
Bad(() => Packet.Read(new MemoryStream(encoded), default).GetAwaiter().GetResult(), "oversized packet rejected before allocation");

var fake = new Fake(drift, p2);
var guest = new Session(false, fake, _ => {});
guest.Step(1000, new(1, 950, p1, fight));
Check(fake.Output == p1 && fake.Update == fight, "guest receives host state and pad");
guest.Step(1251);
Check(fake.Output == default && fake.Update == null, "stale input released after 250 ms");
guest.Step(1300, new(2, 950, p1, other));
Check(fake.Output == default && fake.Update == null, "turn mismatch neutralizes pad and state");
Bad(() => guest.Step(1310, new(2, 960, p1, fight)), "duplicate packet rejected");
guest.Step(1510, new(3, 980, p1, fight));
Check(fake.Output == default, "old queued input rejected by RTT limit");
fake.Scene = other;
guest.Step(1600, new(4, 1570, default, other));
guest.Step(1610, new(5, 1580, tap, secondHit));
Check(fake.Update == null && fake.Output == default, "host result is withheld until the guest reaches the hit");
guest.Step(1620, new(6, 1590, default, secondHit));
fake.Scene = secondHit;
guest.Step(1650);
Check(fake.Update == secondHit && fake.Output == tap, "matching hit resumes input and host corrections");
fake.Scene = null;
guest.Step(1660);
fake.Scene = secondHit;
guest.Step(1670);
Check(fake.Output == default, "focus loss discards an active pulse");

var scratch = Path.Combine(AppContext.BaseDirectory, $"test-{Guid.NewGuid():N}");
Directory.CreateDirectory(scratch);
var box = new Bridge(scratch);
void Write(string body) => File.WriteAllText(Path.Combine(scratch, "state.txt"), body);
Write($"9 {fight.Text} 9\n");
Check(box.Read(1000) == null && box.Read(1020) == null, "no stale data on startup");
Write($"10 {fight.Text} 10\n");
Check(box.Read(1050) == fight, "advancing bridge heartbeat");
Check(box.Status(1050).Contains("turn 4") && box.Frame == 10, "observer reports active turn and sample number");
Check(!File.Exists(Path.Combine(scratch, "target.txt")), "reading state produces no corrections");
box.Correct(drift);
Check(File.ReadAllText(Path.Combine(scratch, "target.txt")).EndsWith($" 10 {drift.Text}\n"), "correction tied to local frame");
Write($"11 {drift.Text} 1");
Check(box.Read(1080) == fight && box.Read(1301) == null, "partial write ignored and last state expires");
Write("12 idle 12\n");
Check(box.Read(1310) == null, "standby disarms");
Check(box.Status(2300).StartsWith("Standby") && box.Status(4850).StartsWith("No fresh"), "distinguish idle heartbeat from a stopped bridge");
Write("13 Arena B 4 Broken 13\n");
Check(box.Read(1360) == null && box.Status(1360).StartsWith("Invalid"), "malformed combat state is visible in observer");
Write($"14 {secondHit.Text} 14\n");
Check(box.Read(1410) == secondHit && box.Status(1410).Contains("Smash  hit 2"), "observer recovers on a valid action");
Write("15 idle Lune_C invalid IsTurnActive (nil) 15\n");
Check(box.Read(1460) == null && box.Status(1460).Contains("IsTurnActive"), "armed bridge reports the specific field that stopped capture");
Write("16 idle 16\n");
Check(box.Read(1510) == null && box.Status(1510).StartsWith("Standby"), "disarm clears the last pause reason");
File.Delete(Path.Combine(scratch, "state.txt"));
File.Delete(Path.Combine(scratch, "target.txt"));
var passive = new ComparisonGame(box);
var messages = new List<string>();
var comparison = new Session(false, passive, messages.Add);
Write($"17 {drift.Text} 17\n");
comparison.Step(1550, new(1, 1510, p1, fight));
Check(messages.Last().Contains("differing stat rows 2") && passive.Capture(1550).Item2 == default,
    "read-only session compares combat without sending input");
Write($"18 {World(100).Text} 18\n");
comparison.Step(1600, new(2, 1550, p2, State.Parse(fight.Text.Replace("Arena", "Lumiere"))));
Check(messages.Last().Contains("one PC is in battle"), "read-only session reports a transition mismatch");
comparison.Step(1610, new(3, 1560, p2, World(0)));
Check(messages.Last().Contains("m apart") && !File.Exists(Path.Combine(scratch, "target.txt")),
    "read-only session measures distance without applying any correction");
File.Delete(Path.Combine(scratch, "state.txt"));
Directory.Delete(scratch);

var lua = new Script();
var sync = lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Bridge", "sync.lua")));
lua.Globals["sync"] = sync;
lua.Globals["battle"] = fight.Text;
lua.Globals["other"] = other.Text;
lua.Globals["world"] = World(50).Text;
lua.DoString("""
    local boss={hp=501,ap=0,turn=0,initiative=3.75,stats={}}
    local hero={hp=90,ap=3,turn=1,initiative=50,stats={}}
    local f={map='Arena', mode='B', round=4, action='choose:Lune_C.2:-:0', actors={['Lune_C.2']=hero,['Goblu_C.0']=boss}}
    assert(sync.packet(f)=='Arena B 4 choose:Lune_C.2:-:0 Goblu_C.0:501.000000:0.000000:0:3.750000 Lune_C.2:90.000000:3.000000:1:50.000000')
    assert(not sync.correct(f,other))
    assert(not sync.correct(f,'Arena B 4 act:Lune_C.2:Ice:2 Goblu_C.0:530:0:0:4 Lune_C.2:100:4:1:50'))
    assert(not sync.correct(f,'Arena B 4 choose:Lune_C.2:-:0 Goblu_C.0:530:0:0:4 Lune_C.2:0:4:1:50'))
    assert(not sync.correct(f,'Arena B 4 choose:Lune_C.2:-:0 Goblu_C.0:530:0:0:4'))
    assert(not boss.stats.CurrentHP)
    assert(sync.correct(f,battle))
    assert(boss.stats.CurrentHP==530.5 and hero.stats.CurrentHP==120 and hero.stats.CurrentAP==4.5)
    assert(boss.stats.CurrentInitiative==4.25)
    local dummy={hp=0,ap=0,turn=0,initiative=0,stats={}}
    f.actors['Dummy_C.-1.None']=dummy
    assert(sync.correct(f,battle..' Dummy_C.-1.None:0:1:0:99'))
    assert(next(dummy.stats)==nil)
    assert(not sync.correct(f,battle))
    local actor,pc={},{}
    function actor:K2_SetActorLocationAndRotation(pos, rot) self.pos=pos self.rot=rot end
    function pc:SetControlRotation(aim) self.aim=aim end
    local w={map='Lumiere',mode='W',pawn='Verso_C',pos={X=0,Y=0,Z=0},rot={Pitch=0,Yaw=0,Roll=0},
        aim={Pitch=0,Yaw=0},actor=actor,pc=pc}
    assert(not sync.correct(w,'Lumiere W Verso_C 2501 0 0 0 45 0 0 46'))
    assert(not actor.pos)
    assert(sync.correct(w,world))
    assert(actor.pos.X==12.5 and actor.rot.Yaw==12 and pc.aim.Yaw==12)
    local oldPos=actor.pos
    assert(sync.correct(w,'Lumiere W Verso_C 10 0 0 0 0 0 0 0'))
    assert(actor.pos==oldPos)
    assert(sync.correct(w,'Lumiere W Verso_C 300 400 0 0 0 0 0 0'))
    assert(math.abs(actor.pos.X-18)<0.001 and math.abs(actor.pos.Y-24)<0.001)
    w.aim.Yaw=179
    assert(sync.correct(w,'Lumiere W Verso_C 0 0 0 0 0 0 0 -179'))
    assert(math.abs(pc.aim.Yaw-179.7)<0.001)
    w.aim.Yaw=-179
    assert(sync.correct(w,'Lumiere W Verso_C 0 0 0 0 0 0 0 179'))
    assert(math.abs(pc.aim.Yaw+179.7)<0.001)
    -- Resume after a five-metre gap. Feed the actual result back to each tick.
    local destination='Lumiere W Verso_C 300 400 0 0 90 0 0 90'
    local remaining=500
    for tick=1,30 do
        assert(sync.correct(w,destination))
        local dx,dy=actor.pos.X-w.pos.X, actor.pos.Y-w.pos.Y
        assert(math.sqrt(dx*dx+dy*dy)<=30.001)
        local gap=math.sqrt((300-actor.pos.X)^2+(400-actor.pos.Y)^2)
        assert(gap<=remaining and (gap<remaining or remaining<=12))
        w.pos,w.rot,w.aim=actor.pos,actor.rot,pc.aim
        remaining=gap
    end
    assert(remaining<=12 and math.abs(w.aim.Yaw-90)<0.51)
    """);
Check(true, "Lua transform, HP and AP correction with mock actors, atomic validation");
Check(true, "zero-HP dummy participates in roster matching without stat writes");
Check(true, "Lua ignores tiny drift, caps 3D correction and takes the short camera arc across 180 degrees");
Check(true, "a five-metre gap settles within twelve centimetres without overshoot or a large jump");

foreach (var role in new[] { "host", "join" })
{
    var vm = new Script();
    string dir = AppContext.BaseDirectory;
    vm.Globals["role"] = role;
    vm.Globals["menu"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "menu.lua")));
    vm.Globals["campaign"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "campaign.lua")));
    vm.Globals["sync"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "sync.lua")));
    vm.Globals["battle"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "battle.lua")));
    vm.Globals["transitions"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "transitions.lua")));
    vm.Globals["rolls"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "rolls.lua")));
    vm.Globals["combat_trace"] = vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "combat_trace.lua")));
    vm.DoString(File.ReadAllText(Path.Combine(dir, "BridgeFixture.lua")));
    vm.DoString(File.ReadAllText(Path.Combine(dir, "Bridge", "main.lua")));
    vm.DoString("""
        tick()
        keys[8]()
        tick()
        assert(line:find("2 idle waiting for world"))
        pc.class="BP_jRPG_Controller_World_C"
        tick()
        target="1000 3 Lumiere W Verso_C.Verso 200 1 1 0 20 0 0 46\n"
        tick()
        assert((role=="join" and pawn.location.X>29 and pawn.location.X<=30) or (role=="host" and not pawn.location))
        """);
    State Snapshot()
    {
        var s = vm.Globals.Get("line").String.Trim();
        return State.Parse(s[(s.IndexOf(' ')+1)..s.LastIndexOf(' ')]);
    }
    Check(Snapshot().Context == "Lumiere W Verso_C.Verso", $"{role} Lua controller and exploration handshake");
    vm.DoString("""
        pc.fight=true
        tick()
        target="1000 5 Lumiere B 4 choose:Lune_C.1.Lune:-:0 !H:1:5:p:a:0:-:-:-:- Lune_C.1.Lune:81.25:4.5:1:42\n"
        tick()
        assert(stats.CurrentHP==(role=="join" and 81.25 or 71.25))
        target="1000 5 Lumiere B 4 choose:Lune_C.1.Lune:-:0 !H:1:6:p:a:0:-:-:-:- Lune_C.1.Lune:200:0:1:0\n"
        tick()
        assert(stats.CurrentHP~=200)
        target="900 7 Lumiere B 4 choose:Lune_C.1.Lune:-:0 !H:1:7:p:a:0:-:-:-:- Lune_C.1.Lune:200:0:1:0\n"
        tick()
        assert(stats.CurrentHP~=200)
        """);
    Check(Snapshot().Context == "Lumiere B 4 Lune_C.1.Lune:alive:1", $"{role} Lua battle capture, stale correction and replay guards");
    vm.DoString("""
        pc.AC_jRPG_BattleManager.CurrentTurn_CanChooseAction=false
        actor.CurrentActionEffectNumber=2
        actor.CurrentBattleSkill=object(43,'Lightning_C_214754510')
        target="1000 8 Lumiere B 4 act:Lune_C.1.Lune:Lightning_C:1 !H:1:8:p:a:0:-:-:-:- Lune_C.1.Lune:50:4:1:25\n"
        tick()
        assert(stats.CurrentHP~=50)
        """);
    Check(Snapshot().Action == new State.BattleAction("act", "Lune_C.1.Lune", "Lightning_C", 2),
        $"{role} captures a stable skill identifier and rejects a previous hit in Lua");
    vm.DoString("""
        pc.AC_jRPG_BattleManager.CurrentTurn_CanChooseAction=true
        actor.CurrentActionEffectNumber=3
        tick()
        """);
    Check(Snapshot().Action == new State.BattleAction("act", "Lune_C.1.Lune", "Lightning_C", 3),
        $"{role} active skill takes priority over a lingering action selection flag");
    vm.DoString("""
        actor.BattleSpotIndex=-1
        actor.IsTurnActive=0
        stats.CharacterHardcodedName=fname("Party Member")
        tick()
        """);
    Check(Snapshot().Context == "Lumiere B 4 Lune_C.-1.Party_x20Member:alive:0", $"{role} signed battle slot and numeric flag");
    vm.DoString("""
        actor.IsTurnActive=nil
        tick()
        assert(line:find("idle Lune_C invalid IsTurnActive"))
        actor.IsTurnActive=true
        actor.BattleSpotIndex=1.5
        tick()
        assert(line:find("idle Lune_C invalid BattleSpotIndex"))
        actor.BattleSpotIndex=1
        actor.AC_jRPG_CharacterStats=nil
        tick()
        assert(line:find("idle Lune_C missing AC_jRPG_CharacterStats"))
        actor.AC_jRPG_CharacterStats=stats
        tick()
        """);
    Check(Snapshot().Action!.Owner == "Lune_C.1.Party_x20Member", $"{role} recovers when actor properties become valid again");
    vm.DoString("keys[8]() assert(line=='16 idle 16\\n')");
    Check(true, $"{role} F8 disarms immediately");
    vm.DoString("""
        pc.fight=false
        target=nil
        keys[8]()
        tick()
        tick()
        tick()
        pawn.location=nil
        target="1000 17 Lumiere W Verso_C.Verso 200 1 1 0 20 0 0 46\n"
        tick()
        assert(not pawn.location)
        """);
    Check(true, $"{role} drops exploration mail older than two bridge ticks");
    vm.DoString("""
        paused=true
        tick()
        assert(line:find('Lumiere M pause') and not pawn.location)
        paused=false
        target="1000 20 Lumiere W Verso_C.Verso 200 1 1 0 20 0 0 46\n"
        tick()
        assert(not pawn.location)
        local ack=line:match('^(%d+)')
        pc.class="BP_jRPG_Controller_MainMenu_C"
        tick()
        pc.class="BP_jRPG_Controller_World_C"
        target="1000 "..ack.." Lumiere W Verso_C.Verso 200 1 1 0 20 0 0 46\n"
        tick()
        assert(not pawn.location)
        target=nil
        local old,trace,read=campaign.waitingForWorld,combat_trace.poll,world.GetAddress
        local calls=0
        campaign.waitingForWorld=function() return true end
        combat_trace.poll=function() calls=calls+1 end
        world.GetAddress=function(self) calls=calls+1 return read(self) end
        tick() tick()
        assert(calls==0 and line:find('idle waiting for campaign'))
        campaign.waitingForWorld,combat_trace.poll,world.GetAddress=old,trace,read
        beforeLoad()
        assert(line:find('Lumiere@1 M loading'))
        tick()
        afterLoad()
        tick()
        assert(line:find('Lumiere@1 W'))
        beforeLoad()
        afterLoad()
        tick()
        local ack=line:match('^(%d+)')
        target="1000 "..ack.." Lumiere@1 W Verso_C.Verso 200 1 1 0 20 0 0 46\n"
        tick()
        assert(line:find('Lumiere@2 W') and not pawn.location)
        """);
    Check(Snapshot().Context.StartsWith("Lumiere@2 W"), $"{role} same-map reload rejects first-load corrections");
    Check(true,$"{role} a menu or missing controller invalidates corrections within the normal two-tick age");
    vm.DoString("""
        keys[8]()
        beforeLoad()
        afterLoad()
        keys[8]()
        tick()
        assert(line:find('Lumiere W'))
        """);
    Check(Snapshot().Context.StartsWith("Lumiere W"), $"{role} explicit F8 re-arm resets the load count");
    vm.DoString("""
        keys[8]()
        local function status(t,page,r)
            lobby=t.." 0123456789abcdef0123456789abcdef 1 "..page.." "..r.." Ready\n"
            tick()
            tick()
        end
        function StaticFindObject() return {GetAllWidgetsOfClass=function() end} end
        status(1000,"home","idle")
        for _,page in ipairs({"single","main","pads","layout","invite","p1","p2","listen","dial","rooms","roomoptions","roomhost","roomjoin"}) do
            status(1000,page,role)
            assert(menu.read("").page==page)
        end
        keys[8]()
        status(1000,"paired",role)
        assert(line:find("Lumiere W"))
        beforeLoad()
        afterLoad()
        tick()
        assert(line:find("Lumiere@1 W"))
        status(1000,"main","idle")
        assert(line:find(" idle "))
        status(1000,"paired",role)
        assert(line:find("Lumiere W"))
        os.time=function() return 1004 end
        tick()
        tick()
        assert(line:find(" idle "))
        """);
    Check(true, $"{role} menu arms on pairing, resets on exit and fails closed after launcher loss");
}

if (OperatingSystem.IsWindows())
{
    // Simulate a caller with a different PowerShell installation. Exercise
    // the same child process as first launch, without mounting or elevating.
    var original = Environment.GetEnvironmentVariable("PSModulePath");
    try
    {
        Environment.SetEnvironmentVariable("PSModulePath", scratch);
        var command = Launcher.OverlayCommand("Mount", scratch);
        command.ArgumentList.Clear();
        foreach (var arg in new[] { "-NoProfile", "-NonInteractive", "-Command",
            "Get-Command Get-FileHash,Get-ExecutionPolicy,Expand-Archive -ErrorAction Stop | Out-Null" })
            command.ArgumentList.Add(arg);
        using var child = System.Diagnostics.Process.Start(command)!;
        await child.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(20));
        Check(child.ExitCode == 0 && command.Environment["PSModulePath"] != scratch,
            "launcher resolves built-in Windows PowerShell modules independently of its parent");
    }
    finally { Environment.SetEnvironmentVariable("PSModulePath", original); }
}
int gameChecks = 0, steamChecks = 0;
Check(await Launcher.WaitForShutdown(name => name switch
{
    "SandFall-Win64-Shipping" => ++gameChecks < 3,
    "Expedition33_Steam" => ++steamChecks < 2,
    _ => throw new Exception("Unexpected process name")
}, 0) && gameChecks >= 3 && steamChecks >= 2, "unmount waits for both process listings to disappear after exit");
foreach (string running in new[] { "SandFall-Win64-Shipping", "Expedition33_Steam" })
    Check(!await Launcher.WaitForShutdown(name => name == running, 0), $"keep the mount while {running} is active");

var mailbox = new MenuMailbox(scratch);
string choice = $"1000 {mailbox.Id} 1 home multi\n";
Check(mailbox.Accept(1003, "home", choice) == null &&
      mailbox.Accept(1000, "home", choice.Replace("multi", "paste")) == null &&
      mailbox.Accept(1000, "home", choice.TrimEnd()) == null &&
      mailbox.Accept(1000, "home", choice.Replace(mailbox.Id, "wrong")) == null,
      "ignore stale, incomplete, invalid-page and wrong-launcher menu actions");
Check(mailbox.Accept(1000, "home", choice) == "multi" && mailbox.Accept(1000, "home", choice) == null,
    "process a local menu action exactly once");

Check(ControllerSet.CanStart(PadLayout.Pair, false, 2) && ControllerSet.CanStart(PadLayout.Pair, false, 0)
    && !ControllerSet.CanStart(PadLayout.Pair, false, 1) && !ControllerSet.CanStart(PadLayout.Pair, false, 3),
    "guest can reuse a physical P2 only when virtual P1 is free");
Check(ControllerSet.CanStart(PadLayout.Pair, true, 1) && !ControllerSet.CanStart(PadLayout.Pair, true, 3)
    && !ControllerSet.CanStart(PadLayout.Pair, true, 0), "hosting still requires physical P1 and empty P2");
using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(15));
var ct = deadline.Token;
using var server = new Server(new(IPAddress.Loopback, 0));
var invite = Invite.Parse(server.Invite.ToString());
byte[] build = new byte[32];
using (var silent = new System.Net.Sockets.TcpListener(IPAddress.Loopback, 0))
{
    silent.Start();
    var pending = Server.Join(invite with { Endpoint = (IPEndPoint)silent.LocalEndpoint }, build, ct,
        timeoutMs: 500);
    using var halfOpen = await silent.AcceptTcpClientAsync(ct);
    try { using var unexpected = await pending; throw new Exception("Unexpected TLS success"); }
    catch (TimeoutException ex) { Check(ex.Message.Contains("TLS"), "timeout identifies a connected host that did not finish TLS"); }
}
async Task Reject(Invite ticket, byte[] version, string name)
{
    var accept = server.Accept(build, ct);
    var join = Server.Join(ticket, version, ct);
    try { await Task.WhenAll(accept, join); }
    catch (Exception ex) when (ex is IOException or AuthenticationException or InvalidDataException)
    {
        Check(accept.IsFaulted && join.IsFaulted, name);
        return;
    }
    throw new Exception("Accepted bad handshake");
}
await Reject(invite with { Pin = new byte[32] }, build, "untrusted TLS certificate rejected");
await Reject(invite with { Secret = new byte[32] }, build, "wrong session secret rejected");
await Reject(invite, Enumerable.Repeat((byte)1, 32).ToArray(), "incompatible game build rejected");
await Reject(invite, ComparisonGame.BuildId(build), "read-only comparison cannot connect to a live game session");

async Task Until(Func<bool> test, string name)
{
    while (!test()) await Task.Delay(8, ct);
    Check(true, name);
}
var accepting = server.Accept(build, ct);
var stages = new List<string>();
using var guestStream = await Server.Join(invite, build, ct, stages.Add);
Check(stages.Count == 3 && stages.Last().StartsWith("Joined.") && stages.All(line => !line.Contains("e33-v2/")),
    "guest reports success only after the build check and does not print the invite");
using var hostStream = await accepting;
var h = new Fake(World(0), p1);
var g = new Fake(World(25), p2);
using var end = CancellationTokenSource.CreateLinkedTokenSource(ct);
var hostRun = new Session(true, h, _ => {}).Run(hostStream, end.Token);
var joinRun = new Session(false, g, _ => {}).Run(guestStream, end.Token);
await Until(() => h.Output == p2 && g.Output == p1 && g.Update?.Text == h.Scene!.Text, "TLS loopback with two locally simulated worlds and two pads");
Check(h.Update == null, "client never corrects host");
g.Scene = other;
await Until(() => h.Output == default && g.Output == default, "live map transition pauses both peers");
h.Scene = fight;
g.Scene = drift;
await Until(() => h.Output == p2 && g.Update == fight, "battle state automatically resumes on a match");
g.Scene = null;
await Until(() => h.Output == default && g.Update == null, "focus or consent loss stops relay");
g.Scene = drift;
await Until(() => h.Output == p2, "recover without reconnecting");
h.Scene = other;
g.Scene = secondHit;
await Until(() => h.Output == default && g.Output == default && g.Update == null, "TLS peers pause on different hits of the same skill");
h.Scene = secondHit;
await Until(() => h.Output == p2 && g.Output == p1 && g.Update == secondHit, "TLS peers resume at a common hit");
h.Scene = noOwner;
g.Scene = noOwner;
await Until(() => h.Output == default && g.Output == default && g.Update == null, "TLS peers neutralize input while turn owner is unknown");
State Tagged(bool hostSide, int tick, int target, string history = "-") =>
    State.Parse($"Arena@1 B 3 act:Boss:Wave:1 !{(hostSide ? "H" : "G")}:1:{tick}:epp:aaa:000:{target}:{target}:{target}:{history} Boss:100:2:1:10 Hero:10:2:0:5 Zed:10:2:0:1");
h.Scene = Tagged(true, 1, 2);
g.Scene = Tagged(false, 1, 3);
await Until(() => h.Output == default && g.Output == default && h.Update == null && g.Update == h.Scene,
    "TLS host snapshot repairs guest target disagreement independently of remote input");
g.Scene = Tagged(false, 2, 2);
await Until(() => h.Output == p2 && g.Output == p1, "TLS controllers resume after matching target selection");
h.Scene = Tagged(true, 3, 2, "d2,r2");
await Until(() => h.Output == default && g.Output == default && g.Update == null,
    "TLS holds for unmirrored passive events at identical HP");
g.Scene = Tagged(false, 4, 2, "d2,r2");
await Until(() => h.Output == p2 && g.Output == p1 && g.Update == h.Scene,
    "TLS resumes after both games naturally observe the same death and revival");
end.Cancel();
try { await Task.WhenAll(hostRun, joinRun); } catch (OperationCanceledException) { }
Check(h.Output == default && g.Output == default, "shutdown resets both controllers");
var hd = new TestDevices(p1);
var gd = new TestDevices(p2);
await using (var hostMenu = new Lobby(hd, build))
await using (var guestMenu = new Lobby(gd, build))
{
    await hostMenu.Choose("single");
    await hostMenu.Choose("paste");
    Check(hostMenu.Page == "single" && hd.Player == null && hd.Invite == null, "singleplayer cannot start a link or reserve pads");
    await hostMenu.Choose("back");
    await hostMenu.Choose("multi");
    await hostMenu.Choose("controllers");
    await hostMenu.Choose("host");
    await hostMenu.Choose("pair");
    await guestMenu.Choose("multi");
    await guestMenu.Choose("join");
    Check(hostMenu.Page == "p1" && guestMenu.Page == "invite" && gd.Invite == null && gd.Player == null, "guest waits for an explicit paste before reserving pads");
    await hostMenu.Choose("open");
    await hostMenu.Choose("copy");
    gd.Invite = hd.Invite;
    await guestMenu.Choose("paste");
    await guestMenu.Choose("connect");
    while (hostMenu.Page != "paired" || guestMenu.Page != "paired")
    {
        await hostMenu.Advance();
        await guestMenu.Advance();
        await Task.Delay(10, ct);
    }
    await Until(() => hostMenu.Note.Contains("ms RTT") && guestMenu.Note.Contains("ms RTT"),
        "both peers report lobby latency before gameplay");
    Check(!hostMenu.Note.Contains("e33-") && hd.Player!.Output == default && gd.Player!.Output == default,
        "idle lobby shows no invite or controller input");
    hd.Player!.Scene = firstLoad;
    gd.Player!.Scene = firstLoad;
    await Until(() => hd.Player.Output == p2 && gd.Player.Output == p1 && guestMenu.Note.StartsWith("Live"),
        "menu pair begins play when loads match");
    hd.Player.Scene = secondLoad;
    await Until(() => hd.Player.Output == default && gd.Player.Output == default && guestMenu.Note.StartsWith("Paused"),
        "host reload blocks guest input even on the same map");
    gd.Player.Scene = secondLoad;
    await Until(() => hd.Player.Output == p2 && gd.Player.Output == p1, "matching second load resumes without F8");
    await guestMenu.Choose("back");
    await hostMenu.Choose("back");
    Check(gd.Player.Disposed && hd.Player.Disposed && hd.Player.Output == default && hostMenu.Page == "main",
        "disconnect releases both virtual pads and returns to multiplayer");
}
await MultiPadTests.Run(Check);
await RosterTests.Run(Check, Bad);
await RoomTests.Run(Check);
PresentationTests.Run(Check,Bad);
ShadowTests.Run(Check, Bad);
EncounterTests.Run(Check, Bad);
TransitionTests.Run(Check, Bad);
await BattleTests.Run(Check, Bad);
JumpGroupTests.Run(Check);
Check(TraceTests.Capture().Contains("D.BP_LU_Feint"), "read-only combat trace, nested hits, late hooks and loss detection");
await CampaignTests.Run(Check);
await CampaignTests.RoomLobbies(Check);
TrialReportTests.Run(Check);
await NetworkSimulationTests.Run(Check, Bad);
Console.WriteLine($"Passed {count} checks.");

sealed class TestDevices(PadState pad) : ILobbyDevices
{
    public string Label = "Player";
    public string PasteName() => Label;
    public Fake? Player;
    public Invite? Invite;
    public IPlayer Reserve(bool host, PadLayout layout) => Player = new(null, pad) { Layout = layout };
    public string Pads => "Ready";
    public IPEndPoint Bind() => new(IPAddress.Loopback, 0);
    public void Copy(Invite invitation) => Invite = invitation;
    public Invite Paste() => Invite ?? throw new FormatException();
}

sealed class Fake(State? state, PadState pad) : IPlayer, ISharedReaction
{
    public volatile int Buttons = pad.Buttons;
    public volatile int SecondButtons = -1;
    public volatile int SharedButtons;
    public void Shared(PadState reaction) => SharedButtons=reaction.Buttons;
    public int NameButtons { get; set; }
    public PadLayout Layout { get; init; } = PadLayout.Pair;
    readonly Lock sync = new();
    PadCheck check = new(true, 0);
    public PadCheck Check { get { lock(sync) return check; } set { lock(sync) check = value; } }
    public string ActivePads => "Testing";
    public void Recheck() => Check = new(false, Check.Revision, "Press LB");
    public bool Disposed;
    public void Dispose() => Disposed = true;
    public volatile State? Scene = state;
    sealed record Result(Pads Pads, State? Correction);
    volatile Result last = new(default, null);
    public PadState Output => last.Pads.First;
    public Pads Outputs => last.Pads;
    public PadState Additional { get; set; }
    public int Corrections;
    public State? Update => last.Correction;
    public (State?, Pads, PadCheck) Capture(long now) => (Scene,
        new(pad with {Buttons=(ushort)Buttons}, SecondButtons<0 ? Additional : Additional with {Buttons=(ushort)SecondButtons}), Check);
    public void Apply(Pads p, State? target)
    {
        if (target != null) Interlocked.Increment(ref Corrections);
        last = new(p, target);
    }
}
