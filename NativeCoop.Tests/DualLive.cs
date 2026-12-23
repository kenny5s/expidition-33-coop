using System.Net;
using NativeCoop;

// Test-only two-game driver. Both games see the same physical desktop.
// Never reserve, sample, or submit pads. The guest accepts ordinary world
// and combat corrections only through the production session and bridge.
internal static class DualLive
{
    sealed class Player(Bridge bridge,bool host,DualMonitor monitor) : IPlayer
    {
        public PadLayout Layout => PadLayout.Pair;
        public PadCheck Check => new(true,0);
        public int NameButtons => 0;
        public string ActivePads => "Local input";
        public void Recheck() { }
        public void Dispose() { }
        string? last;
        long next;
        State? state;
        public (State?, Pads, PadCheck) Capture(long now)
        {
            if (now>=next)
            {
                next=now+20;
                state=bridge.Read(now);
                monitor.Observe(host,state);
                var b=state?.Battle;
                string phase = state==null ? bridge.Status(now) : state.Action is {} action ?
                    $"{state.Context.Split(' ')[2]} {action.Owner} {action.Skill} {action.Effect} {b?.Cue}{b?.Seat} {b?.Opening?.Phase} {b?.Reactions} {b?.Life} hits {b?.Damage.Length/3}" +
                    (b?.Trial is {} trial ? $" trial {trial.Index+1}/{trial.Count}" : "") +
                    (b?.Enemy is {} encounter ? $" enemy {encounter.Key}" : "") +
                    (b?.Hit is {} hit ? $" receipt {hit.Serial} {hit.Phase} {hit.Start}/{hit.Peer} {hit.Evidence}" : "") :
                    state.Outcome is {} end ? $"{state.Context} last turn {end.LastTurn} hits {end.Damage.Length/3}" : state.Context;
                if (state?.Script is {} script) phase+=$" script {script.Serial} {script.Phase} {script.Key}";
                if (phase!=last)
                {
                    last=phase;
                    Console.WriteLine($"{DateTime.UtcNow:HH:mm:ss.fff} {(host ? "Host" : "Guest")} {phase}");
                }
            }
            return (state,default,Check);
        }
        public void Apply(Pads pads,State? correction)
        {
            if (pads!=default) throw new InvalidDataException("Unexpected controller input");
            if (!host && correction!=null) bridge.Correct(correction);
        }
    }

    sealed class Devices(string folder,DualMonitor monitor) : ILobbyDevices
    {
        public Invite? Ticket;
        public string Pads => "Local input";
        public string PasteName() => "Local";
        public IPlayer Reserve(bool host,PadLayout layout) => new Player(new Bridge(folder),host,monitor);
        public IPEndPoint Bind() => new(IPAddress.Loopback,0);
        public void Copy(Invite invite) => Ticket=invite;
        public Invite Paste() => Ticket!=null && IPAddress.IsLoopback(Ticket.Endpoint.Address)
            ? Ticket : throw new InvalidDataException("Local invitations only.");
    }

    internal static bool GuestLoadIssued(string folder,string id,int epoch=1)
    {
        // Observe an entire old or new order without interfering with atomic
        // replacement by the companion. A busy mailbox is not load evidence.
        try
        {
            using var file=File.Open(Path.Combine(folder,"campaign.txt"),FileMode.Open,FileAccess.Read,
                FileShare.ReadWrite|FileShare.Delete);
            if (file.Length is <1 or >128) return false;
            Span<byte> bytes=stackalloc byte[(int)file.Length];
            file.ReadExactly(bytes);
            return System.Text.Encoding.ASCII.GetString(bytes)==$"{id} join load {epoch} 0\n";
        }
        catch (IOException) { return false; }
    }

