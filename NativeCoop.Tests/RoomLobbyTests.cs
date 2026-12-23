using NativeCoop;
using RemotePlay;

internal static partial class CampaignTests
{
    public static async Task RoomLobbies(Action<bool,string> check)
    {
        foreach (var (pcs,audit) in new[]{(2,false),(2,true),(3,false),(6,false)})
        {
            var folder=Directory.CreateTempSubdirectory("coop-lobby-");
            try { await RoomLobbyTest(folder.FullName,pcs,audit,(ok,name)=>check(ok,$"{pcs}-PC room{(audit?" trial":"")}: {name}")); }
            finally { folder.Delete(true); }
        }
    }

    static async Task RoomLobbyTest(string folder,int count,bool audited,Action<bool,string> check)
    {
        const string account="76561000000000001";
        using var timeout=new CancellationTokenSource(30000);
        var token=timeout.Token;
        var all=Enumerable.Range(0,count).ToArray();
        var guests=all.Skip(1).ToArray();
        var source=Directory.CreateDirectory(Path.Combine(folder,account)).FullName;
        var original=Sample(450);
        CampaignFiles.Install(source,original);
        var games=new CampaignGame[count];
        var engines=new SimulatedEngine[count];
        var devices=new TestDevices[count];
        var menus=new Lobby[count];
        var build=CampaignGame.BuildId(new byte[32]);
        var pad=new PadState(0x1000,0,0,0,0,0,0);
        string Profile(int i)=>Path.Combine(games[i].UserDir,"Saved","SaveGames",account);
        Fake Player(int i)=>devices[i].Player!;
        string Describe()=>string.Join(" / ",menus.Select(m=>$"{m.Page} {m.Status?.Phase} [{m.WindupSettings}] {m.Note}"));
        async Task Select(int pc,params string[] actions)
        {
            foreach(var action in actions)
            {
                if (!MenuMailbox.Allowed(menus[pc].Page,action))
                    throw new Exception($"Cannot {action} in {menus[pc].Page}");
                await menus[pc].Choose(action);
                engines[pc].Poll(menus[pc]);
            }
        }
        async Task Step()
        {
            foreach(int i in all)
            {
                await menus[i].Advance();
                engines[i].Poll(menus[i]);
            }
            await Task.Delay(10,token);
        }
        async Task Wait(string label,Func<bool> predicate)
        {
            long start=Environment.TickCount64;
            while(!predicate())
            {
                if (Environment.TickCount64-start>3600) throw new Exception($"Room {count} timeout {label}: {Describe()}");
                await Step();
            }
        }

        try
        {
            foreach(int i in all)
            {
                string box=Directory.CreateDirectory(Path.Combine(folder,"game"+i)).FullName;
                string role=i==0 ? "host" : "join";
                string id=Guid.NewGuid().ToString("N");
                games[i]=await CampaignGame.Prepare(Path.Combine(box,"Campaigns"),box,id,account,role,
                    i==0 ? Path.Combine(source,"EXPEDITION_0.sav") : null,token);
                File.WriteAllText(Path.Combine(Profile(i),"EnhancedInputUserSettings.sav"),"marker");
                engines[i]=new(box,id,role);
                devices[i]=new(i==0 ? pad : default){Label="Hero"+i};
                var latency=i==count-1 ? NetworkSimulation.Parse(["--latency","15/30","--jitter","6","--seed","42"]) : null;
                var audit=audited ? new TrialAudit(source,source,box) : null;
                menus[i]=new(devices[i],build,games[i],latency,trial:audit);
                engines[i].Poll(menus[i]);
            }
            var host=menus[0];
            if (audited) await Select(0,"multi","host","size");
            else
            {
                await Select(0,"multi","controllers","room");
                for(int n=3;n!=count;n=n==6?2:n+1) await Select(0,"size");
            }
            for(int j=0;j<(count==6?1:count==3?2:0);j++) await Select(0,"ports");
            await Select(0,"reserve","roomoptions","players","local1","pasteName","save","back","nextowner","back");
            devices[0].Label="private test";
            await Select(0,"password","open","copy");
            var text=devices[0].Invite!.ToString();
            var invitation=Invite.Parse(text);
            var plan=invitation.Room!;
            check(plan.Count==count && plan.Locked && !text.Contains(devices[0].Label) &&
                plan.Owner(ControlRole.Party)!=new ControllerId(0,0) && !games[0].Started,"room invite binds size, ports and Party without a passphrase");
            foreach(int i in guests)
            {
                await Select(i,"multi","join");
                if (audited)
                {
                    foreach (RoomPlan? wrong in new RoomPlan?[]{null,new RoomPlan(3,PadLayout.Pair)})
                    {
                        devices[i].Invite=invitation with {Room=wrong};
                        await Select(i,"paste");
                        check(menus[i].Page=="invite" && !games[i].Started,"refuse a non-trial layout before controller setup");
                    }
                    check(plan.Owner(ControlRole.Verso)==new ControllerId(1,0),"guest owns Verso at enrollment");
                }
                devices[i].Invite=invitation;
                await Select(i,"paste","players","local1","pasteName","save","back","connect");
                check(menus[i].Page=="roomjoin" && !games[i].Started,"requires a separate password for guest "+i);
                if (i==1)
                {
                    devices[i].Label="incorrect";
                    await Select(i,"password","connect");
                    await Wait("password rejection",()=>menus[i].Page=="roomjoin");
                    await Select(i,"password");
                    check(!games[0].Started,"wrong password consumes no controller or snapshot");
                }
                devices[i].Label=devices[0].Label;
                await Select(i,"password","connect");
                if (i<count-1)
                {
                    for(int j=0;j<10;j++) await Step();
                    check(!games[0].Started && games.All(g=>!g.Started),"waiting peers cannot start before PC"+(i+2));
                }
            }

            async Task Load(int epoch,Checkpoint image)
            {
                await Wait("load",()=>engines.All(e=>e.Calls==epoch));
                check(all.All(i=>CampaignFiles.Read(Profile(i),0).Encode().SequenceEqual(image.Encode())) &&
                    menus.All(m=>m.RoomNames==host.RoomNames && m.SeedSettings==host.SeedSettings) &&
                    host.RoomNames.Contains("Hero"+(count-1)),"one ordered roster, seed, save and index on load "+epoch);
                foreach(int i in all)
                {
                    Player(i).Scene=State.Parse($"Zone@{epoch} W Hero 0 0 0 0 0 0 0 0 +10");
                    if (i<count-1) engines[i].Enter();
                }
                for(int j=0;j<15;j++) await Step();
                check(menus.All(m=>!m.RoomReady) && all.All(i=>Player(i).Outputs==default),
                    "last loader holds every virtual pad neutral on load "+epoch);
                if (epoch==2)
                {
                    const string route="travel.Zone@1.Zone.Level.SpawnPoint.Generic.Dynamic";
                    void Report(int pc,int id,int stamp,char phase,string label)
                    {
                        Player(pc).Scene=State.Parse($"Zone@2 W Hero 0 0 0 0 0 0 0 0 +{stamp}|{id}:{phase}:{stamp}:{label}");
                    }
                    foreach(int i in all) Report(i,2,19,'p',route);
                    engines[^1].Enter();
                    foreach(var (id,label,tick) in new[]{(2,route,19),(3,"map.Zone@2.arrive",23)})
                    {
                        await Wait("reload commit",()=>host.WindupSettings.StartsWith($"X{id}.{tick}.c "));
                        Report(0,id,tick+1,'c',label);
                        await Wait("reload apply",()=>guests.All(i=>menus[i].WindupSettings.StartsWith($"X{id}.{tick}.d ")));
                        foreach(int i in guests) Report(i,id,tick+1,'d',label);
                        await Wait("reload verify",()=>host.WindupSettings.StartsWith($"X{id}.{tick+1}.v "));
                        Report(0,id,tick+2,'v',label);
                        await Wait("reload guests",()=>guests.All(i=>menus[i].WindupSettings.StartsWith($"X{id}.{tick+1}.v ")));
                        foreach(int i in guests) Report(i,id,tick+2,'v',label);
                        await Wait("reload retire",()=>host.WindupSettings.StartsWith($"X{id}.{tick+2}.r "));
                        check(all.All(i=>Player(i).Outputs==default),"reload proof keeps pads neutral at "+label);
                        void Next(int i)
                        {
                            if (id==2) Report(i,3,23,'p',"map.Zone@2.arrive");
                            else Player(i).Scene=State.Parse("Zone@2 W Hero 0 0 0 0 0 0 0 0 +27");
                        }
                        Next(0);
                        await Wait("reload guest retire",()=>guests.All(i=>menus[i].WindupSettings.StartsWith($"X{id}.{tick+2}.r ")));
                        foreach(int i in guests) Next(i);
                    }
                }
                else engines[^1].Enter();
                await Wait("controls",()=>menus.All(m=>m.RoomReady) && guests.All(i=>Player(i).Output==pad) &&
                    host.WindupSettings.StartsWith("L"+epoch+"."));
                check(Player(0).Outputs==default && menus.All(m=>m.Note.Contains($"PC{count} ")) &&
                    engines.All(e=>e.Calls==epoch),"unanimous release with host-led movement and RTT");
            }
            await Load(1,original);

            const string key="interact.Zone@1.Trigger_C.North";
            void Head(int pc,int tick,char phase)=>Player(pc).Scene=State.Parse(
                $"Zone@1 W Hero 0 0 0 0 0 0 0 0 +{tick}|1:{phase}:{tick}:{key}");
            Head(0,11,'p');
            await Wait("prepare",()=>guests.All(i=>menus[i].WindupSettings.StartsWith("J1.1.10 ")));
            foreach(var i in guests.SkipLast(1)) Head(i,12,'p');
            for(int j=0;j<10;j++) await Step();
            check(!host.WindupSettings.StartsWith('X') && all.All(i=>Player(i).Outputs==default),
                "duplicate fast replies cannot stand in for the final guest");
            Head(count-1,12,'p');
            await Wait("commit",()=>host.WindupSettings.StartsWith("X1.11.c "));
            Head(0,13,'c');
            await Wait("apply",()=>guests.All(i=>menus[i].WindupSettings.StartsWith("X1.12.d ")));
            foreach(var i in guests) Head(i,14,'d');
            await Wait("verify",()=>host.WindupSettings.StartsWith("X1.13.v "));
            Head(0,15,'v');
            await Wait("verify guests",()=>guests.All(i=>menus[i].WindupSettings.StartsWith("X1.14.v ")));
            foreach(var i in guests.SkipLast(1)) Head(i,16,'v');
            for(int j=0;j<10;j++) await Step();
            check(!host.WindupSettings.StartsWith('X'),"final verification cannot be skipped");
            Head(count-1,16,'v');
            await Wait("retire",()=>host.WindupSettings.StartsWith("X1.15.r "));
            var world=State.Parse("Zone@1 W Hero 0 0 0 0 0 0 0 0 +18");
            Player(0).Scene=world;
            await Wait("retire guests",()=>guests.All(i=>menus[i].WindupSettings.StartsWith("X1.16.r ")));
            foreach(var i in guests) Player(i).Scene=world;
            await Wait("world",()=>host.WindupSettings.StartsWith('L') && guests.All(i=>Player(i).Output==pad));

            var later=Sample(451);
            CampaignFiles.Install(Profile(0),later);
            engines[0].Reload();
            await Load(2,later);
            check(CampaignFiles.Read(source,0).Encode().SequenceEqual(original.Encode()),"original host import untouched");
            await RoomReactions(plan,menus,Player,Wait,check);
            await menus[^1].Choose("back");
            await Wait("disconnect",()=>!host.RoomReady && guests.All(i=>!menus[i].RoomReady));
            check(all.All(i=>Player(i).Outputs==default),"losing a peer disarms the entire room");
        }
        finally
        {
            foreach(var lobby in menus) if (lobby!=null) await lobby.DisposeAsync();
        }
    }

