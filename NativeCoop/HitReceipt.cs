using System.Globalization;

namespace NativeCoop;

// A proposal belongs to one exact, ordered damage notification. The guest
// echoes the host's ticket. Only that host can commit it. Keep the paired
// revision numbers after release so a delayed commit can reach the guest.
internal sealed record HitReceipt(char Phase, int Serial, int Start, int Peer, string Evidence, string? Outcome=null)
{
    public bool Waiting => Phase != 'r';

    public static HitReceipt Parse(string text, BattleResult b, int owner)
    {
        static uint Field(string s, uint max = int.MaxValue)
        {
            if (!uint.TryParse(s, NumberStyles.None, CultureInfo.InvariantCulture, out uint n) ||
                n > max || s.Length > 1 && s[0]=='0')
                throw new InvalidDataException("Invalid hit receipt field");
            return n;
        }
        static void Health(string s)
        {
            if (s.Length is < 8 or > 17 || s[^7]!='.' || s.Length>8 && s[0]=='0' ||
                !decimal.TryParse(s, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var hp) ||
                hp<0 || hp>int.MaxValue || hp.ToString("F6",CultureInfo.InvariantCulture)!=s)
                throw new InvalidDataException("Invalid hit health");
        }
        var f = text.Split(',');
        if (f.Length is not (4 or 5 or 16 or 17) || f[0] is not ("p" or "a" or "r"))
            throw new InvalidDataException("Invalid hit receipt");
        char phase = f[0][0];
        int serial = (int)Field(f[1],512), start = (int)Field(f[2]), peer = (int)Field(f[3]);
        if (serial == 0 || serial > b.Damage.Length/3 || start == 0 || start > b.Revision ||
            (peer == 0) != (phase == 'p') || phase == 'a' && b.Host ||
            (phase == 'r') != (f.Length <= 5))
            throw new InvalidDataException("Invalid hit ticket");
        string? outcome=null;
        bool queued=f.Length==17 && f[16].StartsWith('q');
        if (!queued && f.Length is 5 or 17)
        {
            outcome=f[^1];
            if (phase=='p' || outcome.Split('.',3) is not [var actor,var seat,var hp] ||
                Field(actor,32)==0 || Field(seat,3)==0 || hp=="0.000000")
                throw new InvalidDataException("Invalid committed impact");
            Health(hp);
        }
        if (phase == 'r') return new(phase,serial,start,peer,"",outcome);

        // Roster slots are one-based. Reason and critical flag are in the
        // existing damage history. The final notification must be this hit.
        int count = b.Kinds.Length;
        int index = (int)Field(f[4],512), source = (int)Field(f[5],(uint)count), target = (int)Field(f[6],(uint)count);
        if (index*3 != b.Damage.Length || source == 0 || target == 0 || source != owner ||
            b.Kinds[source-1] != 'e' || b.Kinds[target-1] != 'p' || b.Life.Contains('q') ||
            // A terminal KO can clear the live target and its cue. A living
            // target still needs the acknowledged single-defense opening.
            !(b is { Cue:'s', Opening.Phase:'a' } || b.Cue=='-' && b.Life[target-1]=='d'))
            throw new InvalidDataException("Wrong impact identity");
        Field(f[7],4095); // zero-based occurrence
        uint word = Field(f[8],uint.MaxValue), threshold = Field(f[9],100000000);
        // Only reject a contradiction visible at display precision. The
        // bridge checks the actual unrounded comparison on the game thread.
        ulong draw = ((2UL*word+1)*100000000UL + (1UL<<32)) >> 33;
        if (draw != threshold && (draw < threshold) != (b.Damage[^1]=='1'))
            throw new InvalidDataException("Wrong shared critical result");
        Health(f[10]); Health(f[11]); // target HP at getter and damage return
        Field(f[12]); Field(f[13]); // target shields at those same boundaries
        Field(f[14],1);
        var shields = f[15].Split('.');
        if (shields.Length != count) throw new InvalidDataException("Wrong shield roster");
        foreach (var item in shields) Field(item);
        if (queued)
        {
            if (b.Cue!='-' || b.Life[target-1]!='d' || f[11]!="0.000000" ||
                f[16][1..].Split('.',3) is not [var dst,var src,var amount] ||
                Field(dst,(uint)count)!=target || Field(src,(uint)count)==0 || b.Kinds[int.Parse(src)-1]=='x' ||
                amount.Length>25 || !double.TryParse(amount,NumberStyles.AllowDecimalPoint | NumberStyles.AllowExponent,
                    CultureInfo.InvariantCulture,out var hp) || !(hp>0 && hp<=int.MaxValue))
                throw new InvalidDataException("Invalid pending revival");
        }
        return new(phase,serial,start,peer,string.Join(',',f[4..(queued?17:16)]),outcome);
    }

