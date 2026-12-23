using System.Net.Security;
using System.Text;

namespace NativeCoop;

// Slot numbers are fixed by the authenticated layout. Names are display
// labels only. The host supplies the room and three ordered party positions.
internal sealed class Roster(PadLayout layout, bool host, bool privateCampaign=false,uint? replaySeed=null)
{
    readonly string[] names = ["P1", "P2", "P3"];
    readonly int first = layout.First(host), count = layout.Count(host);
    internal string[] LocalNames => names.Skip(first).Take(count).ToArray();
    internal string Title => title;
    string title = "Expedition";
    string slots = layout.Multi ? "123" : "121";
    // Numeric order matches ControlRole and the bridge's hardcoded IDs.
    // Zero follows the ordinary position. A named seat overrides it only
    // while that character is in the current party.
    string heroes = "000000";
    int selected;
    internal bool AvailableOnly { get; private set; }
    internal string Heroes => AvailableOnly ? "000000" : heroes;
    string Header => "R"+(layout.Shared ? "+" : "")+(AvailableOnly ? "!" : "");
    internal string ForSession(CampaignRoles? roles)
    {
        if (roles is not {Revision:>0}) return Prefix;
        string updated=roles.Heroes=="000000" ? slots : slots+"."+roles.Heroes;
        return $"{Header}{updated}@{roles.Revision}.{roles.Changed}/{title}/{string.Join('/', names.Take(layout.Total))}|";
    }
    string Positions => Heroes=="000000" ? slots : slots+"."+Heroes;
    string Owner => heroes[selected]=='0' ? "Follow slot" :
        $"{layout.Label(heroes[selected]-'0')} {names[heroes[selected]-'1']}";
    // Gameplay entropy only. Never derive this from an invitation or a save.
    internal string? RollSeed { get; private set; }
    int editing;
    string draft = "";
    int pressed;
    public string Page { get; private set; } = "";
    public string Prefix => $"{Header}{Positions}/{title}/{string.Join('/', names.Take(layout.Total))}|";
    public string Line => $"{title}   /   " + string.Join("   ", names.Take(layout.Total)
        .Select((n, i) => n == $"P{i+1}" ? n : $"P{i+1} {n}"));
    string Assignments => string.Join("    ", slots.Select((s,i) => $"Slot {i+1}  {names[s-'1']} ({layout.Label(s-'0')})"));
    public string Note => Page switch
    {
        "players" or "guests" => $"{Line}   /   Press Y on your pad to name it",
        "names" => $"Your pads  {layout.Slots(host)}   /   {Line}",
        "slots" => Assignments + "   /   Select to cycle",
        "policy" => !privateCampaign ? "Availability requires a private campaign" :
            AvailableOnly ? "Available only   /   Assign on Team after loading" : "All characters   /   Reserve a role in advance",
        "heroes" when AvailableOnly => "Available only   /   Assign after loading on Team   /   Lobby roles inactive",
        "heroes" => $"{(ControlRole)(selected+1)}   /   {Owner}   /   All characters",
        _ => $"{(editing<0 ? "Lobby" : $"P{editing+1}")}    {draft}_    {draft.Length}/12"
    };

    internal static bool Valid(string value) => value.Length is >= 1 and <= 12 && value.Trim() == value &&
        value.All(c => char.IsAsciiLetterOrDigit(c) || c is ' ' or '-' or '_');

    // The wheel has three subgroups of three letters per page. The other
    // actions stay in the original title screen's four-button navigation.
    const string Letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ ";
    internal static bool Allowed(string page, string action) => (page,action) switch
    {
        ("players","names" or "slots" or "heroes" or "test" or "back") or
        ("heroes","nextHero" or "nextPad" or "policy" or "test" or "back") or
        ("policy","restrict" or "test" or "back") or
        ("guests","names" or "test" or "back") or
        ("names","local1" or "local2" or "title" or "back") or
        ("slots","slot1" or "slot2" or "slot3" or "back") or
        ("edit","pasteName" or "keys" or "save" or "back") or
        ("keys","range0" or "range1" or "range2" or "more") or
        ("more","erase" or "clear" or "keys" or "done") => true,
        (['r','a','n','g','e', >= '0' and <= '2'], _) =>
            action == "back" || action is ['s','e','t', >= '0' and <= '8'] && (action[3]-'0')/3 == page[5]-'0',
        (['s','e','t', >= '0' and <= '8'], _) =>
            action is "back" or "key0" or "key1" or "key2",
        _ => false
    };

