using System.Buffers.Binary;
using System.Net;
using NativeCoop;
using MoonSharp.Interpreter;
using RemotePlay;

internal static partial class CampaignTests
{
    static Checkpoint Sample(int seed)
    {
        byte[] save = new byte[216228], index = new byte[14248];
        var random = new Random(seed);
        random.NextBytes(save);
        random.NextBytes(index);
        return new(0, save, index);
    }

    sealed class Game(bool host, string path) : ICampaignGame
    {
        public bool Host => host;
        public volatile bool RequestedFlag;
        public bool Requested => RequestedFlag;
        public volatile int LoadedId, Begun;
        public async Task<Checkpoint> Capture(CancellationToken ct)
        {
            if (!Host) throw new Exception("Guest read a checkpoint");
            RequestedFlag = false;
            return await CampaignFiles.Stable(path, 0, ct);
        }
        public void Begin(int epoch, Checkpoint? received)
        {
            if (Host != (received == null) || epoch != Begun + 1) throw new Exception("Wrong load direction or duplicate");
            if (received != null) CampaignFiles.Install(path, received);
            Begun = epoch;
        }
        public bool Loaded(int epoch) => LoadedId == epoch;
    }

    // The sender may advance twice between writes. In particular, a new
    // checkpoint header can be the first report of the previous host load.
    static async Task CombinedAcknowledgment(string host, string guest, Action<bool,string> check)
    {
        using var timeout = new CancellationTokenSource(5000);
        var ct = timeout.Token;
        var h = new Game(true, host) { RequestedFlag = true };
        var g = new Game(false, guest) { LoadedId = 1 };
        var a = new CampaignLink(h);
        var b = new CampaignLink(g);
        void Tick(CampaignLink link) => link.Advance(Environment.TickCount64, ct);
        async Task Send(CampaignLink from, CampaignLink to)
        {
            using var bytes = new MemoryStream();
            await from.Write(bytes, ct);
            bytes.Position = 0;
            await to.Read(bytes, ct);
            Tick(to);
        }
        Tick(a);
        while (!a.Sending) { await Task.Delay(5, ct); Tick(a); }
        while (a.Sending) await Send(a, b);
        h.LoadedId = 1;
        await Send(b, a);
        check(a.Ready && !b.Ready, "host can finish before guest receives host confirmation");
        h.RequestedFlag = true;
        Tick(a);
        await Send(a, b);
        check(b.Epoch == 2 && !b.Ready && g.Begun == 1, "combined acknowledgment opens next epoch without arming it");
        while (!a.Sending) { await Task.Delay(5, ct); Tick(a); }
        while (a.Sending) await Send(a, b);
        check(g.Begun == 2 && !b.Ready, "guest installs the second checkpoint exactly once");
        h.LoadedId = g.LoadedId = 2;
        Tick(b);
        await Send(b, a);
        await Send(a, b);
        check(a.Ready && b.Ready, "combined acknowledgment recovers after both new confirmations");
    }

