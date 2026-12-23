using NativeCoop;
using MoonSharp.Interpreter;
using RemotePlay;

// The model supplies observations and expected decisions. Exercise the actual
// parser, pad layout, campaign admission, session and combat input code here.
// All game I/O is replaced by Fake, with the same tests used by Program.cs.
internal static class LeanDecisions
{
    static State Snapshot(bool host, int life, int history, int fault = 0)
    {
        string action = fault == 3 ? "wait:-:-:0" : fault == 1 ? "act:Boss:Wave:2" : "act:Boss:Wave:1";
        string events = history switch { 0 => "-", 1 => "d4,r4", _ => "d3,r3" };
        string target = fault switch { 4 => "2,3", 5 => "3", _ => "2" };
        return State.Parse($"A@1 B 3 {action} !{(host ? 'H' : 'G')}:{(fault == 2 ? 2 : 1)}:5:eppp:aaa{"adq"[life]}:0000:{target}:-:-:{events} " +
            $"Boss:50:2:1:3 Hero:10:1:0:2 Lune:10:1:0:2 Zed:{(life == 1 ? 0 : 10)}:1:0:2");
    }

    internal static void Compare(string filename)
    {
        List<State> states = [];
        var script = new Script();
        var tx=script.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge","transitions.lua"))).Table;
        script.Globals["sync"] = script.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Bridge", "sync.lua")));
        script.Globals["rolls"] = script.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Bridge", "rolls.lua")));
        script.DoString("""
            function roll(seed,turn,target,reason,n)
                local event=rolls.event("Tower@1",2,turn,"act:Boss:Wave:3","Boss_C.0.Boss",target,reason,"crit")
                local stream=rolls.new(seed)
                stream.counts[event]=n
                local draw=rolls.next(stream,event)
                return (draw*4294967296/100)-0.5,draw<=37.5
            end
            function observed(text)
                local f={}
                for word in text:gmatch("%S+") do f[#f+1]=word end
                local a={map=f[1], mode=f[2]}
                if a.mode=="W" then
                    a.pawn=f[3]
                    a.pos={X=tonumber(f[4]), Y=tonumber(f[5]), Z=tonumber(f[6])}
                    a.rot={Pitch=0,Yaw=0,Roll=0}
                    a.aim=a.rot
                    a.actor={K2_SetActorLocationAndRotation=function(_,pos) a.pos=pos end}
                    a.pc={SetControlRotation=function() end}
                elseif a.mode=="B" then
                    a.round=tonumber(f[3])
                    a.action=f[4]
                    a.actors={}
                    for i=5,#f do
                        local id,hp,ap,turn,init=f[i]:match("^(.-):(.-):(.-):(.-):(.-)$")
                        a.actors[id]={hp=tonumber(hp),ap=tonumber(ap),turn=tonumber(turn),initiative=tonumber(init),stats={}}
                    end
                end
                return a
            end
            function compare(a,b)
                return sync.correct(observed(a),b)
            end
            function moved(gap)
                local frame=observed("A@1 W H 0 0 0 0 0 0 0 0")
                sync.correct(frame,"A@1 W H "..gap.." 0 0 0 0 0 0 0")
                return frame.pos.X*4
            end
            """);
        Dictionary<string, int> counts = [];
        bool end = false;
        int lineNumber = 0;
        foreach (var line in File.ReadLines(filename))
        {
            ++lineNumber;
            if (end) throw new InvalidDataException("Unexpected data after END");
            if (line == "END") { end = true; continue; }
            if (line.StartsWith("V ", StringComparison.Ordinal))
            {
                states.Add(State.Parse(line[2..]));
                continue;
            }
            string[] p = line.Split(' ');
            int N(int i) => int.Parse(p[i], System.Globalization.CultureInfo.InvariantCulture);
            bool B(int i) => p[i] switch
            {
                "1" => true, "0" => false, _ => throw new InvalidDataException($"Expected bit at line {lineNumber}")
            };
            void Expect(bool actual, int i)
            {
                if (actual != B(i))
                    throw new InvalidDataException($"Lean mismatch at line {lineNumber}, field {i}, C# returned {actual} for {line}");
            }
            switch (p[0], p.Length)
            {
                case ("AG", 6):
                    Expect(AttackPrompt.Timely((AttackGrade)N(1),N(2),N(3),N(4)),5);
                    break;
                case ("JL", 9):
                {
                    State Frame(bool local)
                    {
                        string role=B(1)==local ? "H" : "G";
                        string stamp=local ? "10.11" : B(3) ? "11.10" : "11.12";
                        string damage=local || B(4) ? "" : "#000";
                        string codes=local ? "-" : p[7];
                        int effect=N(local ? 5 : 6);
                        return State.Parse($"A@1 B 1 act:BP_EnemyBattle_Cruler_C.1:Seq.SEQ_Cruler_JumpAOE:{effect} " +
                            $"!{role}:1:18:epp:aaa:000:2,3:2,3:2:-{damage}:g{p[2]}:{codes}:a{stamp} " +
                            "BP_EnemyBattle_Cruler_C.1:1:0:0:0 Hero:1:0:0:0 Other:1:0:0:0");
                    }
                    Expect(DefensePlayback.Signal(Frame(true),Frame(false),PadLayout.Pair)?.Contains(".j ")==true,8);
                    break;
                }
                case ("CR", 7):
                    var cruler=script.Globals.Get("rolls").Table.Get("cruler");
                    if (script.Call(cruler,B(1),B(2),B(3),(double)uint.Parse(p[4]),(double)uint.Parse(p[5])).Number!=N(6))
                        throw new InvalidDataException($"Cruler routing mismatch on {line}");
                    break;
                case ("UT", 8):
                    Expect(ChoiceWindow.TurnFresh(N(1),N(2),N(3),N(4),N(5),N(6)),7);
                    break;
                case ("U", 5):
                    Expect(ChoiceWindow.Fresh(N(1),N(2),N(3)),4);
                    break;
                case ("G", 8):
                    var draw=script.Call(script.Globals["roll"],(double)uint.Parse(p[1]),N(2),p[3],N(4),N(5)).Tuple;
                    if (draw[0].Number!=uint.Parse(p[6]))
                        throw new InvalidDataException($"Deterministic roll mismatch on {line} (Lua {draw[0].Number})");
                    Expect(draw[1].Boolean,7);
                    break;
                case ("S", 12):
                    ShadowTests.Compare(p, lineNumber);
                    break;
                case ("C", 9):
                    Expect(Snapshot(B(1), N(3), N(5)).CanInstall(Snapshot(B(2), N(4), N(6), N(7))), 8);
                    break;
                case ("A", 7):
                    Expect(CampaignLink.CanAdvance(N(1), N(2), N(3), N(4), N(5)), 6);
                    break;
                case ("CA", 5):
                    var reports=Enumerable.Range(0,N(2)).Select(pc=>(N(3)&(1<<pc))!=0).ToArray();
                    Expect(CampaignAdmission.Approved(B(1),reports),4);
                    break;
                case ("P", 5):
                    var layout = PadLayout.Parse(p[1]);
                    Expect((layout.Mask(true) & (1 << N(2))) != 0, 3);
                    Expect((layout.Mask(false) & (1 << N(2))) != 0, 4);
                    break;
                case ("H", 7):
                    State Fight(string side,string hits) => State.Parse(
                        $"A@1 B 3 act:Boss:Wave:1 !{side}:1:1:ep:aa:00:2:-:-:-{(hits=="-" ? "" : "#"+hits)} Boss:50:2:1:3 Hero:10:1:0:2");
                    State World(int turn,string hits) => State.Parse($"A@1 W H 0 0 0 0 0 0 0 0 !1:{turn}:{hits}");
                    var server=Fight("H",p[1]);
                    var client=Fight("G",p[2]);
                    Expect(new CombatAgreement().Blocked(client,server),4);
                    Expect(client.CanInstall(server),5);
                    Expect(client.Matches(server),5);
                    var x=World(21,p[1]);
                    var y=World(N(3),p[2]);
                    Expect(x.Matches(y),6);
                    Expect(!new CombatAgreement().Blocked(x,y),6);
                    break;
                case ("W", 9):
                    var here = new Windup(p[1].Single(),N(2),N(3));
                    var there = new Windup(p[4].Single(),N(5),N(6));
                    if (here.Decision(there) != N(7))
                        throw new InvalidDataException($"Windup decision mismatch on {line}");
                    Expect(here.Live(there),8);
                    break;
                case ("Y", 6):
                    var marker = new PadState(1,0,0,0,0,0,0);
                    var routed = PadLayout.Parse(p[1]).Route(B(2), N(3)+1, new(marker,marker));
                    Expect(routed[N(4)] == marker,5);
                    break;
                case ("L", 4):
                    var seats = PadLayout.Parse(p[1]);
                    var roster = new Roster(seats,false);
                    var names = seats.Host == 1 ? "Ann" : "Ann|Bo";
                    bool accepted = true;
                    try { roster.Accept(System.Text.Encoding.ASCII.GetBytes($"R2|Test|{p[2]}|00000000|{names}")); }
                    catch (InvalidDataException) { accepted = false; }
                    Expect(accepted,3);
                    break;
                case ("M", 4):
                    Expect(states[N(1)].Matches(states[N(2)]), 3);
                    Expect(script.Call(script.Globals["compare"], states[N(1)].Text, states[N(2)].Text).Boolean, 3);
                    break;
                case ("D", 3):
                    double quarters = script.Call(script.Globals["moved"], N(1)).Number;
                    if (!double.IsFinite(quarters) || Math.Abs(quarters - N(2)) > 0.000001)
                        throw new InvalidDataException($"Lua movement mismatch at {line}, got {quarters}");
                    break;
                case ("R", 9):
                    int age = N(4), echoAge = N(5), fault = N(6);
                    using (var game = new Fake(fault == 4 ? null : states[N(1)], default)
                        { Layout = PadLayout.TwoGuest, Check = new(true, 1) })
                    {
                        var session = new Session(B(3), game, _ => { });
                        var pad = new PadState(1, 0, 0, 0, 0, 0, 0);
                        session.Step(9900); // establish the local controller revision
                        session.Step(10000, new(100, fault == 1 ? 0 : 10000 + age - echoAge,
                            fault == 2 ? default(Pads) : new Pads(pad), fault == 2 ? null : states[N(2)],
                            0, fault == 3 ? 0U : 1U, fault != 2));
                        session.Step(10000 + age);
                        Expect(game.Output == pad, 7);
                        Expect(game.Update != null, 8);
                    }
                    break;
                case ("X", 5):
                    if (Transitions.Decide(B(1),p[2].Single(),p[3].Single())!=p[4].Single())
                        throw new InvalidDataException($"Script decision mismatch at {lineNumber}");
                    break;
                case ("Z", 5):
                    Expect(script.Call(tx.Get("current"),N(1),N(2),N(3)).Boolean,4);
                    break;
                case ("VR", 7):
                    Expect(script.Call(tx.Get("canRelease"),N(1),N(2),B(3),B(4),B(5)).Boolean,6);
                    break;
                case ("QH", 5):
                    Expect(CombatChoice.History(p[1],p[2],p[3]),4);
                    break;
                case ("FR", 4):
                    if (script.Call(tx.Get("forcedRank"),(double)uint.Parse(p[1]),N(2)).Number!=N(3))
                        throw new InvalidDataException($"Forced target mismatch at {line}");
                    break;
                case ("HI", 6):
                    var key=new ImpactKey("A@1",1,3,new("act","Boss","Wave",1),7,11,0,1,1,2,N(2));
                    var r=new DefenseReport(key,key.Seat<=N(1),'h');
                    var response=N(3) switch {
                        0 => r, 1 => null, 2 => r with {FromHost=!r.FromHost},
                        3 => r with {Result='p'}, 4 => r with {Key=key with {Map="A@2"}},
                        5 => r with {Key=key with {Target=3}}, 6 => r with {Key=key with {Revision=1}},
                        7 => r with {Key=key with {Ordinal=2}}, 8 => r with {Key=key with {GuestOpening=12}},
                        9 => r with {Key=key with {Seat=5-key.Seat}}, _ => throw new InvalidDataException(line)
                    };
                    var decision=HostImpact.Decide(key,response,N(1),1000,N(4));
                    if ((decision?.After??0)!=N(5) || (decision==null)!=(N(5)==0))
                        throw new InvalidDataException($"Host impact mismatch at {line}");
                    break;
                case ("QT", 5):
                    double visible=script.Call(tx.Get("visibleTime"),B(1),N(2)/1000.0,N(3)/1000.0).Number;
                    if (!double.IsFinite(visible) || Math.Abs(1000*visible-int.Parse(p[4]))>1e-6)
                        throw new InvalidDataException($"QTE deadline mismatch at {line}");
                    break;
                case ("J", 8):
                    Expect(script.Call(tx.Get("canPrepare"),B(1),B(2),N(3),2,1,N(4),N(5),N(6),10).Boolean,7);
                    break;
                case ("VA", 7):
                    static State Verdict(bool held,int fault)
                    {
                        string map=fault==1?"A@2":"A@1";
                        string panel=fault==5?"result.2":held?"verdict.1":"result.1";
                        return State.Parse($"{map} V 5 {panel} !{(fault==2?2:1)}:{(fault==3?5:4)}:{(fault==4?"AF0":"AF1")}:{(fault==5?2:1)}");
                    }
                    Expect(Transitions.AgreedVictory(B(1),p[5],Verdict(B(2),0),Verdict(B(3),N(4))),6);
                    break;
                case ("T", 5):
                    var combat = new CombatInput();
                    var press = new PadState(0x100, 0, 0, 0, 0, 0, 0);
                    var first = states[6];
                    var next = states[7];
                    combat.Sample(100, first, first, default);
                    combat.Sample(110, first, next, B(1) ? press : default);
                    int tick = 110 + N(2);
                    combat.Sample(tick, next, next, default);
                    Expect(combat.Sample(tick + N(3), next, next, default) == press, 4);
                    break;
                default:
                    throw new InvalidDataException($"Unexpected Lean row {lineNumber}");
            }
            counts[p[0]] = counts.GetValueOrDefault(p[0]) + 1;
        }
        if (!end || counts.GetValueOrDefault("G") != 360 || counts.GetValueOrDefault("H") != 98 || counts.GetValueOrDefault("W") != 576 || counts.GetValueOrDefault("Y") != 48 || counts.GetValueOrDefault("L") != 192 ||
            counts.GetValueOrDefault("X") != 50 || counts.GetValueOrDefault("Z") != 160 ||
            counts.GetValueOrDefault("FR") != 192 || counts.GetValueOrDefault("QT") != 98 || counts.GetValueOrDefault("HI") != 360 ||
            counts.GetValueOrDefault("VA") != 96 || counts.GetValueOrDefault("VR") != 96 ||
            counts.GetValueOrDefault("J") != 360 || counts.GetValueOrDefault("QH") != 360 ||
            counts.GetValueOrDefault("AG") != 252 || counts.GetValueOrDefault("JL") != 576 || counts.GetValueOrDefault("CR") != 128 || counts.GetValueOrDefault("UT") != 480 || counts.GetValueOrDefault("U") != 1200 || states.Count < 20 || counts.GetValueOrDefault("S") != 6912 || counts.GetValueOrDefault("C") < 1944 ||
            counts.GetValueOrDefault("A") < 3276 || counts.GetValueOrDefault("CA") != 254 || counts.GetValueOrDefault("D") < 2502 ||
            counts.GetValueOrDefault("P") < 12 || counts.GetValueOrDefault("M") != states.Count * states.Count ||
            counts.GetValueOrDefault("R") < 3480 || counts.GetValueOrDefault("T") < 60)
            throw new InvalidDataException("Incomplete Lean decision set");
        Console.WriteLine($"Matched {counts.Values.Sum()} Lean cases ({counts["S"]} shadow cases, {counts["C"]} combat snapshots, {counts["A"]} admissions, {counts["CA"]} profile checks, {counts["P"]} layouts, " +
            $"{counts["X"]} script decisions, {counts["Z"]} Lua command ages, {counts["J"]} zone checks, {counts["QH"]} QTE histories, {counts["VA"]+counts["VR"]} victory checks, {counts["U"]} control grants, {counts["UT"]} timed turn grants, {counts["CR"]} Cruler moves, {counts["JL"]} group jump grants, {counts["AG"]} attack-grade deadlines, {counts["M"]} C# and Lua scene pairs, {counts["D"]} Lua distances, " +
            $"{counts["R"]} session steps, {counts["T"]} combat timings, {counts["L"]} rosters, {counts["Y"]} pad routes, {counts["W"]} windup pairs, {counts["H"]} damage pairs, {counts["G"]} shared rolls, " +
            $"{counts["FR"]} forced ranks, {counts["QT"]} timeline deadlines, {counts["HI"]} host impacts).");
    }
}