    public void Open(int held)
    {
        pressed = held;
        Page = host ? "players" : "guests";
    }

    void Edit(int index)
    {
        editing = index;
        draft = "";
        Page = "edit";
    }

    public void Poll(int buttons)
    {
        int fresh = buttons & ~pressed;
        pressed = buttons;
        if (Page is not ("players" or "guests" or "names")) return;
        for (int i=first; i<first+count; i++)
            if ((fresh & (1<<i)) != 0) { Edit(i); return; }
    }

    public string? Choose(string action, Func<string> paste)
    {
        if (!Allowed(Page, action)) return null;
        switch (action)
        {
            case "restrict":
                if (!host || !privateCampaign) return "Available in host campaigns only";
                AvailableOnly=!AvailableOnly;
                break;
            case "nextHero" or "nextPad" when AvailableOnly:
                return "Use the Team overview after loading to assign available characters";
            case "nextHero":
                selected=(selected+1)%heroes.Length;
                break;
            case "nextPad":
                var updated=heroes.ToCharArray();
                updated[selected]=(char)('0'+(heroes[selected]-'0'+1)%(layout.Total+1));
                heroes=new(updated);
                break;
            case "local1" or "local2":
                int i = action[^1]-'1';
                if (i >= count) return "Only one local controller in this layout";
                Edit(first+i);
                break;
            case "title":
                if (!host) return "Only the host names the lobby";
                Edit(-1);
                break;
            case "slot1" or "slot2" or "slot3":
                int pos = action[^1]-'1';
                var next = slots.ToCharArray();
                next[pos] = (char)('1' + (next[pos]-'0') % layout.Total);
                slots = new(next);
                break;
            case "pasteName":
                string text;
                try { text = paste(); }
                catch (Exception e) when (e is FormatException or InvalidOperationException)
                { return "Copy a short name first"; }
                if (!Valid(text)) return "Use 1-12 letters, numbers, spaces, - or _";
                draft = text;
                break;
            case "key0" or "key1" or "key2":
                if (draft.Length < 12) draft += Letters[(Page[3]-'0')*3 + action[^1]-'0'];
                Page = "keys";
                break;
            case "erase": if (draft.Length>0) draft = draft[..^1]; Page = "keys"; break;
            case "clear": draft = ""; Page = "keys"; break;
            case "done": Page = "edit"; break;
            case "save":
                if (!Valid(draft)) return "Enter 1-12 characters without outer spaces";
                if (editing<0) title = draft; else names[editing] = draft;
                Page = "names";
                break;
            case "back":
                Page = Page switch
                {
                    "players" or "guests" => "",
                    "edit" => "names",
                    "policy" => "heroes",
                    "names" or "slots" or "heroes" => host ? "players" : "guests",
                    _ when Page.StartsWith("set") => $"range{(Page[3]-'0')/3}",
                    _ => "keys"
                };
                break;
            default: Page = action; break;
        }
        return null;
    }