    public static async Task Run(string root,string prior,NetworkSimulation? simulation,bool solo=false)
    {
        root=CampaignFiles.Ordinary(root);
        prior=CampaignFiles.Ordinary(prior);
        if (Directory.GetParent(root)?.Name!="DualRuns" || Directory.EnumerateFileSystemEntries(root).Any() ||
            Directory.GetParent(prior)?.Name!="Campaigns" || !Path.GetFileName(prior).StartsWith("host-") ||
            !Guid.TryParseExact(Path.GetFileName(prior)[5..],"N",out _))
            throw new InvalidDataException("Expected new dual test folder and existing private host campaign.");
        var saves=CampaignFiles.Ordinary(Path.Combine(prior,"Saved","SaveGames"));
        var profile=Directory.EnumerateDirectories(saves).Where(p=>Path.GetFileName(p).Length==17).Single();
        var source=CampaignFiles.Ordinary(Path.Combine(profile,Checkpoint.FileName(0)));
        string file(string name) => Path.Combine(root,name);
        using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(5));
        var token=deadline.Token;
        async Task Pause()
        {
            if (File.Exists(file("stop"))) throw new OperationCanceledException("Test stopped");
            await Task.Delay(75,token);
        }
        string hf=Directory.CreateDirectory(file("host-mail")).FullName;
        string gf=Directory.CreateDirectory(file("join-mail")).FullName;
        var hm=new MenuMailbox(hf);
        var gm=new MenuMailbox(gf);
        string account=Path.GetFileName(profile);
        if (solo)
        {
            // Seed a disposable last-host reference. Never point a test at
            // real continuation metadata or run a game in the source folder.
            var seed=Guid.NewGuid().ToString("N");
            await CampaignGame.Prepare(root,hf,seed,null,"host",source,token);
            CampaignFiles.Publish(root,"last-"+account+".txt",System.Text.Encoding.ASCII.GetBytes(seed+" 0"));
        }
        var hc=await CampaignGame.Prepare(root,hf,hm.Id,null,solo?"solo":"host",solo?null:source,token);
        var gc=await CampaignGame.Prepare(root,gf,gm.Id,null,"join",null,token);
        CampaignFiles.Publish(root,"prepared",System.Text.Encoding.ASCII.GetBytes($"{hm.Id} {gm.Id}"));
        while (!File.Exists(file("play"))) await Pause();
        if (solo)
        {
            if (hc.Backup==null || !CampaignArchive.Verify(hc.Backup,"multi",account,0).Encode()
                .SequenceEqual(CampaignFiles.Read(profile,0).Encode()))
                throw new InvalidDataException("Unexpected private solo backup");
            while (true)
            {
                hm.PublishSolo(DateTimeOffset.UtcNow.ToUnixTimeSeconds());
                if (!hc.Started && hc.Isolated) hc.Begin(1,null);
                if (hc.Started && hc.Loaded(1)) break;
                await Pause();
            }
            if (!CampaignArchive.Verify(hc.Backup,"multi",account,0).Encode().SequenceEqual(CampaignFiles.Read(profile,0).Encode()) ||
                File.ReadAllText(file("last-"+account+".txt"))!=hm.Id+" 0")
                throw new InvalidDataException("Private solo continuation mismatch");
            Console.WriteLine("PASS Isolated solo load, verified backup and new host continuation.");
            return;
        }
        var monitor=new DualMonitor(text => Console.WriteLine($"{DateTime.UtcNow:HH:mm:ss.fff} {text}"));
        var hd=new Devices(hf,monitor);
        var gd=new Devices(gf,monitor);
        var build=CampaignGame.BuildId(Guid.ParseExact(hm.Id,"N").ToByteArray());
        string mode=File.ReadAllText(file("play"));
        // Reproduce trial seven's native jump draw across the observed turn range.
        uint? replaySeed=mode is "cruler" or "cruler-guest" ? 34862u : null;
        if (replaySeed!=null) Console.WriteLine("Fixed replay seed 0000882E for Cruler");
        await using var h=new Lobby(hd,build,hc,replaySeed:replaySeed);
        if (simulation != null) Console.WriteLine(simulation);
        await using var g=new Lobby(gd,build,gc,simulation);
        async Task Choose(Lobby lobby,params string[] actions)
        {
            foreach (var action in actions) await lobby.Choose(action);
        }
        string previous="";
        async Task Pump()
        {
            await h.Advance();
            await g.Advance();
            long now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            hm.Publish(now,h);
            gm.Publish(now,g);
            var phase=$"{h.Page} {h.Status?.Phase} / {g.Page} {g.Status?.Phase}";
            if (previous!=phase)
            {
                Console.WriteLine($"{DateTime.UtcNow:HH:mm:ss.fff} {phase} {h.Note} / {g.Note}");
                previous=phase;
            }
            await Pause();
        }
        // Each game must independently identify the newly created profile.
        bool room=mode is "room-guest" or "room-full";
        bool guestOwner=room || mode is "guest-owner" or "defense-guest" or "cruler-guest";
        bool defense=mode is "defense-host" or "defense-guest" or "cruler" or "cruler-guest";
        if (room)
        {
            await Choose(h,"multi","controllers","room","size","size","size","size","reserve","roomoptions");
            foreach(var role in Enum.GetValues<ControlRole>().Skip(1))
            {
                await Choose(h,"nextrole");
                if (role is ControlRole.Maelle or ControlRole.Sciel or ControlRole.Verso or ControlRole.Monoco)
                    await Choose(h,"nextowner");
            }
        }
        else await Choose(h,"multi","host","pair","players","slots","slot2","back");
        if (mode=="inventory") await Choose(h,"heroes","policy","restrict","back","back");
        if (guestOwner && defense)
            await Choose(h,"slots","slot1","slot2","slot3","back");
        else if (guestOwner && !room)
            await Choose(h,"heroes","nextHero","nextHero","nextHero","nextHero","nextPad","nextPad","back");
        await Choose(h,"back");
        if (defense && guestOwner) await Choose(h,"defense","one","seat2");
        while (!hc.Isolated || !gc.Isolated)
        {
            var now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            hm.Publish(now,h);
            File.WriteAllText(Path.Combine(gf,"lobby.txt"),$"{now} {gm.Id} 0 p2 join Confirming private guest\n");
            await Pause();
        }
        Console.WriteLine("Both private profiles verified.");
        string PrivateSave(CampaignGame game) =>
            Directory.EnumerateDirectories(CampaignFiles.Ordinary(Path.Combine(game.UserDir,"Saved","SaveGames")))
                .Where(p=>Path.GetFileName(p).Length==17).Single();
        var expected=CampaignFiles.Read(PrivateSave(hc),0).Encode();
        string destination=PrivateSave(gc);
        if (File.Exists(Path.Combine(destination,Checkpoint.FileName(0))))
            throw new InvalidDataException("Expected an empty guest slot before joining.");
        bool installed=false,checkedReload=false;
        await Choose(h,"open","copy");
        gd.Ticket=hd.Ticket;
        await Choose(g,"multi","join","paste","connect");
        while (h.Page!="campaignhost" || g.Page!="campaignjoin")
        {
            await Pump();
            if (h.Page is "p1" or "roomhost" || g.Page is "p2" or "roomjoin") throw new IOException("Loopback handshake failed.");
        }
        if (room)
        {
            while (!hc.Started && h.Page=="campaignhost" && g.Page=="campaignjoin") await Pump();
            Console.WriteLine("PASS Campaign room enrollment and private profile receipts.");
        }
        if (!hc.Started) throw new InvalidDataException("Campaign did not automatically start the host checkpoint.");
        string assignments=room ? "R=111.111121/" : mode=="inventory" ? "R!111/" : guestOwner ? defense ? "R222/" : "R111.000020/" : "R111/";
        if (!h.RosterSettings.StartsWith(assignments,StringComparison.Ordinal) || !g.RosterSettings.StartsWith(assignments,StringComparison.Ordinal) ||
            !room && h.RosterSettings!=g.RosterSettings)
            throw new InvalidDataException("Private assignment mismatch");
        Console.WriteLine(guestOwner ? defense ? "PASS P2 defends all." : "PASS Only Verso assigned to P2." : "PASS All three slots assigned to P1.");
        int lastSkip=0;
        void SkipIfAgreed()
        {
            if (h.Status?.Phase!="live" || g.Status?.Phase!="live" ||
                monitor.Choice is not {} choice || choice.Round<=lastSkip || choice.Round>32 ||
                choice.MapKey!="Level_Side_CleasTower@1" || choice.Battle?.Encounter!=1) return;
            string key=$"{choice.Round} {choice.Action!.Owner}";
            foreach (var dir in new[]{hf,gf})
            {
                string path=Path.Combine(dir,"choice-ready.txt");
                try { if (!File.Exists(path) || File.ReadAllText(path)!=key) return; }
                catch (IOException) { return; }
            }
            lastSkip=choice.Round;
            Console.WriteLine($"Test host approves skip {key}");
            foreach (var dir in new[]{hf,gf})
                CampaignFiles.Publish(dir,"choice-skip.txt",System.Text.Encoding.ASCII.GetBytes(key));
        }
        (int Turn,int HostHits,int GuestHits)? mismatch=null;
        long changedAt=0;
        deadline.CancelAfter(Timeout.Infinite);
        try
        {
            while (!File.Exists(file("stop")))
            {
                await Pump();
                if (h.Page!="campaignhost" || g.Page!="campaignjoin") throw new IOException("Loopback disconnected.");
                if (!installed && GuestLoadIssued(gf,gm.Id))
                {
                    if (!CampaignFiles.Read(destination,0).Encode().SequenceEqual(expected))
                        throw new InvalidDataException("Downloaded guest slot or index differs from the host.");
                    installed=true;
                    Console.WriteLine("PASS Automatic guest download matched both private host files.");
                }
                if (installed && !checkedReload && GuestLoadIssued(gf,gm.Id,2))
                {
                    // Re-read both files on disk at the guest load order. The
                    // host can autosave again before the games are closed.
                    var receipt=Checkpoint.Receipt(CampaignFiles.Read(destination,0).Encode());
                    CampaignFiles.Publish(root,"guest-reload.txt",System.Text.Encoding.ASCII.GetBytes($"LOAD 2 {receipt}"));
                    checkedReload=true;
                    Console.WriteLine("Observed both guest files at the second load order.");
                }
                if (!installed && (h.Status?.Phase=="live" || g.Status?.Phase=="live"))
                    throw new InvalidDataException("Gameplay resumed before verification of the initial download.");
                if (mode=="room-full" && installed)
                {
                    var detail=monitor.DifferentDamage;
                    if (detail!=mismatch) (mismatch,changedAt)=(detail,Environment.TickCount64);
                    else if (detail is {} d && Environment.TickCount64-changedAt>3000)
                        throw new InvalidDataException($"Different damage history at turn {d.Turn}, host {d.HostHits} hits and guest {d.GuestHits}.");
                }
                if ((defense || mode=="room-full") && installed) SkipIfAgreed();
            }
        }
        finally
        {
            Console.WriteLine(monitor.Confirmed == 0 ? "Inconclusive. No complete enemy hit handshake observed." :
                $"Verified enemy hit handshakes {monitor.Confirmed}. Check both traces for full fight agreement.");
        }
    }
}
