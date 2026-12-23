using System.Net;
using System.Net.NetworkInformation;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Text;

namespace NativeCoop;

// A single writer on each side. The launcher passes bounded display labels.
// Invitations and network-supplied commands never enter the mailbox.
internal sealed class MenuMailbox(string folder)
{
    internal string Id { get; } = Guid.NewGuid().ToString("N");
    internal int Ack { get; private set; }

    internal string? Read(long now, string page)
    {
        try
        {
            using var stream = new FileStream(Path.Combine(folder, "choice.txt"), FileMode.Open,
                FileAccess.Read, FileShare.ReadWrite);
            if (stream.Length is < 1 or > 128) return null;
            Span<byte> bytes = stackalloc byte[(int)stream.Length];
            stream.ReadExactly(bytes);
            return Accept(now, page, Encoding.ASCII.GetString(bytes));
        }
        catch (IOException) { return null; }
    }

    internal string? Accept(long now, string page, string line)
    {
        if (!line.EndsWith('\n')) return null;
        string[] p = line[..^1].Split(' ');
        if (p.Length != 5 || !long.TryParse(p[0], out var stamp) || stamp < now - 2 || stamp > now + 2 ||
            p[1] != Id || p[2] != (Ack + 1).ToString() || p[3] != page || !Allowed(page, p[4])) return null;
        Ack++;
        return p[4];
    }

    internal static bool Allowed(string page, string action) => (page, action) switch
    {
        ("home", "single" or "multi") or ("single", "back") => true,
        ("main", "host" or "join" or "controllers" or "back") or ("pads", "room" or "host" or "join" or "shared" or "back") => true,
        ("rooms","size" or "ports" or "reserve" or "back") or
        ("roomhost","open" or "roomoptions" or "password" or "back") or
        ("roomoptions","players" or "nextrole" or "nextowner" or "back") or
        ("roomjoin","connect" or "players" or "password" or "back") => true,
        ("shared", "sharehost" or "shareguest" or "back") => true,
        ("layout", "pair" or "twohost" or "twoguest" or "back") or ("invite", "paste" or "back") => true,
        ("p1", "open" or "test" or "players" or "defense" or "back") or ("p2", "connect" or "test" or "players" or "paste" or "back") => true,
        ("defense", "one" or "individual" or "back") => true,
        ("duo" or "trio", "seat1" or "seat2" or "back") or ("trio", "seat3") => true,
        ("listen", "copy" or "test" or "back") or ("dial" or "paired", "back") => true,
        ("campaignhost" or "campaignjoin", "back") => true,
        _ => Roster.Allowed(page,action)
    };

    internal void PublishSolo(long now) =>
        CampaignFiles.Publish(folder,"lobby.txt",Encoding.ASCII.GetBytes($"{now} {Id} 0 campaignsolo host Loading private campaign\n"));

    internal void Publish(long now, Lobby lobby)
    {
        string text = $"{now} {Id} {Ack} {lobby.Page} {lobby.Role} {lobby.MailboxSettings}{lobby.Note}\n";
        File.WriteAllText(Path.Combine(folder, "lobby.txt"), text, Encoding.ASCII);
    }
}

internal interface ILobbyDevices
{
    IPlayer Reserve(bool host, PadLayout layout);
    string Pads { get; }
    IPEndPoint Bind();
    void Copy(Invite invitation);
    Invite Paste();
    string PasteName();
}

internal sealed class LobbyDevices(Bridge bridge) : ILobbyDevices
{
    public IPlayer Reserve(bool host, PadLayout layout) => new WindowsGame(host, bridge, layout);
    public string Pads => $"P1 {Slot(0)}   /   P2 {Slot(1)}   /   P3 {Slot(2)}   /   P4 {Slot(3)}";
    static string Slot(uint i) => WindowsPads.Connected(i) ? "Connected" : "Free";
    public void Copy(Invite invite) => InvitationClipboard.Copy(invite);
    public Invite Paste() => InvitationClipboard.Paste();
    public string PasteName() => InvitationClipboard.ReadText();