    // Convert the approved two-machine lobby exactly once when the host
    // supplies the first party. Future reorders keep grants on the hero.
    internal CharacterGrants Bind(ControlRole[] party,int defender,bool availableOnly=true)
    {
        if (party.Length>3 || defender<0 || defender>layout.Total)
            throw new InvalidDataException("Unavailable party or defender");
        var room=new CharacterGrants(title,layout.Total,availableOnly,party);
        ControllerId Pad(int index) => index<layout.Host ? new(0,index) : new(1,index-layout.Host);
        room.Connect(1);
        for (int i=0;i<layout.Total;i++)
        {
            var pad=Pad(i);
            if (!room.PressY(pad.Pc,pad.Port) || !room.EnterName(pad.Pc,pad.Port,names[i]))
                throw new InvalidDataException("Invalid named controller");
        }
        if (party.Length>0 && !room.SetParty(0,room.Revision,party)) throw new InvalidDataException("Invalid party order");
        ControllerId[] Owners(int seat) => layout.Shared && seat==2
            ? [Pad(1),Pad(layout.Partner-1)] : [Pad(seat-1)];
        for (int i=0;i<party.Length;i++)
        {
            char choice=Heroes[(int)party[i]-1];
            int seat=(choice=='0' ? slots[i] : choice)-'0';
            if (!room.Assign(0,room.Revision,party[i],Owners(seat)))
                throw new InvalidDataException("Missing controller");
        }
        if (defender==0) room.SetDefense(0,true,room.Revision);
        else if (defender!=1) room.Assign(0,room.Revision,ControlRole.Party,Owners(defender));
        if (!room.Start(0)) throw new InvalidDataException("Incomplete roster");
        return room;
    }

    internal byte[] Encode()
    {
        if (host) RollSeed = (replaySeed ?? (uint)Random.Shared.NextInt64(1L << 32)).ToString("X8");
        var fields = new[] { "R2", host ? title : "-", host ? Positions + (AvailableOnly ? "!" : "") : "-", host ? RollSeed! : "-" }
            .Concat(names.Skip(first).Take(count));
        var body = Encoding.ASCII.GetBytes(string.Join('|', fields));
        return [(byte)body.Length, .. body];
    }

    internal void Accept(byte[] body)
    {
        var fields = Encoding.ASCII.GetString(body).Split('|');
        bool restricted=fields.Length>2 && fields[2].EndsWith('!');
        if (restricted)
        {
            if (host || !privateCampaign || fields[2].Length!=4)
                throw new InvalidDataException("Invalid available-character policy");
            fields[2]=fields[2][..3];
        }
        bool ValidPositions(string text) =>
            (text.Length==3 || text.Length==10 && text[3]=='.' && text[4..]!="000000" &&
                text[4..].All(c=>c>='0' && c<='0'+layout.Total)) &&
            text[..3].All(c=>c>='1' && c<='0'+layout.Total);
        if (fields.Length != 4 + layout.Count(!host) || fields[0] != "R2" ||
            !fields.Skip(4).All(Valid) || (host ? fields[1] != "-" || fields[2] != "-" || fields[3] != "-" :
            !Valid(fields[1]) || !ValidPositions(fields[2]) ||
            fields[3].Length != 8 || !fields[3].All(char.IsAsciiHexDigitUpper)))
            throw new InvalidDataException("Invalid lobby roster");
        if (!host)
        {
            AvailableOnly=restricted;
            title=fields[1];
            slots=fields[2][..3];
            heroes=fields[2].Length==3 ? "000000" : fields[2][4..];
            RollSeed=fields[3];
        }
        Array.Copy(fields, 4, names, layout.First(!host), fields.Length-4);
    }

    public async Task<SslStream> Exchange(Task<SslStream> handshake, CancellationToken ct, ICampaignEndpoint? campaign=null)
    {
        var peer = await handshake;
        try
        {
            using var timer = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timer.CancelAfter(TimeSpan.FromSeconds(8));
            await peer.WriteAsync(Encode(), timer.Token);
            var size = new byte[1];
            await peer.ReadExactlyAsync(size, timer.Token);
            if (size[0] is 0 or > 64) throw new InvalidDataException("Bad roster length");
            var body = new byte[size[0]];
            await peer.ReadExactlyAsync(body, timer.Token);
            Accept(body);
            if (campaign!=null)
                await CampaignAdmission.Confirm(campaign,[peer],Prefix+RollSeed,timer.Token);
            return peer;
        }
        catch { peer.Dispose(); throw; }
    }
}
