using NativeCoop;

internal static class TrialReportTests
{
    static string Report(bool host,byte pin=1,bool skipReturn=false) => Recording(host,pin,skipReturn).Text();

    static CampaignReport Recording(bool host,byte pin=1,bool skipReturn=false)
    {
        var report=new CampaignReport(host,new byte[32],PadLayout.Pair,[pin]);
        int serial=0;
        const string map="Level_Side_CleasTower@1";
        void Observe(State a,State b,bool synced,bool approved)
        {
            var link=new LinkStatus(synced ? "live" : "script",host ? 120 : 145);
            report.Observe(link,host?a:b,host?b:a,synced,approved,serial,true);
        }
        State World(int epoch,string suffix="",string result="")=>State.Parse(
            $"Level_Side_CleasTower@{epoch} W Hero 0 0 0 0 0 0 0 0{result} +50"+suffix);
        void Verify(string kind,string detail,int epoch=1)
        {
            var s=World(epoch,$"|{++serial}:v:50:{kind}.Level_Side_CleasTower@{epoch}.{detail}");
            Observe(s,s,false,false);
        }
        report.Loaded(1,new string('A',64));
        Verify("map","arrive");
        Observe(World(1),World(1),true,true);
        Verify("tower","1.0.25");
        Verify("battle","1");
        Observe(EncounterTests.Host,EncounterTests.Guest,true,true);
        Verify("pick","1.1.2.5.FollowUp.1");
        Verify("grade","1.1.10.12.2.1.p0");
        State Defense(bool left)=>State.Parse(
            $"{map} B 2 act:Boss:Hit:0 !{(left?'H':'G')}:1:150:ep:aa:00:2:2:2:-:s2:p2:a{(left?"100.110":"110.100")} Boss:20:0:0:0 Verso:60:3:1:1");
        // Both games can advance directly to the next camera before the
        // launcher sees another live sample. Retain the agreed reaction once.
        Observe(Defense(true),State.Parse(Defense(false).Wire.Replace("p2:","d2:")),false,false);
        Observe(Defense(true),Defense(false),false,false);
        Observe(Defense(true),Defense(false),false,false);
        Verify("verdict","1.3.1");
        Verify("rewards","1");
        Verify("result","1.1");
        Verify("towerexit","1.0.25.1");
        if (skipReturn) return report;
        var returned=World(1,result:" !1:3:010:1");
        Observe(returned,returned,true,true);
        report.Loaded(2,new string('B',64));
        Verify("travel","Level_Side_CleasTower.Level.SpawnPoint.Generic.Dynamic");
        Verify("map","arrive",2);
        Observe(World(2),World(2),true,true);
        return report;
    }

    static void LocalChecks(string root, Action<bool,string> check)
    {
        string Dir(string name)=>Directory.CreateDirectory(Path.Combine(root,name)).FullName;
        string game=Dir("Steam"),normal=Path.Combine(root,"Missing","SaveGames");
        string view=Dir("LocalPlay"),sandfall=Dir("LocalPlay/Sandfall");
        string slot=Path.Combine(normal,"EXPEDITION_0.sav");
        string exe=Path.Combine(game,"game.exe");
        File.WriteAllText(exe,"fixture");
        TrialAudit Begin()=>new(game,normal,view);
        void Reject(Action action,string message)
        {
            try { action(); }
            catch (InvalidDataException) { check(true,message); return; }
            throw new Exception(message);
        }
        var first=Begin();
        first.CheckRestored();
        Directory.CreateDirectory(normal);
        File.WriteAllText(slot,"fixture");
        Reject(first.CheckRestored,"a normal save tree appeared during a private session");
        var audit=Begin();
        using (File.Open(slot,FileMode.Open,FileAccess.ReadWrite,FileShare.None))
            audit.CheckRestored();
        check(true,"normal saves stay unopened while checking metadata");
        File.SetLastWriteTimeUtc(slot,File.GetLastWriteTimeUtc(slot).AddMinutes(2));
        Reject(audit.CheckRestored,"normal save timestamp changed");
        audit=Begin();
        File.AppendAllText(exe,"update");
        Reject(audit.CheckRestored,"installed game changed");
        audit=Begin();
        var content=Directory.CreateDirectory(Path.Combine(sandfall,"Content"));
        Reject(audit.CheckRestored,"private Content is still attached");
        content.Delete();

        foreach (var layout in new[]{PadLayout.Pair,PadLayout.TwoHost,PadLayout.TwoGuest})
        {
            var trial=TrialAudit.DefaultPlan(layout);
            check(trial.Count==2 && trial.Owner(ControlRole.Verso)==new ControllerId(1,0) &&
                trial.Owner(ControlRole.Party)==new ControllerId(0,0),"trial assigns guest Verso and host Party "+layout.Code);
        }
        var plan=TrialAudit.DefaultPlan(PadLayout.Pair);
        var button=new RemotePlay.PadState(0x1000,0,0,0,0,0,0);
        var player=new Fake(null,default);
        string Run(bool host,byte pin=1)
        {
            string userDir=Dir(Guid.NewGuid().ToString("N"));
            var capture=Recording(host,pin);
            capture.Save(userDir);
            var audit=Begin();
            string Result()=>audit.Result(userDir,host,true);
            Reject(()=>Result(),"no comparison code without a room");
            audit.Enrolled(plan,capture,player);
            audit.Inputs.Observe(true,button,1);
            audit.Inputs.Observe(true,default,1);
            audit.Inputs.Observe(false,button,1);
            audit.Inputs.Observe(true,button,1);
            Reject(()=>Result(),"no code on held input across focus loss");
            audit.Inputs.Observe(true,default,1);
            audit.Inputs.Observe(true,button,1);
            Reject(()=>audit.Result(userDir,host,false),"no code on abnormal exit");
            var outcome=Result();
            check(!outcome.Contains(root) && !outcome.Contains("EXPEDITION") &&
                outcome.Contains("RTT samples"),"trial summary omits paths and includes latency");
            var path=Path.Combine(userDir,"trial.txt");
            Reject(()=>TrialCheck.LocalResult(path,host,new RoomPlan(3,PadLayout.Pair),capture.Text()),
                "larger rooms cannot certify a two-PC trial");
            Reject(()=>TrialCheck.LocalResult(path,host,new RoomPlan(2,PadLayout.TwoHost),capture.Text()),
                "controller layout replaced after play");
            string Code(string result)=>result.Split('\n').Single(s=>s.StartsWith("Trial comparison code "));
            check(Code(outcome)!=Code(TrialCheck.LocalResult(path,host,plan.Cycle(ControlRole.Party),capture.Text())),
                "trial comparison includes controller assignments");
            File.WriteAllText(path,Report(host,17));
            Reject(()=>Result(),"another session's report cannot replace the recorded one");
            File.WriteAllText(path,capture.Text());
            audit.Enrolled(plan,capture,player);
            Reject(()=>Result(),"ambiguous enrollment cannot issue a comparison code");
            return Code(outcome);
        }
        string hostCode=Run(true);
        check(hostCode==Run(false) && hostCode!=Run(false,2),
            "one code for both sides despite different local RTTs, distinct across sessions");
    }