    public static bool Aligned(HitReceipt? a, HitReceipt? b) =>
        a == null ? b == null : b != null && !a.Waiting && !b.Waiting &&
        a.Serial == b.Serial && a.Start == b.Peer && b.Start == a.Peer && a.Outcome == b.Outcome;

    // These comparisons apply to frozen proposals only. Compare identities
    // and vitals on the same roster, excluding continuously moving initiative.
    internal static bool SameContext(State a, State b) =>
        a.Context == b.Context && a.Action == b.Action &&
        a.Battle is {} x && b.Battle is {} y && x.SameBattle(y) && x.SameLife(y) &&
        x.Defense == y.Defense && x.Damage == y.Damage && x.SameTargets(y) &&
        x.SameCue(y) && x.SameOpening(y);

    static bool SameObservation(State a, State b) =>
        SameContext(a,b) && a.Vitals==b.Vitals && a.Battle!.Hit!.Evidence==b.Battle!.Hit!.Evidence;

    public static bool Conflict(State a, State b, int hosts=1)
    {
        if (a.Battle?.Hit is not {} x || b.Battle?.Hit is not {} y ||
            a.MapKey != b.MapKey || a.Battle.Encounter != b.Battle.Encounter ||
            a.Battle.Host == b.Battle.Host || x.Serial != y.Serial) return false;
        if (x.Peer != 0 && x.Peer != y.Start || y.Peer != 0 && y.Peer != x.Start) return true;
        if (!x.Waiting || !y.Waiting)
            return x.Phase=='p' || y.Phase=='p' || x.Outcome!=y.Outcome;
        var (host,guest)=a.Battle.Host ? (a,b) : (b,a);
        var echo=guest.Battle!.Hit!;
        var outcome=HostImpact.Resolve(host,guest,hosts)?.Token;
        return echo.Phase=='a' && echo.Outcome!=outcome || outcome==null && !SameObservation(a,b);
    }

    // The bridge only accepts a command for its current local ticket.
    // 1 = guest acknowledges an offer, 2 = host commits, 3 = guest releases.
    public static string? Signal(State local, State remote, int hosts=1)
    {
        if (local.Script!=null || remote.Script!=null) return null;
        if (local.Battle?.Hit is not { Waiting:true } x || remote.Battle?.Hit is not {} y ||
            local.Battle.Host == remote.Battle.Host || local.MapKey != remote.MapKey ||
            local.Battle.Encounter != remote.Battle.Encounter || x.Serial != y.Serial ||
            Conflict(local,remote,hosts)) return null;
        int decision = (local.Battle.Host,x.Phase,y.Phase) switch
        {
            (false,'p','p') => 1,
            (true,'p','a') => 2,
            (false,'a','r') => 3,
            _ => 0
        };
        if (decision==0) return null;
        var (host,guest)=local.Battle.Host ? (local,remote) : (remote,local);
        var outcome=decision==3 ? y.Outcome : HostImpact.Resolve(host,guest,hosts)?.Token;
        string commit=outcome==null ? "" : $"H{outcome} ";
        return $"I{x.Serial}.{x.Start}.{y.Start}.{decision} {commit}W0.0.0 ";
    }
}