    public IPEndPoint Bind()
    {
        var addresses = NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                (n.Name.Contains("Tailscale", StringComparison.OrdinalIgnoreCase) ||
                 n.Description.Contains("Tailscale", StringComparison.OrdinalIgnoreCase)))
            .SelectMany(n => n.GetIPProperties().UnicastAddresses)
            .Select(a => a.Address).Where(ip => ip.GetAddressBytes() is [100, >= 64 and <= 127, _, _])
            .Distinct().ToArray();
        if (addresses.Length != 1) throw new InvalidOperationException("Connect Tailscale first");
        return new(addresses[0], 3334);
    }
}

// Advance the lobby on the companion thread. Network and gamepad I/O during
// play stays on the session tasks. Await their exit before releasing a pad.
internal sealed class Lobby(ILobbyDevices devices, byte[] build, CampaignGame? campaign = null,
    NetworkSimulation? simulation = null, uint? replaySeed=null, TrialAudit? trial=null) : IAsyncDisposable
{
    IPlayer? player;
    RoomPlan? plan;
    RoomLobby? room;
    Task? enrolling;
    string? password;
    ControlRole selected;
    internal bool RoomReady => room?.Ready==true;
    internal string RoomNames => room?.Names ?? "";
    Roster? roster;
    internal string MailboxSettings
    {
        get
        {
            // Session.Step publishes immutable snapshots on the network thread.
            // Use one for the Party seat, permission, hero overrides and revision.
            var snapshot=link;
            return Defense(snapshot)+Bridge(snapshot)+RosterPrefix(snapshot);
        }
    }
    public string RosterSettings => RosterPrefix(link);
    string RosterPrefix(LinkStatus? snapshot) => Page is "paired" or "campaignhost" or "campaignjoin" ? room?.Prefix ?? roster!.ForSession(snapshot?.Roles) : "";
    internal string SeedSettings => Seed(link);
    string Seed(LinkStatus? snapshot) => (Page is "paired" or "campaignhost" or "campaignjoin") &&
        snapshot?.Phase!="conflict" && (room?.Seed ?? roster?.RollSeed) is {} seed ? $"S{seed} " : "";
    Invite? pendingInvite;
    Server? server;
    CancellationTokenSource? stop;
    Task<SslStream>? handshake;
    SslStream? peer;
    Task? play;
    volatile LinkStatus? link;
    internal LinkStatus? Status => link;
    internal string BridgeSettings => Bridge(link);
    string Bridge(LinkStatus? snapshot) => (Page is "campaignhost" or "campaignjoin") &&
        (snapshot?.Phase is "conflict" or "scriptError") ? "F " : Seed(snapshot)+Windup(snapshot);
    internal string WindupSettings => Windup(link);
    string Windup(LinkStatus? snapshot) => (Page is "paired" or "campaignhost" or "campaignjoin") && snapshot?.Phase!="conflict"
        ? (Page is "campaignjoin" or "campaignhost" ? snapshot?.Permission : "") + (snapshot?.Windup ?? "W0.0.0 ") : "";
    ICampaignTransfer? campaignLink;
    CampaignReport? report;
    long testing, until;
    string? message;
    public string Page { get; private set; } = "home";
    public string Role { get; private set; } = "idle";
    public int Defender { get; private set; } = 1;
    string DefenseLabel => Defender == 0 ? "Individual defense" : $"Group defense {player!.Layout.Label(Defender)}";

    // Only trusted local settings reach the bridge. Both peers verified the layout and
    // initial seat during the handshake. Only a verified role edit can replace it.
    internal string DefenseSettings => Defense(link);
    string Defense(LinkStatus? snapshot)
    {
        if (player == null || Page is not ("paired" or "campaignhost" or "campaignjoin")) return "";
        var layout = player.Layout;
        // The game resolves the active hero on each sequence. A guest can own
        // an attack even when the party defender is on the host.
        int delay = snapshot?.LeadMs ?? 0;
        return $"D{snapshot?.Roles?.Party ?? Defender}.{layout.Host}.{layout.Total}.{delay} ";
    }

    public string Note
    {
        get
        {
            var now = Environment.TickCount64;
            if (message != null && now < until) return message;
            if (campaign != null && Page is "home" or "main")
                return campaign.Host ? "Private campaign    /    Choose Multiplayer then Host" : "Private guest    /    Choose Multiplayer then Join";
            if (Page == "pads") return devices.Pads;
            if (roster is { Page.Length: > 0 }) return now < testing ? player!.ActivePads : roster.Note;
            if (Page=="rooms") return $"{plan!.Count} PCs including host   /   Host {plan.Layout.Host} pad(s), each guest {plan.Layout.Guest}   /   Connect host pads now";
            if (Page=="roomoptions") return $"{selected}   /   {plan!.Owner(selected)}   /   PC numbers follow connection order";
            if (Page == "shared") return "Campaign host   /   Connect P1 only   /   Two local players share P2 reactions";
            if (Page == "layout") return "Connect only host pads    /    3 players maximum";
            if (Page == "invite") return "Unplug guest pads first. Copy your host's invite";
            if (Page is "defense" or "duo" or "trio") return $"{DefenseLabel}    /    Multi-target attacks only";
            if (player == null) return "-";
            var check = player.Check;
            if (!check.Ready) return check.Prompt;
            if (now < testing) return player.ActivePads;
            if (campaign is { Started: false } && (Page is "p1" or "p2" || campaignLink != null) && !campaign.Isolated)
                return "Private profile unconfirmed. Check Steam launch options";
            if (plan!=null)
            {
                if (Page=="roomhost") return $"{plan.Count} PCs   /   {(plan.Locked?"Passphrase set":"Invite only")}   /   Shares your save and index";
                if (Page=="roomjoin") return $"{plan.Count} PCs   /   {(plan.Locked ? password==null ? "Paste passphrase first" : "Passphrase set" : "Invite only")}   /   Downloads private save";
                if (Page=="listen") return $"Guests {room!.Joined}/{plan.Count-1}   /   Copy invite   /   Each guest receives the save and index";
                if (Page=="dial") return "Waiting for all room members";
                if (room!=null && Page is "campaignhost" or "campaignjoin")
                {
                    var snapshot=link;
                    string phase=ConnectionNote(snapshot==null ? null : snapshot with {RoundTripMs=null});
                    return room.Ready ? $"PC{room.Pc+1}  {phase}|{room.Owner}|{room.Latency}|{room.Names}" : room.Status;
                }
            }
            if (campaignLink != null && !campaignLink.Ready)
                return link?.RoundTripMs is long ms ? $"{campaignLink.Status}    {ms} ms RTT" : campaignLink.Status;
            var layout = player.Layout;
            return Page switch
            {
                "p1" when layout.Shared => $"Shared {layout.Label(2)}   /   Open Lobby shares the save and index",
                "p2" when layout.Shared => $"Shared {layout.Label(2)}   /   Connect downloads the private host save",
                "p1" when campaign != null => "Open Lobby shares the save and index when a guest joins",
                "p2" when campaign != null => "Connect to download the host save into a private profile",
                "listen" when campaign != null => "Joining guest receives your save and index. Keep invite private",
                "p1" => $"Host  /  {layout.Slots(true)} ready    {layout.Slots(false)} virtual    /    {DefenseLabel}",
                "p2" => $"Guest  /  {layout.Slots(false)} ready    {layout.Slots(true)} virtual    /    {DefenseLabel}",
                "listen" => $"Waiting for guest    /    Host {layout.Host}    Guest {layout.Guest}    /    {DefenseLabel}",
                "dial" => "Joining...",
                "paired" or "campaignhost" or "campaignjoin" => ConnectionNote(link),
                _ => "-"
            };
        }
    }

    internal static string ConnectionNote(LinkStatus? sample)
    {
        string phase = sample?.Phase switch
        {
            "stalled" => "Link stalled",
            "live" => "Live",
            "combat" => "Syncing host combat",
            "life" => "Paused  /  KO or revival effects",
            "defense" => "Waiting for group defense",
            "cue" => "Waiting for matching combat controls",
            "qte" => "Waiting for attack QTE",
            "single" => "Waiting for defense",
            "windup" => "Synchronizing attack",
            "damage" => "Waiting for damage results",
            "hit" => "Syncing hit with host",
            "missed" => "Missed attack sync  /  Check both games",
            "conflict" => "Different combat results  /  Reload checkpoint",
            "paused" => "Paused or loading",
            "peer" => "Waiting for peer",
            "controllers" => "Waiting for peer controllers",
            "verify" => "Verifying controllers",
            "enter" => "Other player in battle  /  Enter the same encounter",
            "entering" => "Wait for the other player to enter battle",
            "tower" => "Joining the host's tower trial",
            "enemy" => "Joining the host's encounter",
            "approval" => "Waiting for host turn agreement",
            "shared" => "Host navigating shared screen",
            "opening" => "Following host game menu",
            "transition" => "Waiting for host transition",
            "script" => "Synchronizing scripted transition",
            "scriptError" => "Scripted transitions differ  /  Restart the campaign",
            "outcome" => "Waiting for confirmed battle outcome",
            "painting" => "Host is choosing a tower trial",
            "dialogue" => "Host is in dialogue",
            "menu" => "Host is in a menu",
            "finishing" => "Waiting for both games to finish battle",
            "mismatch" => "Paused  /  Check both games",
            "standby" => "Connected  /  Match test checkpoints",
            _ => "Connected"
        };
        if (sample is {FirstConflict:{} detail,Phase:"conflict" or "scriptError"})
            phase=$"{detail}  /  Restart from host save";
        return sample?.RoundTripMs is long rtt ? $"{phase}    {rtt} ms RTT" : phase;
    }

    void Show(string note)
    {
        message = note;
        until = Environment.TickCount64 + 3800;
    }

    public async Task Choose(string action)
    {
        if (!MenuMailbox.Allowed(Page, action)) return;
        message = null;
        testing = 0;
        if (roster is { Page.Length: > 0 })
        {
            if (action == "test") { testing = Environment.TickCount64 + 6000; return; }
            if (roster.Choose(action, devices.PasteName) is string note) Show(note);
            if (plan!=null && roster.Page is "players" or "guests") roster.Choose("back",devices.PasteName);
            Page = roster.Page == "" ? plan!=null ? Role=="host" ? "roomoptions" : "roomjoin" :
                Role == "host" ? "p1" : "p2" : roster.Page;
            return;
        }
        if (campaign != null)
        {
            if (action == "single" || action == "join" && campaign.Host || action == "host" && !campaign.Host)
            {
                Show(campaign.Host ? "Use Multiplayer then Host in this profile" : "Use Multiplayer then Join in this profile");
                return;
            }
            if (trial!=null)
            {
                if (action=="host") action="room";
                if (action=="size") { Show("This trial needs two PCs"); return; }
                if (action is "pair" or "twohost" or "twoguest" or "sharehost" or "shareguest")
                { Show("Use Host Room for this trial"); return; }
            }
            if (campaign.Started && action != "back")
            {
                Show("Restart the launcher for a fresh campaign");
                return;
            }
        }
        switch (action)
        {
            case "single": Page = "single"; return;
            case "multi": Page = "main"; return;
            case "controllers": Page = "pads"; return;
            case "room":
                if (campaign is not {Host:true}) { Show("Use a private host campaign for rooms"); return; }
                plan=trial==null ? new(3,PadLayout.Pair) : TrialAudit.DefaultPlan(PadLayout.Pair);
                Page="rooms";
                return;
            case "size":
                plan=new(plan!.Count==6?2:plan.Count+1,plan.Layout);
                return;
            case "ports":
                var ports=plan!.Layout==PadLayout.Pair ? PadLayout.TwoHost :
                    plan.Layout==PadLayout.TwoHost ? PadLayout.TwoGuest : PadLayout.Pair;
                plan=trial==null ? new(plan.Count,ports) : TrialAudit.DefaultPlan(ports);
                return;
            case "roomoptions": Page="roomoptions"; return;
            case "nextrole": selected=(ControlRole)(((int)selected+1)%7); return;
            case "nextowner": plan=plan!.Cycle(selected); return;
            case "password":
                if (Role=="join" && !plan!.Locked) { Show("This room uses the invitation only"); return; }
                try
                {
                    var value=password!=null ? null : devices.PasteName();
                    if (value!=null && (Encoding.UTF8.GetByteCount(value) is <1 or >128 || value.Any(char.IsControl)))
                        throw new FormatException();
                    password=value;
                    if (Role=="host") plan=new(plan!.Count,plan.Layout,password!=null,plan.Owners);
                    Show(password==null ? "Passphrase cleared" : "Passphrase pasted. Select again to clear");
                }
                catch (Exception e) when (e is FormatException or InvalidOperationException)
                { Show("Copy a passphrase of 1-128 bytes first"); }
                return;
            case "shared":
                if (campaign is not {Host:true}) { Show("Set up shared reactions on the campaign host"); return; }
                Page="shared";
                return;
            case "players":
                roster!.Open(player!.NameButtons);
                if (plan!=null) roster.Choose("names",devices.PasteName);
                Page = roster.Page;
                return;
            case "host": Page = "layout"; return;
            case "join": Page = "invite"; return;
            case "defense": Page = "defense"; return;
            case "one": Page = player!.Layout.Multi ? "trio" : "duo"; return;
            case "individual" or "seat1" or "seat2" or "seat3":
                Defender = action == "individual" ? 0 : action[^1] - '0';
                Page = "p1";
                return;
            case "back":
                if (Page=="roomoptions") { Page="roomhost"; return; }
                if (Page == "defense") { Page = "p1"; return; }
                if (Page is "duo" or "trio") { Page = "defense"; return; }
                await CloseLink();
                player?.Dispose();
                player = null;
                roster = null;
                pendingInvite = null;
                plan=null;
                password=null;
                selected=ControlRole.Party;
                Defender = 1;
                Role = "idle";
                Page = Page switch
                {
                    "rooms" or "roomhost" => "pads",
                    "roomjoin" => "invite",
                    "single" or "main" => "home",
                    "shared" => "pads",
                    "p1" => "layout",
                    "p2" => "invite",
                    _ => "main"
                };
                return;
            case "reserve" or "pair" or "twohost" or "twoguest" or "sharehost" or "shareguest" or "paste":
                bool host = action != "paste";
                // A failed replacement must never leave Connect targeting the previous host.
                pendingInvite = null;
                try
                {
                    var invite = host ? null : devices.Paste();
                    if (invite is { Defender: null }) { Show("Ask the host for a new in-game lobby invite"); return; }
                    if (!host && trial!=null && invite?.Room is not {Count:2})
                    { Show("Paste a two-PC room invite for this trial"); return; }
                    if (invite?.Room!=null && (campaign==null || player!=null))
                    { Show("Use a private guest campaign and paste from Join"); return; }
                    var layout = action switch
                    {
                        "reserve" => plan!.Layout,
                        "pair" => PadLayout.Pair,
                        "twohost" => PadLayout.TwoHost,
                        "twoguest" => PadLayout.TwoGuest,
                        "sharehost" => PadLayout.SharedHost,
                        "shareguest" => PadLayout.SharedGuest,
                        _ => invite!.Layout
                    };
                    if (layout.Shared && campaign==null) { Show("Use Campaign for shared P2"); return; }
                    if (player != null && player.Layout != layout)
                    {
                        Show("Layout changed. Go back and unplug guest pads first");
                        return;
                    }
                    player ??= devices.Reserve(host, layout);
                    roster ??= new Roster(layout, host, campaign!=null, replaySeed);
                    pendingInvite = invite;
                    Defender = host ? 1 : invite!.Defender ?? 0;
                    Role = host ? "host" : "join";
                    if (!host) plan=invite!.Room;
                    Page = plan!=null ? host ? "roomhost" : "roomjoin" : host ? "p1" : "p2";
                }
                catch (FormatException) { Show("Copy the complete private invite first"); }
                catch (InvalidOperationException e) { Show(e.Message); }
                catch (Exception e) when (e.GetType().Namespace?.StartsWith("Nefarius.") == true)
                { Show("Check the ViGEmBus driver"); }
                return;
        }
        if (player == null || !player.Check.Ready) return;
        if (action is "open" or "connect" && campaign is { Isolated: false })
        {
            Show("Private profile unconfirmed. Restart campaign");
            return;
        }
        try
        {
            switch (action)
            {
                case "test": testing = Environment.TickCount64 + 6000; break;
                case "open":
                    server = new Server(devices.Bind(), player.Layout, Defender,plan);
                    stop = new();
                    if (plan!=null)
                    {
                        room=new(plan);
                        enrolling=room.Host(server,build,roster!,password,stop.Token);
                    }
                    else handshake = roster!.Exchange(server.Accept(build, stop.Token), stop.Token, campaign);
                    Page = "listen";
                    break;
                case "copy":
                    devices.Copy(server!.Invite);
                    Show("Invite copied. Share privately");
                    break;
                case "connect":
                    if (pendingInvite == null) { Show("Paste an invite first"); break; }
                    if (plan?.Locked==true && password==null) { Show("Copy the room passphrase and choose Passphrase first"); break; }
                    stop = new();
                    if (plan!=null)
                    {
                        room=new(plan);
                        enrolling=room.Join(pendingInvite,build,roster!,password,simulation,stop.Token);
                    }
                    else handshake = roster!.Exchange(Server.Join(pendingInvite, build, stop.Token, simulation: simulation), stop.Token, campaign);
                    Page = "dial";
                    break;
            }
        }
        catch (FormatException) { Show("Copy the complete private invite first"); }
        catch (InvalidOperationException e) { Show(e.Message); }
        catch (SocketException) { Show("Could not listen on Tailscale port 3334"); }
    }

    public async Task Advance()
    {
        if (roster is { Page.Length: > 0 })
        {
            roster.Poll(player!.NameButtons);
            if (roster.Page != Page) { Page = roster.Page; message = null; }
        }
        if (handshake?.IsCompleted != true && enrolling?.IsCompleted!=true && play?.IsCompleted != true) return;
        try
        {
            if (enrolling!=null)
            {
                await enrolling;
                enrolling=null;
                var invitation=campaign!.Host ? server!.Invite : pendingInvite!;
                server?.Dispose();
                server=null;
                message=null;
                testing=0;
                Defender=room!.Defender;
                Page=campaign!.Page;
                report=new(campaign.Host,RoomAdmission.Build(build),player!.Layout,invitation.Pin);
                trial?.Enrolled(room.Plan,report,player);
                play=room.Start(campaign,player,s=>link=s,report,stop!.Token);
                return;
            }
            if (handshake != null)
            {
                peer = await handshake;
                handshake = null;
                Page = campaign?.Page ?? "paired";
                message = null;
                testing = 0;
                campaignLink = campaign == null ? null : campaign.Host
                    ? new CampaignRoom(campaign,roster!.Bind([],Defender)).Pair()
                    : new CampaignLink(campaign);
                campaign?.Connected();
                if (campaign!=null) report=new(campaign.Host,build,player!.Layout,
                    campaign.Host ? server!.Invite.Pin : pendingInvite!.Pin);
                play = new Session(Role == "host", player!, _ => { }, s => link = s, campaignLink, Defender, roster!.Heroes,report).Run(peer, stop!.Token);
                return;
            }
            await play!;
        }
        catch (Exception e) when (e is IOException or SocketException or AuthenticationException or
            InvalidDataException or TimeoutException or OperationCanceledException)
        {
            Show(e switch
            {
                InvalidDataException when campaignLink != null => "Checkpoint rejected. Check private profile and restart",
                InvalidDataException when campaign != null => "Check private profiles, players and campaign builds",
                InvalidDataException => "Check both game and co-op builds",
                AuthenticationException => "Invitation rejected",
                TimeoutException => "Timed out. Check Tailscale and host",
                _ => "Connection closed"
            });
            if (server != null && handshake != null)
            {
                // An incomplete TCP probe must not invalidate the host invitation.
                handshake = roster!.Exchange(server.Accept(build, stop!.Token), stop.Token, campaign);
                return;
            }
        }
        await CloseLink();
        Page = plan!=null ? Role=="host" ? "roomhost" : "roomjoin" : Role == "host" ? "p1" : "p2";
    }

    async Task CloseLink()
    {
        if (stop == null) return;
        await stop.CancelAsync();
        try
        {
            if (enrolling!=null) await enrolling;
            if (handshake != null) (await handshake).Dispose();
            if (play != null) await play;
        }
        catch (Exception e) when (e is IOException or SocketException or OperationCanceledException or
            TimeoutException or AuthenticationException or InvalidDataException) { }
        finally
        {
            room?.Dispose();
            room=null;
            enrolling=null;
            peer?.Dispose();
            server?.Dispose();
            stop.Dispose();
            peer = null;
            server = null;
            handshake = null;
            play = null;
            stop = null;
            link = null;
            campaignLink = null;
            if (campaign!=null) report?.Save(campaign.UserDir);
            report=null;
        }
    }

    public async ValueTask DisposeAsync()
    {
        try { await CloseLink(); }
        finally { player?.Dispose(); }
    }
}