    internal static async Task Run(Action<bool,string> check)
    {
        var folder = Path.Combine(Path.GetTempPath(), "coop-save-" + Guid.NewGuid().ToString("N"));
        string host = Directory.CreateDirectory(Path.Combine(folder, "Host")).FullName;
        string guest = Directory.CreateDirectory(Path.Combine(folder, "Guest")).FullName;
        string normal = Directory.CreateDirectory(Path.Combine(folder, "Normal")).FullName;
        var checkpoint = Sample(10);
        foreach (var role in new[] { "host", "join" })
        foreach (bool isolated in new[] { false, true })
        {
            var lua = new Script();
            lua.Globals["role"] = role;
            lua.Globals["campaign"] = lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Bridge", "campaign.lua")));
            lua.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "CampaignFixture.lua")));
            try { lua.Call(lua.Globals["testCampaign"], isolated); }
            catch (ScriptRuntimeException e) { throw new Exception(e.DecoratedMessage, e); }
            check(true, $"game-side {role} isolation={isolated} gates requests, world transitions and reloads");
        }
        foreach (bool wrongIndex in new[] {false,true})
        {
            var vm=new Script();
            vm.Globals["role"]="host";
            vm.Globals["campaign"]=vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"Bridge","campaign.lua")));
            vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"CampaignFixture.lua")));
            vm.Call(vm.Globals["testPrivateSolo"],wrongIndex);
            check(true,wrongIndex ? "private solo rejects a mismatched selected slot before loading" :
                "private solo loads once without arming multiplayer or installing a reload hook");
        }
        const string account = "76561000000000001";
        string source = Directory.CreateDirectory(Path.Combine(normal, account)).FullName;
        CampaignFiles.Install(source, checkpoint);
        var selected = Path.Combine(source, "EXPEDITION_0.sav");
        var first = await Launcher.BackupSingleplayer(normal, folder, selected, account, default);
        var next = Sample(12);
        CampaignFiles.Install(source, next);
        var second = await Launcher.BackupSingleplayer(normal, folder, selected, null, default);
        check(first != second && Directory.GetFiles(first).Length == 2 &&
            CampaignFiles.Read(first, 0).Encode().SequenceEqual(checkpoint.Encode()) &&
            CampaignFiles.Read(second, 0).Encode().SequenceEqual(next.Encode()) &&
            CampaignFiles.Read(source, 0).Encode().SequenceEqual(next.Encode()),
            "singleplayer preserves separate verified snapshots and leaves native progress alone");
        async Task RejectBackup(string file, string parent, string active, string reason)
        {
            try { await Launcher.BackupSingleplayer(normal, parent, file, active, default); }
            catch (InvalidDataException) { check(true, reason); return; }
            throw new Exception(reason);
        }
        await RejectBackup(selected, folder, "76561000000000002", "reject another active Steam profile");
        await RejectBackup(selected, source, account, "never back up into the normal save tree");
        await RejectBackup(Path.Combine(first, "EXPEDITION_0.sav"), folder, account, "reject a private copy as a normal save");
        await RejectBackup(Path.Combine(source, CampaignFiles.Index), folder, account, "reject a save index as a playable slot");
        var start = Launcher.OverlayCommand("Launch", folder);
        check(!start.ArgumentList.Contains("-UserDir"), "singleplayer launches without a campaign directory");
        CampaignFiles.Install(source, checkpoint);
        var root = Path.Combine(folder, "Campaigns");
        var view = Path.Combine(folder, "local game", "LocalPlay");
        var bin = Directory.CreateDirectory(Path.Combine(view, "Sandfall", "Binaries", "Win64")).FullName;
        string exe = Path.Combine(bin, "SandFall-Win64-Shipping.exe");
        File.WriteAllText(exe, "private fixture");
        foreach (string role in new[] { "host", "join" })
        {
            var runFolder = Path.Combine(folder, "local game", "Campaigns", role + "-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(Path.Combine(runFolder, "Saved"));
            var processInfo = Launcher.RuntimeCommand(view, runFolder);
            check(processInfo.FileName == exe && !processInfo.UseShellExecute && processInfo.WorkingDirectory == runFolder &&
                processInfo.Arguments == $"-UserDir=\"{runFolder}\" -multiprocess" &&
                processInfo.Environment["SteamAppId"] == "1903340" && processInfo.Environment["SteamGameId"] == "1903340",
                "launch the private executable with a fresh " + role + " profile");
        }
        foreach (string badProfile in new[] { source, Path.Combine(folder, "local game", "Campaigns", "host-invalid"), Path.Combine(folder, "host-" + Guid.NewGuid().ToString("N")) })
        {
            try { Launcher.RuntimeCommand(view, badProfile); throw new Exception("non-campaign launch"); }
            catch (InvalidDataException) { check(true, "reject non-campaign user directory"); }
        }
        foreach (string action in new[] { "Prepare", "Mount", "Unmount" })
            check(Launcher.OverlayCommand(action, view, localRuntime: true).ArgumentList.Contains("-LocalRuntime") &&
                !Launcher.OverlayCommand(action, view).ArgumentList.Contains("-LocalRuntime"), "explicit private runtime for " + action);
        var privateRoot = Path.Combine(folder, "ZeroUser");
        async Task<(CampaignGame Game,string Path,string Id,string Box)> Unreported(string role, string? chosen)
        {
            string key = Guid.NewGuid().ToString("N");
            var box = Directory.CreateDirectory(Path.Combine(folder, "box-" + key)).FullName;
            var run = await CampaignGame.Prepare(privateRoot,box,key,null,role,chosen,default);
            File.WriteAllText(Path.Combine(box,"campaign-status.txt"),key+" isolated 0\n");
            return (run,Path.Combine(run.UserDir,"Saved","SaveGames",account),key,box);
        }
        var zeroHost = await Unreported("host",selected);
        check(!zeroHost.Game.Isolated,"Steam account unavailable: an imported slot and index cannot establish identity");
        File.WriteAllText(Path.Combine(zeroHost.Path,"EnhancedInputUserSettings.sav"),"from game");
        check(zeroHost.Game.Isolated,"Steam account unavailable: title screen confirmed the selected private host profile");
        zeroHost.Game.Connected();
        zeroHost.Game.Begin(1,null);
        File.WriteAllText(Path.Combine(zeroHost.Box,"campaign-status.txt"),zeroHost.Id+" loaded 1\n");
        check(zeroHost.Game.Loaded(1),"verified host can continue its campaign");
        var continued = await Unreported("host",null);
        check(!continued.Game.Isolated,"continued host needs a fresh title screen confirmation");
        var wrong = Directory.CreateDirectory(Path.Combine(Path.GetDirectoryName(continued.Path)!,"76561000000000002"));
        File.WriteAllText(Path.Combine(wrong.FullName,"EnhancedInputUserSettings.sav"),"wrong profile");
        check(!continued.Game.Isolated,"unreported Steam ID cannot connect to another profile's campaign");
        Reject(continued.Game.Connected,"a profile change during the handshake blocks automatic sharing");
        File.WriteAllText(Path.Combine(privateRoot,"last-76561000000000002.txt"),"unrelated");
        bool ambiguous = false;
        try { await Unreported("host",null); } catch (InvalidDataException) { ambiguous=true; }
        check(ambiguous,"no automatic selection among multiple host campaigns without a Steam ID");
        var zeroGuest = await Unreported("join",null);
        check(!zeroGuest.Game.Isolated && !Directory.Exists(zeroGuest.Path),"a fresh guest never guesses a Steam profile");
        Directory.CreateDirectory(zeroGuest.Path);
        File.WriteAllText(Path.Combine(zeroGuest.Path,"EnhancedInputUserSettings.sav"),"from game");
        check(zeroGuest.Game.Isolated,"guest accepts the game's sole private profile");
        zeroGuest.Game.Connected();
        check(!zeroGuest.Game.Requested && !zeroGuest.Game.Started,"a guest never requests a local save when joining");
        zeroGuest.Game.Begin(1,checkpoint);
        File.WriteAllText(Path.Combine(zeroGuest.Box,"campaign-status.txt"),zeroGuest.Id+" ready 1\n");
        check(!zeroGuest.Game.Loaded(1) && CampaignFiles.Read(zeroGuest.Path,0).Encode().SequenceEqual(checkpoint.Encode()) &&
            !File.Exists(Path.Combine(Path.GetDirectoryName(zeroGuest.Path)!,"EXPEDITION_0.sav")),
            "only the confirmed private profile receives the guest checkpoint");
        var hostId = Guid.NewGuid().ToString("N");
        var copy = await CampaignGame.Prepare(root, host, hostId, account, "host",
            Path.Combine(source, "EXPEDITION_0.sav"), default);
        string local = Path.Combine(copy.UserDir, "Saved", "SaveGames", account);
        check(!copy.Isolated && !copy.Requested && !copy.Started, "import alone does not start a transfer");
        File.WriteAllText(Path.Combine(host,"campaign-status.txt"), hostId+" isolated 0\n");
        Reject(copy.Connected,"the Steam account alone cannot confirm the profile used by the game");
        File.WriteAllText(Path.Combine(local,"EnhancedInputUserSettings.sav"),"from game");
        Reject(()=>copy.Capture(default),"an isolated host cannot capture a checkpoint before connecting");
        copy.Connected();
        Reject(copy.Connected,"a repeated handshake cannot cause a second initial transfer");
        check(copy.Requested && copy.Isolated && (await copy.Capture(default)).Encode().SequenceEqual(checkpoint.Encode()),
            "host reads only the selected private campaign copy");
        copy.Begin(1,null);
        File.WriteAllText(Path.Combine(host,"campaign-status.txt"),hostId+" loaded 1\n");
        check(copy.Loaded(1), "host stores a continuation after confirmation");
        CampaignFiles.Install(local, Sample(17));
        var resumed = await CampaignGame.Prepare(root, host, Guid.NewGuid().ToString("N"), account, "host", null, default);
        check(CampaignFiles.Read(Path.Combine(resumed.UserDir,"Saved","SaveGames",account),0).Encode().SequenceEqual(Sample(17).Encode()) &&
            CampaignFiles.Read(source,0).Encode().SequenceEqual(checkpoint.Encode()), "continue uses private host progress and preserves import");
        check(resumed.Backup==null && copy.Backup!=null &&
            CampaignArchive.Verify(copy.Backup,"solo",account,0).Encode().SequenceEqual(checkpoint.Encode()),
            "first import archives the exact source pair and reopening in multiplayer preserves it");
        var beforeLaunch=File.ReadAllText(Path.Combine(root,"last-"+account+".txt"));
        var abandoned=await CampaignGame.Prepare(root,host,Guid.NewGuid().ToString("N"),account,"solo",null,default);
        check(abandoned.Backup!=null && !abandoned.Isolated && !abandoned.Loaded(1) &&
            File.ReadAllText(Path.Combine(root,"last-"+account+".txt"))==beforeLaunch,
            "an interrupted private solo launch preserves the last confirmed host reference");
        var soloId=Guid.NewGuid().ToString("N");
        var solo=await CampaignGame.Prepare(root,host,soloId,account,"solo",null,default);
        var soloPath=Path.Combine(solo.UserDir,"Saved","SaveGames",account);
        var soloArchive=solo.Backup!;
        check(solo.Solo && CampaignArchive.Verify(soloArchive,"multi",account,0).Encode().SequenceEqual(Sample(17).Encode()) &&
            CampaignFiles.Read(soloPath,0).Encode().SequenceEqual(Sample(17).Encode()) && abandoned.Backup!=soloArchive,
            "retry stages a new private solo image and preserves prior multiplayer backups");
        File.WriteAllText(Path.Combine(host,"campaign-status.txt"),soloId+" isolated 0\n");
        check(!solo.Isolated,"private solo requires the game-created marker for this account");
        File.WriteAllText(Path.Combine(soloPath,"EnhancedInputUserSettings.sav"),"test");
        Reject(solo.Connected,"private solo cannot share a save at session start");
        solo.Begin(1,null);
        File.WriteAllText(Path.Combine(host,"campaign-status.txt"),soloId+" loaded 1\n");
        check(!solo.Loaded(2) && solo.Loaded(1),"only the confirmed private solo load becomes current");
        Reject(()=>solo.Begin(2,null),"private solo cannot receive a second shared load");
        CampaignFiles.Install(soloPath,Sample(18));
        var again=await CampaignGame.Prepare(root,host,Guid.NewGuid().ToString("N"),account,"solo",null,default);
        var back=await CampaignGame.Prepare(root,host,Guid.NewGuid().ToString("N"),account,"host",null,default);
        check(again.Backup==null && back.Backup!=null &&
            CampaignArchive.Verify(back.Backup,"solo",account,0).Encode().SequenceEqual(Sample(18).Encode()) &&
            CampaignFiles.Read(Path.Combine(back.UserDir,"Saved","SaveGames",account),0).Encode().SequenceEqual(Sample(18).Encode()) &&
            CampaignFiles.Read(source,0).Encode().SequenceEqual(checkpoint.Encode()) &&
            CampaignArchive.Verify(soloArchive,"multi",account,0).Encode().SequenceEqual(Sample(17).Encode()),
            "return to multiplayer archives private solo progress without overwriting Steam or earlier backups");
        Reject(()=>CampaignArchive.Verify(soloArchive,"multi","76561000000000002",0),"backup receipt rejects another profile");
        var interruptedArchive=abandoned.Backup!;
        CampaignFiles.Publish(interruptedArchive,CampaignFiles.Index,Sample(30).Index);
        Reject(()=>CampaignArchive.Verify(interruptedArchive,"multi",account,0),"archive verification rejects a swapped save index");
        var interrupted=Directory.CreateDirectory(Path.Combine(folder,"partial-transfer")).FullName;
        Directory.CreateDirectory(Path.Combine(interrupted,CampaignFiles.Index));
        try { CampaignFiles.Install(interrupted,Sample(31)); throw new Exception("Unexpected partial installation"); }
        catch (Exception err) when (err is IOException or UnauthorizedAccessException)
        {
            check(File.Exists(Path.Combine(interrupted,Checkpoint.FileName(0))) &&
                CampaignFiles.Read(source,0).Encode().SequenceEqual(checkpoint.Encode()),
                "interrupted index write leaves only a disposable partial profile, never the original slot");
        }
        var orders=Directory.CreateDirectory(Path.Combine(folder,"orders")).FullName;
        var mailbox=Path.Combine(orders,"campaign.txt");
        CampaignFiles.Publish(orders,"campaign.txt","test join prepare 1 0\n"u8);
        using(var locked=File.Open(mailbox,FileMode.Open,FileAccess.Read,FileShare.None))
        {
            check(!DualLive.GuestLoadIssued(orders,"test"),"busy campaign mailbox never counts as a loaded guest");
            if (OperatingSystem.IsWindows())
            {
                bool held=false;
                try { CampaignFiles.Publish(orders,"campaign.txt","test join load 1 0\n"u8); }
                catch(Exception e) when (e is IOException or UnauthorizedAccessException && (e.HResult & 0xffff) is 5 or 32 or 33) { held=true; }
                check(held && !Directory.EnumerateFiles(orders,"*.tmp").Any(),"persistent mailbox lock aborts and cleans up the unpublished order");
            }
        }
        check(!DualLive.GuestLoadIssued(orders,"test"),"the old prepare order remains intact after a sharing failure");
        using(var observer=File.Open(mailbox,FileMode.Open,FileAccess.Read,FileShare.Read))
        {
            var releaseReader=new Thread(()=>{Thread.Sleep(25); observer.Dispose();});
            releaseReader.Start();
            try { CampaignFiles.Publish(orders,"campaign.txt","test join load 1 0\n"u8); }
            finally { releaseReader.Join(); }
        }
        check(DualLive.GuestLoadIssued(orders,"test") && !DualLive.GuestLoadIssued(orders,"wrong"),
            "an atomic guest load order survives a temporary reader and stays bound to this profile");

        check(!DualLive.GuestLoadIssued(orders,"test",2),"the initial guest load cannot count as a reload");
        CampaignFiles.Publish(orders,"campaign.txt","test join load 2 0\n"u8);
        check(DualLive.GuestLoadIssued(orders,"test",2) && !DualLive.GuestLoadIssued(orders,"test"),
            "the second guest load order names a different epoch");

        var guestBridge = Directory.CreateDirectory(Path.Combine(folder, "guest-bridge")).FullName;
        var guestId = Guid.NewGuid().ToString("N");
        var fresh = await CampaignGame.Prepare(root, guestBridge, guestId, account, "join", null, default);
        check(!Directory.EnumerateFiles(Path.Combine(fresh.UserDir, "Saved", "SaveGames", account)).Any(),
            "guest always starts with a new empty profile");
        string guestProfile = Path.Combine(fresh.UserDir, "Saved", "SaveGames", account);
        var reply = Path.Combine(guestBridge, "campaign-status.txt");
        Reject(() => fresh.Begin(1,checkpoint), "no private marker means no guest writes");
        File.WriteAllText(reply,guestId+" isolated 0\n");
        Reject(fresh.Connected,"guest Steam ID without a game-created settings file fails closed");
        File.WriteAllText(Path.Combine(guestProfile,"EnhancedInputUserSettings.sav"),"from game");
        fresh.Connected();
        fresh.Begin(1,checkpoint);
        check(!fresh.Loaded(1) && Directory.EnumerateFiles(guestProfile).Count()==1,
            "guest waits for game-side idle confirmation before staging files");
        File.WriteAllText(reply,guestId+" ready 1\n");
        await Task.Delay(75);
        check(!fresh.Loaded(1) && CampaignFiles.Read(guestProfile,0).Encode().SequenceEqual(checkpoint.Encode()) &&
            File.ReadAllText(Path.Combine(guestBridge, "campaign.txt")).EndsWith(" join load 1 0\n"),
            "verified guest files precede the load request");
        File.WriteAllText(reply,guestId+" loaded 1\n");
        await Task.Delay(75);
        check(fresh.Loaded(1),"a confirmed game profile can finish the initial load");
        fresh.Begin(2,Sample(99));
        var unexpected=Path.Combine(fresh.UserDir,"Saved","SaveGames","76561000000000002");
        Directory.CreateDirectory(unexpected);
        File.WriteAllText(Path.Combine(unexpected,"EnhancedInputUserSettings.sav"),"wrong account");
        File.WriteAllText(reply,guestId+" ready 2\n");
        Reject(()=>fresh.Loaded(2),"guest account switch after download blocks the install");
        check(CampaignFiles.Read(guestProfile,0).Encode().SequenceEqual(checkpoint.Encode()) &&
            Directory.EnumerateFiles(unexpected).Count()==1 &&
            File.ReadAllText(Path.Combine(guestBridge,"campaign.txt")).EndsWith(" join prepare 2 0\n"),
            "an ambiguous guest profile leaves both folders untouched and issues no load");
        var data = checkpoint.Encode();
        check(Checkpoint.Decode(data).Encode().SequenceEqual(data), "checkpoint round trip");
        void Reject(Action op, string name)
        {
            try { op(); }
            catch (InvalidDataException) { check(true, name); return; }
            throw new Exception(name);
        }
        Reject(() => Checkpoint.Decode(data.AsSpan(0, data.Length - 1)), "truncated checkpoint rejected");
        data[100] ^= 0xff;
        Reject(() => Checkpoint.Decode(data), "damaged checkpoint rejected");
        Reject(() => (checkpoint with { Slot = 10 }).Encode(), "reject out of range save slot");
        Reject(() => CampaignFiles.Publish(guest, "../other.sav", data), "refuse user paths");
        var original = Sample(11);
        CampaignFiles.Install(normal, original);
        CampaignFiles.Install(host, checkpoint);
        await CombinedAcknowledgment(host, Directory.CreateDirectory(Path.Combine(folder, "combined")).FullName, check);
        File.WriteAllText(Path.Combine(host, "PlatformSaveData.sav"), "private");
        File.WriteAllText(Path.Combine(host, "EXPEDITION_1.sav"), "private");
        var h = new Game(true, host);
        var g = new Game(false, guest);
        var a = new CampaignLink(h);
        var b = new CampaignLink(g);
        using var timeout = new CancellationTokenSource(15000);
        var ct = timeout.Token;
        var bad = new byte[15];
        BinaryPrimitives.WriteInt32LittleEndian(bad, 1);
        BinaryPrimitives.WriteInt32LittleEndian(bad.AsSpan(8), 1);
        bad[12] = 1;
        async Task RejectBlock(CampaignLink link, string name)
        {
            try { await link.Read(new MemoryStream(bad), ct); }
            catch (InvalidDataException) { check(true, name); return; }
            throw new Exception(name);
        }
        await RejectBlock(a, "guest cannot send file data upstream");
        BinaryPrimitives.WriteInt32LittleEndian(bad.AsSpan(8), int.MaxValue);
        await RejectBlock(b, "oversized block refused before allocation");
        var timed = new CampaignLink(new Game(false, guest));
        // Break a transfer after one complete block and a partial second
        // one. Reconnect from zero with a different image in the same slot.
        var retryPath=Directory.CreateDirectory(Path.Combine(folder,"retry")).FullName;
        CampaignFiles.Install(retryPath,original);
        var receiving=new Game(false,retryPath);
        var interruptedLink=new CampaignLink(receiving);
        static MemoryStream Block(byte[] bytes,int offset,bool truncated=false)
        {
            int length=Math.Min(CampaignLink.Chunk,bytes.Length-offset);
            byte[] packet=new byte[14+length-(truncated ? 1 : 0)];
            BinaryPrimitives.WriteInt32LittleEndian(packet,1);
            BinaryPrimitives.WriteInt32LittleEndian(packet.AsSpan(8),bytes.Length);
            BinaryPrimitives.WriteUInt16LittleEndian(packet.AsSpan(12),(ushort)length);
            bytes.AsSpan(offset,packet.Length-14).CopyTo(packet.AsSpan(14));
            return new MemoryStream(packet);
        }
        await interruptedLink.Read(Block(checkpoint.Encode(),0),ct);
        interruptedLink.Advance(1,ct);
        try
        {
            await interruptedLink.Read(Block(checkpoint.Encode(),CampaignLink.Chunk,true),ct);
            throw new Exception("Truncated transfer accepted");
        }
        catch (EndOfStreamException)
        {
            check(!interruptedLink.Ready && receiving.Begun==0 &&
                CampaignFiles.Read(retryPath,0).Encode().SequenceEqual(original.Encode()),
                "lost second block cannot replace the prior guest pair or arm controls");
        }
        var retry=new CampaignLink(receiving);
        var replacement=Sample(42).Encode();
        for(int offset=0;offset<replacement.Length;offset+=CampaignLink.Chunk)
        {
            await retry.Read(Block(replacement,offset),ct);
            retry.Advance(2,ct);
        }
        check(receiving.Begun==1 && !retry.Ready && CampaignFiles.Read(retryPath,0).Encode().SequenceEqual(replacement),
            "fresh session installs only the retried image once and still waits for both confirmations");
        Array.Clear(bad, 8, 6);
        await timed.Read(new MemoryStream(bad), ct);
        timed.Advance(10, ct);
        try { timed.Advance(120011, ct); throw new Exception("Missing load timeout"); }
        catch (TimeoutException) { check(!timed.Ready, "timeout stays disarmed"); }
        await using var server = new AsyncServer();
        using var client = await server.Connect(ct);
        using var peer = await server.Accepted!;
        var scene = State.Parse("Map@1 W Hero 0 0 0 0 0 0 0 0 +1");
        var p1 = new PadState(1,0,0,0,0,0,0);
        var p2 = p1 with { Buttons = 2 };
        using var hp = new Fake(scene, p1);
        using var gp = new Fake(scene, p2);
        using var stop = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var hostRun = new Session(true, hp, _ => {}, null, a).Run(peer, stop.Token);
        var guestRun = new Session(false, gp, _ => {}, null, b).Run(client, stop.Token);
        async Task Until(Func<bool> condition)
        {
            while (!condition())
            {
                if (hostRun.IsCompleted || guestRun.IsCompleted) await (await Task.WhenAny(hostRun, guestRun));
                await Task.Delay(10, ct);
            }
        }
        try
        {
            await Task.Delay(100, ct);
            check(!a.Ready && !b.Ready && hp.Output == default && gp.Output == default && g.Begun == 0,
                "matching scenes do not start input until host chooses a load");
            for (int i = 1; i <= 3; i++)
            {
                if (i == 2)
                {
                    checkpoint = Sample(15);
                    CampaignFiles.Install(host, checkpoint);
                    await Task.Delay(180, ct);
                    check(g.Begun == 1, "host autosave does not reload the guest");
                }
                h.RequestedFlag = true;
                await Until(() => g.Begun == i && h.Begun == i);
                check(CampaignFiles.Read(guest, 0).Encode().SequenceEqual(checkpoint.Encode()),
                    $"guest installs exact host checkpoint {i}");
                check(hp.Output == default && gp.Output == default && gp.Update == null, "loading suspends both sides");
                h.LoadedId = i;
                await Task.Delay(120, ct);
                check(hp.Output == default && gp.Output == default && !a.Ready && !b.Ready, "one-sided world load stays paused");
                g.LoadedId = i;
                await Until(() => gp.Output == p1 && gp.Update != null);
                check(a.Ready && b.Ready && g.Begun == i && hp.Output == default,
                    "both load confirmations enable only the campaign host's exploration input");
            }
            check(Directory.GetFiles(guest).Length == 2 && CampaignFiles.Read(normal, 0).Encode().SequenceEqual(original.Encode()),
                "unselected slot, platform data and normal saves stay separate");
        }
        finally
        {
            stop.Cancel();
            try { await Task.WhenAll(hostRun, guestRun); } catch (OperationCanceledException) { }
        }
        check(hp.Output == default && gp.Output == default, "campaign disconnect releases pads");
        await Integrated(check, folder, source, account);
        foreach (var shared in new[]{PadLayout.SharedHost,PadLayout.SharedGuest})
            await Integrated(check,Directory.CreateDirectory(Path.Combine(folder,shared.Code)).FullName,source,account,shared);
    }

    sealed class SimulatedEngine
    {
        readonly Script vm = new();
        readonly string bridge, id;
        string? last;
        public int Calls => (int)vm.Globals.Get("calls").Number;
        public void Enter() => vm.Call(vm.Globals["enterWorld"]);
        public void Reload() => vm.DoString("campaign.reload()");
        public SimulatedEngine(string bridge, string id, string role)
        {
            this.bridge = bridge;
            this.id = id;
            vm.Globals["role"] = role;
            vm.Globals["campaign"] = vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Bridge", "campaign.lua")));
            vm.DoString(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "CampaignFixture.lua")));
        }
        public void Poll(Lobby menu)
        {
            string order;
            try
            {
                using var input=File.Open(Path.Combine(bridge,"campaign.txt"),FileMode.Open,FileAccess.Read,
                    FileShare.ReadWrite|FileShare.Delete);
                using var reader=new StreamReader(input,System.Text.Encoding.ASCII);
                order=reader.ReadToEnd();
            }
            catch (IOException ex) when ((ex.HResult & 0xffff) is 32 or 33)
            {
                order=""; // Match the real bridge on a busy mailbox.
            }
            var status = vm.Call(vm.Globals["stepCampaign"], id, menu.Page, order).String;
            if (status != null && status != last)
            {
                // Match campaign.lua's "wb" status write. The companion can
                // read concurrently and its handle doesn't permit a rename.
                File.WriteAllText(Path.Combine(bridge, "campaign-status.txt"), status, System.Text.Encoding.ASCII);
                last = status;
            }
        }
    }

    static async Task Integrated(Action<bool,string> check, string folder, string source, string account,PadLayout? shared=null)
    {
        using var timeout = new CancellationTokenSource(30000);
        var token = timeout.Token;
        string a = Directory.CreateDirectory(Path.Combine(folder, "left")).FullName;
        string b = Directory.CreateDirectory(Path.Combine(folder, "right")).FullName;
        string hid = Guid.NewGuid().ToString("N"), gid = Guid.NewGuid().ToString("N");
        var host = await CampaignGame.Prepare(Path.Combine(a, "Campaigns"), a, hid, account, "host",
            Path.Combine(source, "EXPEDITION_0.sav"), token);
        var guest = await CampaignGame.Prepare(Path.Combine(b, "Campaigns"), b, gid, account, "join", null, token);
        foreach (var game in new[]{host,guest})
            File.WriteAllText(Path.Combine(game.UserDir,"Saved","SaveGames",account,"EnhancedInputUserSettings.sav"),"from game");
        var hostEngine = new SimulatedEngine(a, hid, "host");
        var guestEngine = new SimulatedEngine(b, gid, "join");
        var pad = new PadState(1,0,0,0,0,0,0);
        var hd = new TestDevices(pad);
        var gd = new TestDevices(pad);
        var build = CampaignGame.BuildId(new byte[32]);
        await using var h = new Lobby(hd, build, host);
        var delay=NetworkSimulation.Parse(["--latency","40/80","--jitter","15","--seed","42"]);
        await using var g = new Lobby(gd, build, guest,delay);
        await h.Choose("multi");
        if (shared==null)
        {
            await h.Choose("host");
            await h.Choose("pair");
        }
        else
        {
            foreach (var key in new[]{"controllers","shared",shared.Host==2 ? "sharehost" : "shareguest","defense","one","seat2"})
                await h.Choose(key);
            check(h.Page=="p1" && h.Defender==2 && hd.Player!.Layout==shared,"private host selects local shared response layout");
        }
        await h.Choose("open");
        check(h.Page == "p1", "campaign fails closed before proof of isolation");
        hostEngine.Poll(h);
        await h.Choose("open");
        check(!host.Started && !host.Requested && h.Note.Contains("save and index"),
            "listening advertises automatic sharing without reading or transferring a checkpoint");
        await h.Choose("copy");
        gd.Invite = hd.Invite;
        await g.Choose("multi");
        await g.Choose("join");
        await g.Choose("paste");
        guestEngine.Poll(g);
        await g.Choose("connect");
        // The launcher accepted the guest at the menu. Its actual private
        // profile disappears while TLS is negotiating on a delayed link.
        string marker=Path.Combine(guest.UserDir,"Saved","SaveGames",account,"EnhancedInputUserSettings.sav");
        File.WriteAllText(marker,"");
        async Task SpinUntil(Func<bool> ready)
        {
            while (!ready())
            {
                await h.Advance();
                await g.Advance();
                hostEngine.Poll(h);
                guestEngine.Poll(g);
                await Task.Delay(15, token);
            }
        }
        await SpinUntil(() => g.Page=="p2" && h.Page=="listen" && h.Note.Contains("profiles"));
        check(!host.Requested && !host.Started && !guest.Started && hostEngine.Calls==0 &&
            guestEngine.Calls==0 && !File.Exists(Path.Combine(Path.GetDirectoryName(marker)!,"EXPEDITION_0.sav")),
            "a lost guest profile during authentication prevents both capture and transfer");
        File.WriteAllText(marker,"from game");
        await g.Choose("connect");
        await SpinUntil(() => h.Page == "campaignhost" && g.Page == "campaignjoin");
        await g.Choose("load");
        check(host.Started && !MenuMailbox.Allowed(h.Page,"load") && !MenuMailbox.Allowed(g.Page, "load"),
            "the authenticated host starts once without a load command from either menu");
        await h.Choose("load");
        int n = 1;
        async Task Confirm()
        {
            await SpinUntil(() => hostEngine.Calls == n && guestEngine.Calls == n);
            Checkpoint Installed(CampaignGame game) =>
                CampaignFiles.Read(Path.Combine(game.UserDir,"Saved","SaveGames",account),0);
            check(Installed(host).Encode().SequenceEqual(Installed(guest).Encode()),
                $"private slot and index match the current host image before entering load {n}");
            check(hd.Player!.Output == default && gd.Player!.Output == default, "no input during a real campaign transfer");
            hostEngine.Enter();
            for (int i=0;i<15;i++)
            {
                await h.Advance();
                await g.Advance();
                hostEngine.Poll(h);
                guestEngine.Poll(g);
                await Task.Delay(15,token);
            }
            check(hostEngine.Calls==n && guestEngine.Calls==n && hd.Player!.Output==default &&
                gd.Player!.Output==default && !h.WindupSettings.StartsWith('L'),
                "a slow guest keeps both controls neutral and does not repeat the download");
            guestEngine.Enter();
            hd.Player!.Scene = gd.Player!.Scene = State.Parse($"Zone@{n} W Hero 0 0 0 0 0 0 0 0 +{n}");
            await SpinUntil(() => gd.Player.Output == pad && h.Status?.Phase=="live" && g.Status?.Phase=="live");
            check(hd.Player.Output==default && h.Note.StartsWith("Live") && g.Note.StartsWith("Live"),
                "both Lua load acknowledgments restore a host-led campaign");
        }
        await Confirm();
        if (shared!=null)
        {
            var left=hd.Player!;
            var right=gd.Player!;
            var sourcePad=shared.Host==2 ? left : right;
            var observer=shared.Host==2 ? right : left;
            int Observed() => shared.Host==2 ? observer.Outputs.Second.Buttons : observer.Outputs.First.Buttons;
            check(g.RosterSettings.StartsWith("R+123/") && g.RosterSettings==h.RosterSettings &&
                sourcePad.SharedButtons==0 && observer.SharedButtons==0,
                "shared mode starts after automatic transfer with independent names and no joint movement");
            int seq=100;
            void Frame()
            {
                seq++;
                State Opening(bool owner) => State.Parse($"Zone@1 B 1 act:Boss:Wave:0 !{(owner?'H':'G')}:1:{seq}:epp:aaa:000:2,3:2,3:-:-:g2:-:a{(owner?"11.12":"12.11")} Boss:30:1:0:1 Lune:60:2:1:2 Verso:70:3:1:1");
                left.Scene=Opening(true);
                right.Scene=Opening(false);
            }
            async Task WaitFor(int buttons)
            {
                int limit=seq+140;
                do
                {
                    Frame();
                    await h.Advance();
                    await g.Advance();
                    await Task.Delay(16,token);
                    if (seq>limit) throw new Exception($"Shared {shared.Code}: expected {buttons} saw {sourcePad.SharedButtons}/{Observed()} in {h.Note} and {g.Note}");
                } while (sourcePad.SharedButtons!=buttons || Observed()!=buttons);
            }
            for(int i=0;i<22;i++) {Frame();await Task.Delay(16,token);}
            sourcePad.Buttons=0x1010;
            await WaitFor(0x1000);
            sourcePad.SecondButtons=0x2000;
            await WaitFor(0x3000);
            sourcePad.Buttons=0;
            await WaitFor(0x2000);
            sourcePad.Check=new(false,1,"Disconnected P2");
            await WaitFor(0);
            check(observer.SharedButtons==0 && sourcePad.Outputs==default,
                $"{shared.Code} joined reactions travel to the remote P2 only and release after controller loss");
            return;
        }
        gd.Player!.Check=new(false,1,"P2 disconnected");
        await SpinUntil(()=>g.Status?.Phase=="verify" && h.Status?.Phase=="controllers" &&
            gd.Player.Output==default && hd.Player!.Output==default);
        check(h.Status?.Roles==g.Status?.Roles && !g.WindupSettings.StartsWith('U') &&
            !h.WindupSettings.StartsWith('L'),"two-controller campaign loses grants while P2 is missing");
        gd.Player.Check=new(true,1);
        await SpinUntil(()=>g.Status?.Phase=="live" && h.Status?.Phase=="live" && gd.Player.Output==pad);
        check(hd.Player!.Output==default,"both peers echo the changed device revision before resuming a pair");
        var world=State.Parse("Level_Side_CleasTower@1 W Hero 0 0 0 0 0 0 0 0 +30");
        hd.Player!.Scene=gd.Player!.Scene=world;
        await SpinUntil(()=>gd.Player.Update?.Text==world.Text);
        State Head(int revision,char phase)=>State.Parse(world.Text.Replace("+30",$"+{revision}")+
            $"|1:{phase}:{revision}:interact.Level_Side_CleasTower@1.Trigger_C.North");
        hd.Player.Scene=Head(31,'p');
        await SpinUntil(()=>g.Status?.Phase=="script" && h.Status?.Phase=="script" &&
            g.WindupSettings.StartsWith("J1.1.30 "));
        check(gd.Player.Output==default && hd.Player.Output==default && gd.Player.Update==null &&
            !h.WindupSettings.StartsWith('X'),"pending script stops navigation, repairs and unilateral dispatch");
        gd.Player.Scene=Head(32,'p');
        await SpinUntil(()=>h.WindupSettings.StartsWith("X1.31.c "));
        hd.Player.Scene=Head(33,'c');
        await SpinUntil(()=>g.WindupSettings.StartsWith("X1.32.d "));
        gd.Player.Scene=Head(34,'d');
        await SpinUntil(()=>h.WindupSettings.StartsWith("X1.33.v "));
        hd.Player.Scene=Head(35,'v');
        await SpinUntil(()=>g.WindupSettings.StartsWith("X1.34.v "));
        gd.Player.Scene=Head(36,'v');
        await SpinUntil(()=>h.WindupSettings.StartsWith("X1.35.r "));
        hd.Player.Scene=world;
        await SpinUntil(()=>g.WindupSettings.StartsWith("X1.36.r "));
        check(gd.Player.Output==default && !h.WindupSettings.StartsWith('L'),
            "verified host waits for guest retirement on a jittered campaign connection");
        gd.Player.Scene=world;
        await SpinUntil(()=>gd.Player.Output==pad && h.Status?.Phase=="live");
        async Task FollowMenu(bool open,int serial,int first)
        {
            State Screen(int rev,bool inventory,char? phase=null)
            {
                string raw=inventory ? world.MapKey+$" V {rev} inventory.1 -" : world.Text.Replace("+30",$"+{rev}");
                return State.Parse(phase==null ? raw : raw+$"|{serial}:{phase}:{rev}:menu.{world.MapKey}.{(open?"open":"close")}");
            }
            hd.Player.Scene=Screen(first,open,'p');
            await SpinUntil(()=>g.WindupSettings.StartsWith($"{(open?'O':'C')}1.{first} "));
            gd.Player.Scene=Screen(first,!open,'p');
            await SpinUntil(()=>h.WindupSettings.StartsWith($"X{serial}.{first}.c "));
            hd.Player.Scene=Screen(first+1,open,'c');
            await SpinUntil(()=>g.WindupSettings.StartsWith($"X{serial}.{first}.d "));
            gd.Player.Scene=Screen(first+1,open,'d');
            await SpinUntil(()=>h.WindupSettings.StartsWith($"X{serial}.{first+1}.v "));
            hd.Player.Scene=Screen(first+2,open,'v');
            await SpinUntil(()=>g.WindupSettings.StartsWith($"X{serial}.{first+1}.v "));
            gd.Player.Scene=Screen(first+2,open,'v');
            await SpinUntil(()=>h.WindupSettings.StartsWith($"X{serial}.{first+2}.r "));
            hd.Player.Scene=Screen(first+3,open);
            await SpinUntil(()=>g.WindupSettings.StartsWith($"X{serial}.{first+2}.r "));
            gd.Player.Scene=Screen(first+3,open);
        }
        hd.Player.Scene=State.Parse(world.MapKey+" V 38 inventory.1 -");
        await SpinUntil(()=>g.Status?.Phase=="transition" && gd.Player.Output==default);
        check(!g.WindupSettings.StartsWith('O'),"a host page without an open event cannot toggle the guest");
        await FollowMenu(true,2,40);
        await SpinUntil(()=>g.Status?.Phase=="shared" && gd.Player.Output==pad);
        check(hd.Player.Output==default && gd.Player.Update==null,"only P1 navigates a matching shared page");
        gd.Player.Scene=State.Parse(world.MapKey+" V 44 inventory.2 -");
        await SpinUntil(()=>g.Status?.Phase=="transition" && gd.Player.Output==default);
        await FollowMenu(false,3,46);
        await SpinUntil(()=>g.Status?.Phase=="live" && gd.Player.Output==pad);
        hd.Player.Scene=State.Parse(EncounterTests.Host.MapKey+" M painting");
        await SpinUntil(()=>g.Status?.Phase=="painting" && g.WindupSettings.StartsWith("P1 "));
        check(hd.Player.Output==default && gd.Player.Output==default && gd.Player.Update==null &&
            !h.WindupSettings.StartsWith('L'),"a host menu holds exploration and revokes reload permission");
        long first=Environment.TickCount64;
        int Tick()=>(int)((Environment.TickCount64-first)/50);
        int hostRevision=101;
        void ObserveHost(char? phase=null)
        {
            int rev=++hostRevision;
            hd.Player.Scene=State.Parse(EncounterTests.Host.Text.Replace(":102:", $":{rev}:")+
                (phase==null ? "" : $"|4:{phase}:{rev}:tower.{world.MapKey}.1.24.33"));
        }
        await SpinUntil(()=>{
            ObserveHost('p');
            return g.WindupSettings.StartsWith("T1.1.24.33.");
        });
        check(gd.Player.Output==default && hd.Player.Output==default && !h.WindupSettings.StartsWith('T'),
            "only the guest receives the host painting instruction while all relayed controls are neutral");
        State Waiting(int rev,char phase)=>State.Parse(world.Text.Replace("+30",$"+{rev}")+
            $"|4:{phase}:{rev}:tower.{world.MapKey}.1.24.33");
        gd.Player.Scene=Waiting(52,'p');
        await SpinUntil(()=>{ ObserveHost('p'); return h.WindupSettings.Contains(".c "); });
        await SpinUntil(()=>{ ObserveHost('c'); return g.WindupSettings.StartsWith("X4.52.d "); });
        gd.Player.Scene=Waiting(53,'d');
        await SpinUntil(()=>{ ObserveHost('c'); return h.WindupSettings.Contains(".v "); });
        await SpinUntil(()=>{ ObserveHost('v'); return g.WindupSettings.StartsWith("X4.53.v "); });
        gd.Player.Scene=Waiting(54,'v');
        await SpinUntil(()=>{ ObserveHost('v'); return h.WindupSettings.Contains(".r "); });
        await SpinUntil(()=>{ ObserveHost(); return g.WindupSettings.StartsWith("X4.54.r "); });
        await SpinUntil(()=>{
            ObserveHost();
            gd.Player.Scene=State.Parse(EncounterTests.Guest.Text.Replace(":59:", $":{59+Tick()}:"));
            return g.WindupSettings.StartsWith('U') && h.WindupSettings.StartsWith('U') && gd.Player.Output==pad;
        });
        check(hd.Player.Output==default && h.Status?.Phase=="live",
            "only host P1 makes a choice after the guest acknowledges the turn");
        var returned=State.Parse(world.Text.Replace("+30","!1:1:-:1 +118"));
        gd.Player.Scene=returned;
        await SpinUntil(()=>{
            ObserveHost();
            return gd.Player.Output==default && gd.Player.Update==null && g.Status?.Phase=="finishing";
        });
        check(!h.WindupSettings.StartsWith('L'),"an early guest exit cannot authorize further exploration");
        hd.Player.Scene=State.Parse(world.Text.Replace("+30","!1:1:- +119"));
        await SpinUntil(()=>g.Status?.Phase=="outcome" && h.Status?.Phase=="outcome");
        check(gd.Player.Output==default && gd.Player.Update==null,"unknown host result keeps the guest held");
        State Victory(int stamp,char phase,string panel="verdict.1") => State.Parse(
            $"{world.MapKey} V {stamp} {panel} !1:1:-:1|5:{phase}:{stamp}:verdict.{world.MapKey}.1.1.1");
        // The host samples the inbound battle until admission. Advance
        // beyond its final revision even when the simulated link is slow.
        int win=hostRevision+100;
        hd.Player.Scene=Victory(win,'p');
        await SpinUntil(()=>g.Status?.Phase=="script" && h.Status?.Phase=="script");
        check(!h.WindupSettings.StartsWith('X') && gd.Player.Output==default,
            "the guest's returned world cannot stand in for a held victory");
        gd.Player.Scene=Victory(win,'p');
        await SpinUntil(()=>h.WindupSettings.StartsWith($"X5.{win}.c "));
        hd.Player.Scene=Victory(win+1,'c',"result.1");
        await SpinUntil(()=>g.WindupSettings.StartsWith($"X5.{win}.d "));
        gd.Player.Scene=Victory(win+1,'d');
        await SpinUntil(()=>h.WindupSettings.StartsWith($"X5.{win+1}.v "));
        hd.Player.Scene=Victory(win+2,'v',"result.1");
        await SpinUntil(()=>g.WindupSettings.StartsWith($"X5.{win+1}.v "));
        gd.Player.Scene=Victory(win+2,'v',"result.1");
        await SpinUntil(()=>h.WindupSettings.StartsWith($"X5.{win+2}.r "));
        returned=State.Parse(world.Text.Replace("+30",$"!1:1:-:1 +{win+3}"));
        hd.Player.Scene=returned;
        await SpinUntil(()=>g.WindupSettings.StartsWith($"X5.{win+2}.r "));
        gd.Player.Scene=returned;
        await SpinUntil(()=>h.WindupSettings.StartsWith($"L1.{win+3} ") && gd.Player.Output==pad && hd.Player.Output==default);
        check(g.WindupSettings.StartsWith($"U{win+3} "),"shared exploration after victory replaces turn approval and allows host reload");
        gd.Player.Scene=State.Parse("Forest@2 W Hero 0 0 0 0 0 0 0 0 +125");
        await SpinUntil(()=>g.Status?.Phase=="transition" && h.Status?.Phase=="transition");
        check(gd.Player.Output==default && gd.Player.Update==null && !g.WindupSettings.StartsWith('U'),
            "an early guest map load cannot inherit controls or corrections from the previous map");
        hd.Player.Scene=gd.Player.Scene;
        await SpinUntil(()=>g.Status?.Phase=="live" && gd.Player.Output==pad && h.Status?.Phase=="live");
        CampaignFiles.Install(Path.Combine(host.UserDir, "Saved", "SaveGames", account), Sample(29));
        n++;
        hostEngine.Reload();
        await Confirm();
        check(CampaignFiles.Read(Path.Combine(guest.UserDir,"Saved","SaveGames",account),0).Encode()
            .SequenceEqual(Sample(29).Encode()), "integrated lobby reloads changed host save with no guest action");
        // Keep polling both actual relays. The second choice reverses
        // the proposer while the host is still the only committer.
        int revision=win+1000;
        async Task Decision(int n)
        {
            bool grade=n==7, forced=n>=8;
            string key=n switch
            {
                6 => "pick.Zone@2.1.8.2.5.Recovery.1",
                7 => "grade.Zone@2.1.8.11.12.2.1.p0",
                8 => "forced.Zone@2.1.8.2.e.1",
                _ => "forced.Zone@2.1.8.2.skill.Recovery_C.1.1"
            };
            State Sample(bool left,char phase)
            {
                string action=forced?"act:Verso:-:0":grade?"act:Verso:Recovery:0":"choose:Verso:-:0";
                string cue=forced?"-:-:-:-":grade?$"1:-:-:-:q2:{(!left || phase=='v' ? "p0" : "-")}:a{(left?"11.12":"12.11")}":"-:-:-:-:t1:-";
                return State.Parse($"Zone@2 B 8 {action} !{(left?'H':'G')}:1:{revision}:ep:aa:00:{cue} Boss:30:1:0:1 Verso:70:3:1:1"+
                    (phase=='-'?"":$"|{n}:{phase}:{revision}:{key}"));
            }
            Task Until(char hp,char gp,Lobby who,string op) => SpinUntil(()=>{
                revision++;
                hd.Player.Scene=Sample(true,hp);
                gd.Player.Scene=Sample(false,gp);
                string line=who.WindupSettings;
                return op.Length==1 ? line.StartsWith($"X{n}.") && line.Contains($".{op} ") :
                    line.StartsWith(op) && (!grade || line.Contains(".11.12.1.p0 "));
            });
            async Task Interrupt(char hp,char gp,Lobby who,string op,string phase)
            {
                delay!.Pause(650);
                await SpinUntil(()=>{
                    revision++;
                    hd.Player.Scene=Sample(true,hp);
                    gd.Player.Scene=Sample(false,gp);
                    return h.Status?.Phase=="stalled" && g.Status?.Phase=="stalled";
                });
                check(hd.Player.Output==default && gd.Player.Output==default &&
                    hd.Player.Update==null && gd.Player.Update==null &&
                    !h.WindupSettings.StartsWith('X') && !g.WindupSettings.StartsWith('X'),
                    $"outage during {phase} withdraws decisions, corrections and controls on both peers");
                await Until(hp,gp,who,op);
            }
            if (forced) await Until('p','p',h,"c");
            else if (grade) await Until('-','p',h,"Q2.7.");
            else await Until('p','-',g,"K2.6.");
            check(hd.Player.Output==default && gd.Player.Output==default && gd.Player.Update==null,
                $"decision {n} keeps pads and corrections neutral during preparation");
            if (!forced) await Until('p','p',h,"c");
            if (n==6) await Interrupt('p','p',h,"c","preparation");
            await Until('c','p',g,"d");
            if (n==7) await Interrupt('c','p',g,"d","commit");
            await Until('c','d',h,"v");
            await Until('v','d',g,"v");
            if (n==8) await Interrupt('v','d',g,"v","verification");
            await Until('v','v',h,"r");
            if (n==9) await Interrupt('v','v',h,"r","retirement");
            await Until('-','v',g,"r");
        }
        for (int decision=6;decision<=9;decision++) await Decision(decision);
        hd.Player.Scene=State.Parse($"Zone@2 V {revision+1} verdict.1 !1:8:041:1|10:p:{revision+1}:verdict.Zone@2.1.8.1");
        gd.Player.Scene=State.Parse($"Zone@2 V {revision+1} verdict.1 !1:8:040:1|10:p:{revision+1}:verdict.Zone@2.1.8.1");
        await SpinUntil(()=>g.Status?.Phase=="conflict" && h.Status?.Phase=="conflict");
        check(h.BridgeSettings=="F " && g.BridgeSettings=="F " && hd.Player.Output==default && gd.Player.Output==default,
            "a contradictory campaign verdict sends both bridges a terminal stop instead of silently withdrawing the seed");
        await Task.WhenAll(h.Choose("back"),g.Choose("back"));
        string Report(CampaignGame instance) => File.ReadAllText(Path.Combine(instance.UserDir,"trial.txt"));
        var leftReport=Report(host);
        var rightReport=Report(guest);
        var loads=leftReport.Split('\n').Where(l=>l.StartsWith("LOAD ")).ToArray();
        check(loads.Length==2 && loads[1]=="LOAD 2 "+Checkpoint.Receipt(Sample(29).Encode()) &&
            loads.SequenceEqual(rightReport.Split('\n').Where(l=>l.StartsWith("LOAD "))) &&
            loads[0][7..]!=loads[1][7..],"both session reports match the first transfer and changed reload");
        check(new[]{leftReport,rightReport}.All(text=>text.Contains("EVENT 7 grade guest p") &&
            text.Contains("CONFLICT after load 2") && !text.Contains(account) && !text.Contains(hid) &&
            !text.Contains(gid) && !text.Contains("Zone@") && !text.Contains("Verso") && !text.Contains("e33-")),
            "local reports identify the guest grade and disagreement without save paths, actors or invitation data");
        string hostPath=Path.Combine(host.UserDir,"trial.txt");
        string guestPath=Path.Combine(guest.UserDir,"trial.txt");
        check(CampaignReport.CheckLoads(hostPath,guestPath)==2,"offline report check counts confirmed reloads");
        string changed=Path.Combine(guest.UserDir,"changed-test.txt");
        foreach(var wrong in new[]{rightReport.Replace(loads[1],loads[0]),
            rightReport.Replace(loads[1][7..],loads[0][7..]),rightReport.Replace(loads[1],""),
            rightReport.Replace("ROLE join","ROLE host"),rightReport.Replace("PADS ","PADS 3 "),
            rightReport.Replace("DETAILS recorded","DETAILS truncated")})
        {
            File.WriteAllText(changed,wrong);
            bool reject=false;
            try { CampaignReport.CheckLoads(hostPath,changed); }
            catch(InvalidDataException) { reject=true; }
            check(reject,"missing, duplicate, incorrect or truncated report cannot confirm the host download");
        }
    }

    sealed class AsyncServer : IAsyncDisposable
    {
        readonly Server server = new(new(IPAddress.Loopback, 0));
        public Task<System.Net.Security.SslStream>? Accepted { get; private set; }
        public Task<System.Net.Security.SslStream> Connect(CancellationToken ct)
        {
            var build = new byte[32];
            Accepted = server.Accept(build, ct);
            return Server.Join(server.Invite, build, ct);
        }
        public ValueTask DisposeAsync() { server.Dispose(); return ValueTask.CompletedTask; }
    }
}