    static async Task RoomReactions(RoomPlan plan,Lobby[] menus,Func<int,Fake> player,
        Func<string,Func<bool>,Task> wait,Action<bool,string> check)
    {
        var guests=Enumerable.Range(1,plan.Count-1).ToArray();
        var role=plan.Count==2 && plan.Owner(ControlRole.Maelle).Pc==1 ? ControlRole.Maelle : ControlRole.Verso;
        var owner=plan.Owner(role);
        var host=menus[0];
        int Ticket(int i)=>100+i*10;
        int Other(int i)=>i==0 ? Ticket(owner.Pc) : Ticket(0);
        string Wind(int i,int op)=>$"W{Ticket(i)}.{Other(i)}.{op} ";
        string Key(int i)=>$"grade.Zone@2.1.1.100.{Ticket(i==0 ? owner.Pc : i)}.{plan.Seat(i,role)}.1.p0";
        var ticks=new int[plan.Count];
        void Arrive(int i,bool choosing,int stamp,char? phase)
        {
            string action=choosing ? $"1 choose:{role}:-:0" : "0 wait:-:-:0";
            string cue=choosing ? ":t1:-" : "";
            player(i).Scene=State.Parse($"Zone@2 B {action} !{(i==0?'H':'G')}:1:{stamp}:ep:aa:00:-:-:-:-{cue} Boss:40:2:0:{i} {role}:50:3:1:2"+
                (phase==null ? "" : $"|4:{phase}:{stamp}:battle.Zone@2.1"));
        }
        Arrive(0,true,29,'p');
        foreach(int i in guests) Arrive(i,i!=guests[^1],30,'p');
        await wait("arrival delay",()=>menus.All(m=>m.Status?.Phase=="script"));
        await Task.Delay(80);
        check(!host.WindupSettings.StartsWith("X4.") && menus.All(m=>m.RoomReady),
            "initializing guest holds battle arrival without disconnecting");
        Arrive(guests[^1],true,31,'p');
        await wait("battle c",()=>host.WindupSettings.StartsWith("X4.29.c "));
        Arrive(0,true,32,'c');
        await wait("battle d",()=>guests.All(i=>menus[i].WindupSettings.Contains(".d ")));
        foreach(var i in guests) Arrive(i,true,33,'d');
        await wait("battle v",()=>host.WindupSettings.StartsWith("X4.32.v "));
        Arrive(0,true,34,'v');
        await wait("battle guest v",()=>guests.All(i=>menus[i].WindupSettings.Contains(".v ")));
        foreach(var i in guests) Arrive(i,true,35,'v');
        await wait("battle r",()=>host.WindupSettings.StartsWith("X4.34.r "));
        Arrive(0,true,36,null);
        await wait("battle guest r",()=>guests.All(i=>menus[i].WindupSettings.Contains(".r ")));
        foreach(var i in guests) Arrive(i,true,37,null);
        int revision=37;
        await wait("battle choice",()=>{
            // The real bridge refreshes each held turn. Repeating a
            // frozen revision would deliberately age out after 250 ms.
            revision++;
            for(int i=0;i<plan.Count;i++) Arrive(i,true,revision,null);
            return menus.All(m=>m.WindupSettings.StartsWith('U')) &&
                guests.All(i=>player(i).Output.Buttons==0x1000);
        });
        check(revision<100,"different initiative clocks allow an equal first turn");
        void Cue(int i,char stage,bool bound=true,char? phase=null)
        {
            int stamp=Ticket(i)+(++ticks[i]);
            bool graded=i==owner.Pc && phase!=null || phase=='v';
            string reaction=graded?"p0":"-";
            string raw=$"Zone@2 B 1 act:{role}:Follow:0 !{(i==0?'H':'G')}:1:{stamp}:ep:aa:00:1:-:1:-:q{plan.Seat(i,role)}:{reaction}:{stage}{Ticket(i)}.{(bound?Other(i):0)} Boss:40:2:0:1 {role}:50:3:1:2";
            player(i).Scene=State.Parse(raw+(phase==null ? "" : $"|5:{phase}:{stamp}:{Key(i)}"));
        }
        Cue(0,'w',false);
        foreach(var i in guests) Cue(i,'w',false);
        await wait("offer",()=>host.WindupSettings.StartsWith(Wind(0,1)) &&
            guests.All(i=>menus[i].WindupSettings.StartsWith(Wind(i,1))));
        Cue(0,'w');
        foreach(var i in guests.SkipLast(1)) Cue(i,'w');
        await Task.Delay(85);
        check(menus.Select((m,i)=>!m.WindupSettings.StartsWith(Wind(i,2))).All(x=>x),
            "no opening releases before the last peer binds its actual clock");
        Cue(guests[^1],'w');
        await wait("open",()=>menus.Select((m,i)=>m.WindupSettings.StartsWith(Wind(i,2))).All(x=>x));
        for(int i=0;i<plan.Count;i++) Cue(i,'a');
        await wait("live QTE",()=>menus.All(m=>m.Status?.Phase=="live"));
        check(menus.All(m=>m.Note.Contains(owner.ToString())),"all endpoints identify the same guest owner");
        var vm=BattleTests.Named(false,false);
        for(int i=0;i<plan.Count;i++)
        {
            var menu=menus[i];
            vm.Globals["lobby"]=$"1000 0123456789abcdef0123456789abcdef 1 {menu.Page} {menu.Role} {menu.MailboxSettings}{menu.Note}\n";
            vm.Globals["expected"]=owner.ToString();
            check(vm.DoString("""
                local a=menu.read("")
                return a and a.defense and a.defense.fixedRoom and a.defense.currentOwner and
                    a.defense.currentOwner:find(expected,1,true)~=nil and a.note:find("RTT")~=nil and
                    not a.note:find("|",1,true)
                """).Boolean,"Lua HUD shows the assigned PC and pad on viewer "+i);
        }
        Cue(owner.Pc,'a',phase:'p');
        await wait("owner QTE",()=>host.WindupSettings.StartsWith('Q'));
        Cue(0,'a',phase:'p');
        var observers=guests.Where(i=>i!=owner.Pc).ToArray();
        if (observers.Length!=0)
        {
            await wait("relay",()=>observers.All(i=>menus[i].WindupSettings.StartsWith('Q') &&
                menus[i].WindupSettings.Contains($".100.{Ticket(i)}.1.p0 ")));
            check(!host.WindupSettings.StartsWith('X'),"guest grade is prepared on each observer before host commit");
            foreach(int i in observers) Cue(i,'a',phase:'p');
        }
        bool Command(int i,char op)=>menus[i].WindupSettings.StartsWith($"X5.{Ticket(i)+ticks[i]}.{op} ");
        await wait("grade c",()=>Command(0,'c'));
        Cue(0,'a',phase:'c');
        await wait("grade d",()=>guests.All(i=>Command(i,'d')));
        foreach(int i in guests) Cue(i,'a',phase:'d');
        await wait("grade v",()=>Command(0,'v'));
        Cue(0,'a',phase:'v');
        await wait("grade guest v",()=>guests.All(i=>Command(i,'v')));
        foreach(int i in guests) Cue(i,'a',phase:'v');
        await wait("grade r",()=>Command(0,'r'));
        check(menus.All(m=>m.Status?.FirstConflict==null),"one guest Perfect committed and verified with distinct peer tickets");
        player(0).Scene=State.Parse(player(0).Scene!.Text.Replace($":{Ticket(0)+ticks[0]}:",":280:"));
        await wait("retire grade",()=>guests.All(i=>Command(i,'r')));
        foreach(int i in guests)
            player(i).Scene=State.Parse(player(i).Scene!.Text.Replace($":{Ticket(i)+ticks[i]}:",":281:"));

        const string enemy="BP_EnemyBattle_Luster_C.0.GO_Luster";
        int start=300;
        int Self(int i)=>start+10*i;
        int Peer(int i)=>Self(i==0 ? owner.Pc : 0);
        string Order(int i,char code)=>$"B{Self(i)}.{Peer(i)}.2.{plan.Seat(i,role)}.1.{code} ";
        void Defend(int i,char phase,bool bound=true,string reaction="-",char? hit=null)
        {
            int stamp=Self(i)+(++ticks[i]);
            string damage=hit==null ? "-" : "-#000";
            string hp=hit==null ? "50.000000" : "40.000000";
            int peer=hit=='p' ? 0 : Peer(i)+30;
            string receipt=hit==null ? "" : $"~{hit},1,{Self(i)+30},{peer}"+
                (hit=='r' ? "" : ",1,1,2,0,100000,0,50.000000,40.000000,0,0,0,0.0")+
                (hit=='p' ? "" : $",2.{plan.Seat(i,role)}.40.000000");
            if (hit!=null) stamp+=30;
            string raw=$"Zone@2 B 2 act:{enemy}:Seq.SEQ_LusterMeleeCombo_Simple:0 !{(i==0?'H':'G')}:1:{stamp}:ep:aa:00:2:2:2:{damage}:s{plan.Seat(i,role)}:{reaction}:{phase}{Self(i)}.{(bound?Peer(i):0)}{receipt} {enemy}:40:2:0:1 {role}:{hp}:3:1:2";
            player(i).Scene=State.Parse(raw);
        }
        async Task Windup()
        {
            for(int i=0;i<plan.Count;i++) Defend(i,'w',false);
            await wait("defense offer",()=>menus.Select((m,i)=>m.WindupSettings.StartsWith($"W{Self(i)}.{Peer(i)}.1 ")).All(x=>x));
            for(int i=0;i<plan.Count;i++) Defend(i,'w');
            await wait("defense start",()=>menus.Select((m,i)=>m.WindupSettings.StartsWith($"W{Self(i)}.{Peer(i)}.2 ")).All(x=>x));
            for(int i=0;i<plan.Count;i++) Defend(i,'a');
            await wait("defending",()=>menus.All(m=>m.Status?.Phase=="live"));
        }
        await Windup();
        check(RoomPlan.Acting(State.Parse(player(0).Scene!.Text.Replace("LusterMeleeCombo_Simple",
            "EnemyAttack5_CloseSide_Luster_2")))==ControlRole.Party,"single camera of Unleash Fury uses Party");
        Defend(owner.Pc,'a',reaction:"p2");
        await wait("host parry",()=>host.WindupSettings.StartsWith(Order(0,'p')));
        Defend(0,'a',reaction:"p2");
        if (observers.Length>0)
        {
            await wait("relay parry",()=>observers.All(i=>menus[i].WindupSettings.StartsWith(Order(i,'p'))));
            check(!menus[owner.Pc].WindupSettings.StartsWith(Order(owner.Pc,'a')),"parry release waits for observers");
            foreach(int i in observers) Defend(i,'a',reaction:"p2");
        }
        await wait("matched parry",()=>menus.Select((m,i)=>m.WindupSettings.StartsWith(Order(i,'a'))).All(x=>x));
        check(true,"all games confirm a guest-owned parry before resuming");

        start=500;
        await Windup();
        Defend(owner.Pc,'a',reaction:"h2",hit:'p');
        await wait("host contact",()=>host.WindupSettings.StartsWith(Order(0,'h')));
        Defend(0,'a',reaction:"h2",hit:'p');
        await wait("relay contact",()=>observers.All(i=>menus[i].WindupSettings.StartsWith(Order(i,'h'))));
        foreach(int i in observers) Defend(i,'a',reaction:"h2",hit:'p');
        string Impact(int i,int op)=>$"I1.{Self(i)+30}.{Peer(i)+30}.{op} H2.{plan.Seat(i,role)}.40.000000 ";
        await wait("guest impact proposed",()=>guests.All(i=>menus[i].WindupSettings.StartsWith(Impact(i,1))));
        foreach(int i in guests.SkipLast(1)) Defend(i,'a',reaction:"h2",hit:'a');
        await Task.Delay(45);
        check(!host.WindupSettings.StartsWith('I'),"impact waits for an acknowledgment on every stream");
        Defend(guests[^1],'a',reaction:"h2",hit:'a');
        await wait("host impact commit",()=>host.WindupSettings.StartsWith(Impact(0,2)));
        Defend(0,'a',reaction:"h2",hit:'r');
        await wait("guest impact commit",()=>guests.All(i=>menus[i].WindupSettings.StartsWith(Impact(i,3))));
        foreach(int i in guests) Defend(i,'a',reaction:"h2",hit:'r');
        await wait("settled impact",()=>menus.All(m=>m.Status?.Phase=="live"));
        check(true,"one HP outcome with each game's own seat and hit clock");
    }
}
