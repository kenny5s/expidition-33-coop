using System.Net.Security;
using System.Text;

namespace NativeCoop;

// Slot numbers are fixed by the authenticated layout. Names are display
// labels only. The host supplies the room and three ordered party positions.
internal sealed class Roster(PadLayout layout, bool host)
{
    readonly string[] names = ["P1", "P2", "P3"];
    readonly int first = layout.First(host), count = layout.Count(host);
    string title = "Expedition";
    string slots = layout.Multi ? "123" : "121";
    // Gameplay entropy only. Never derive this from an invitation or a save.
    internal string? RollSeed { get; private set; }
    int editing;
    string draft = "";
    int pressed;
    public string Page { get; private set; } = "";
    public string Prefix => $"R{slots}/{title}/{string.Join('/', names.Take(layout.Total))}|";
    public string Line => $"{title}   /   " + string.Join("   ", names.Take(layout.Total)
        .Select((n, i) => n == $"P{i+1}" ? n : $"P{i+1} {n}"));
    string Assignments => string.Join("    ", slots.Select((s,i) => $"Slot {i+1}  {names[s-'1']} (P{s})"));
    public string Note => Page switch
    {
        "players" or "guests" => $"{Line}   /   Press Y on your pad to name it",
        "names" => $"Your pads  {layout.Slots(host)}   /   {Line}",
        "slots" => Assignments + "   /   Select to cycle",
        _ => $"{(editing<0 ? "Lobby" : $"P{editing+1}")}    {draft}_    {draft.Length}/12"
    };

    static bool Valid(string value) => value.Length is >= 1 and <= 12 && value.Trim() == value &&
        value.All(c => char.IsAsciiLetterOrDigit(c) || c is ' ' or '-' or '_');

    // The wheel has three subgroups of three letters per page. The other
    // actions stay in the original title screen's four-button navigation.
    const string Letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ ";
    internal static bool Allowed(string page, string action) => (page,action) switch
    {
        ("players","names" or "slots" or "test" or "back") or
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
                    "names" or "slots" => host ? "players" : "guests",
                    _ when Page.StartsWith("set") => $"range{(Page[3]-'0')/3}",
                    _ => "keys"
                };
                break;
            default: Page = action; break;
        }
        return null;
    }

    internal byte[] Encode()
    {
        if (host) RollSeed = Random.Shared.NextInt64(1L << 32).ToString("X8");
        var fields = new[] { "R2", host ? title : "-", host ? slots : "-", host ? RollSeed! : "-" }
            .Concat(names.Skip(first).Take(count));
        var body = Encoding.ASCII.GetBytes(string.Join('|', fields));
        return [(byte)body.Length, .. body];
    }

    internal void Accept(byte[] body)
    {
        var fields = Encoding.ASCII.GetString(body).Split('|');
        if (fields.Length != 4 + layout.Count(!host) || fields[0] != "R2" ||
            !fields.Skip(4).All(Valid) || (host ? fields[1] != "-" || fields[2] != "-" || fields[3] != "-" :
            !Valid(fields[1]) || fields[2].Length != 3 || fields[2].Any(c => c<'1' || c>'0'+layout.Total) ||
            fields[3].Length != 8 || !fields[3].All(char.IsAsciiHexDigitUpper)))
            throw new InvalidDataException("Invalid lobby roster");
        if (!host) { title = fields[1]; slots = fields[2]; RollSeed = fields[3]; }
        Array.Copy(fields, 4, names, layout.First(!host), fields.Length-4);
    }

    public async Task<SslStream> Exchange(Task<SslStream> handshake, CancellationToken ct)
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
            return peer;
        }
        catch { peer.Dispose(); throw; }
    }
}