    internal static void Run(Action<bool,string> check)
    {
        var root=Directory.CreateTempSubdirectory("coop-report-");
        try
        {
            string host=Path.Combine(root.FullName,"host.txt"),guest=Path.Combine(root.FullName,"guest.txt");
            int Compare(string a,string b,bool full=true)
            {
                File.WriteAllText(host,a);
                File.WriteAllText(guest,b);
                return TrialCheck.Compare(host,guest,full);
            }
            LocalChecks(root.FullName,check);
            var left=Report(true);
            var right=Report(false);
            check(Compare(left,right)==2 && !left.Contains("Verso") && !left.Contains("Tower@") && !left.Contains("FollowUp"),
                "full trial report confirms choices, guest grade, defense, return and fresh control without actor names");
            check(left.Split('\n').Count(s=>s.StartsWith("DEFENSE "))==1 &&
                right.Split('\n').Count(s=>s.StartsWith("DEFENSE "))==1,
                "one reciprocal reaction during standby, ignoring disagreements and repeated reports");
            string Legacy(string s)=>string.Join('\n',s.Replace("trial 2","trial 1").Split('\n').Where(l=>!l.StartsWith("SESSION ")));
            check(Compare(Legacy(left),Legacy(right),false)==2,"legacy campaign download reports remain readable");
            void Reject(string a,string b,string label,bool full=true)
            {
                try { Compare(a,b,full); }
                catch(InvalidDataException) { check(true,label); return; }
                throw new Exception(label);
            }
            Reject(left,Report(false,2),"another session cannot certify the same host save",false);
            Reject(Legacy(left),Legacy(right),"legacy reports cannot certify a full trial");
            Reject(Report(true,skipReturn:true),Report(false,skipReturn:true),"a partial real-time recording cannot confirm return");
            foreach(var (rule,before,after) in new (string,string,string)[]{
                ("broken event order","EVENT 3","EVENT 4"),("host-only grade","grade guest","grade host"),
                ("missed QTE","grade guest p","grade guest m"),("different stats","equal ","different "),
                ("missing arrival","EVENT 1 map","EVENT 1 menu"),("wrong controller"," P2 "," P3 "),
                ("missing defense","DEFENSE","UNKNOWN"),("wrong encounter","DEFENSE 1 1","DEFENSE 1 2"),
                ("missing victory","verdict","menu"),("no reward","rewards","menu"),
                ("missing tower exit","towerexit","menu"),("wrong result","RETURN 1 1 3 1","RETURN 1 1 3 2"),
                ("stale control","CONTROL 2","CONTROL 1"),("reported conflict","CONFLICT none observed","CONFLICT after load 1"),
                ("incorrect event totals","verified-through 11","verified-through 12"),("no RTT samples","RTT samples ","RTT samples 0")})
            {
                check(left.Contains(before),"fixture covers "+rule);
                Reject(left.Replace(before,after),right.Replace(before,after),"matching incomplete reports reject "+rule);
            }
            foreach (var map in left.Split('\n').Where(s=>s.Contains(" map ")))
            {
                var wrong=map[..^1]+(map[^1]=='1'?'0':'1');
                Reject(left.Replace(map,wrong),right.Replace(map,wrong),"wrong tower world in matching reports");
            }
            var travel=left.Split('\n').Single(s=>s.StartsWith("EVENT 10 travel "));
            string WrongTravel(string text) => text.Replace(travel,"EVENT 10 travel "+new string('0',64));
            Reject(WrongTravel(left),WrongTravel(right),"mismatched destination even if both reports agree");
            foreach(var detail in new[]{"EVENT 4","CHOICE","DEFENSE","RETURN"})
            {
                var line=right.Split('\n').Single(s=>s.StartsWith(detail+" "));
                var changed=line[..^1]+(line[^1]=='0'?'1':'0');
                Reject(left,right.Replace(line,changed),"mismatched trial fingerprint at "+detail);
            }
        }
        finally { root.Delete(true); }
    }
}
