using System.Globalization;

namespace NativeCoop;

// Each game names an opening by the first local bridge revision that held
// the windup. Clocks and revision numbers need not match across machines.
internal sealed record Windup(char Phase, int Start, int Peer)
{
    internal static Windup Parse(string text, int revision)
    {
        static bool Index(string value, out int number) =>
            int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out number) &&
            (number == 0 ? value == "0" : value[0] != '0');
        if (text.Length < 4 || text[0] is not ('w' or 'a' or 'x') ||
            text[1..].Split('.') is not [var local, var remote] ||
            !Index(local,out int start) || start == 0 || start > revision ||
            !Index(remote,out int peer) || text[0] == 'a' && peer == 0)
            throw new InvalidDataException("Invalid combat opening");
        return new(text[0],start,peer);
    }

    public bool Bound(Windup other) => Peer == other.Start && other.Peer == Start;
    public bool Live(Windup other) => Phase == 'a' && other.Phase == 'a' && Bound(other);

    // 0 = wait, 1 = echo this peer once, 2 = both games echoed the pair.
    public int Decision(Windup other)
    {
        if (Phase != 'w' || other.Phase == 'x') return 0;
        if (Bound(other)) return 2;
        return Peer == 0 && other.Phase == 'w' && (other.Peer == 0 || other.Peer == Start) ? 1 : 0;
    }
}

// Every NotifyListeners post-callback contributes one reason byte (hex)
// and one critical flag. This is evidence of agreement, never a damage command.
internal sealed record BattleOutcome(int Encounter, int LastTurn, string Damage, int Result = 0)
{
    internal static string ReadDamage(string value)
    {
        if (value.Length is 0 or > 1536 || value.Length % 3 != 0)
            throw new InvalidDataException("Bad damage history length");
        for (int i=0; i<value.Length; i+=3)
            if (!char.IsAsciiHexDigitUpper(value[i]) || !char.IsAsciiHexDigitUpper(value[i+1]) ||
                value[i+2] is not ('0' or '1'))
                throw new InvalidDataException("Bad damage observation");
        return value;
    }

    public static BattleOutcome Parse(string field)
    {
        var parts=field.Split(':');
        if (parts.Length==4 && parts[3] is not ("1" or "2" or "3")) throw new InvalidDataException("Bad result kind");
        if (!field.StartsWith('!') || parts.Length is not (3 or 4)) throw new InvalidDataException("Bad encounter result");
        string encounter=parts[0][1..],turn=parts[1],hits=parts[2];
        if (!int.TryParse(encounter,NumberStyles.None,CultureInfo.InvariantCulture,out int n) || encounter[0]=='0' ||
            !int.TryParse(turn,NumberStyles.None,CultureInfo.InvariantCulture,out int t) || turn.Length>1 && turn[0]=='0')
            throw new InvalidDataException("Bad encounter result");
        return new(n,t,hits=="-" ? "" : ReadDamage(hits),parts.Length==4 ? parts[3][0]-'0' : 0);
    }
}

// Compact metadata for the complete, sorted roster which follows it. References
// are one-based indices in that roster. They never identify arbitrary UObjects.
internal sealed record BattleResult(bool Host, int Encounter, int Revision,
    string Kinds, string Life, string Defense, string Targets, string Acquired, string Single,
    string Events, string Shape, char Cue, int Seat, string Reactions, Windup? Opening = null, string Damage = "",
    HitReceipt? Hit = null, TowerTrial? Trial = null, WorldEnemy? Enemy = null, int IndividualMask = 0)
{
    public int Defender => Cue == 'g' ? Seat : 0;
    public static BattleResult Parse(string word, int count)
    {
        string[] f = word.Split(':');
        static bool Number(string value, out int n) =>
            int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out n) &&
            n > 0 && value[0] != '0';
        if (f.Length is not (10 or 12 or 13) || f[0] is not ("!H" or "!G") ||
            !Number(f[1], out int battle) || !Number(f[2], out int seq) ||
            f[3].Length != count || f[3].Any(c => c is not ('p' or 'e' or 'x')) ||
            f[4].Length != count || f[4].Any(c => c is not ('a' or 'd' or 'q' or 'x')) ||
            f[5].Length != count || f[5].Any(c => c is < '0' or > '3'))
            throw new InvalidDataException("Bad combat snapshot");
        for (int i = 0; i < count; i++)
            if ((f[3][i] == 'x') != (f[4][i] == 'x'))
                throw new InvalidDataException("Bad combat role");
        var shape = new System.Text.StringBuilder();
        for (int i = 6; i <= 8; i++)
        {
            shape.Append(':');
            if (f[i] == "-") continue;
            var indices = f[i].Split(',');
            if (indices.Length > (i == 8 ? 1 : 32)) throw new InvalidDataException("Too many targets");
            foreach (var s in indices)
            {
                if (!Number(s, out int n) || n > count || f[3][n - 1] == 'x' || i == 7 && f[3][n - 1] != 'p')
                    throw new InvalidDataException("Bad combat target");
                shape.Append(f[3][n - 1]).Append(f[4][n - 1]);
                // Never redirect a revival to a different fallen character.
                if (f[4][n - 1] != 'a') shape.Append(n);
            }
        }
        var history = f[9].Split('#',2);
        var damage = history.Length == 2 ? BattleOutcome.ReadDamage(history[1]) : "";
        if (history[0] != "-")
        {
            var events = history[0].Split(',');
            if (events.Length > 128 || events.Any(e => e.Length < 2 || e[0] is not ('d' or 'r') ||
                (e[1] == '.' ? !State.Name(e[2..]) :
                    !Number(e[1..], out int n) || n > count || f[3][n - 1] == 'x')))
                throw new InvalidDataException("Bad combat history");
        }
        int seat = 0, individual = 0;
        char cue = '-';
        string reactions = "-";
        if (f.Length >= 12)
        {
            if (f[10] is not [('g' or 's' or 'q' or 't'), >= '1' and <= '3'] &&
                !(f[10] is ['i', >= '1' and <= '7'] && f[11]=="-" && f.Length==12))
                throw new InvalidDataException("Bad combat controller");
            cue = f[10][0];
            seat = f[10][1] - '0';
            if (cue=='i') (individual,seat)=(seat,0);
            reactions = f[11];
            if (cue == 't' && reactions != "-") throw new InvalidDataException("Input choice cannot report a hit");
            string? singleHero = null;
            if (cue == 's')
            {
                foreach (string index in f[6..9].SelectMany(list => list.Split(',')))
                {
                    if (index == "-") continue;
                    var id = int.Parse(index, CultureInfo.InvariantCulture) - 1;
                    if (f[3][id] != 'p' || f[4][id] != 'a') continue;
                    if (singleHero != null && singleHero != index)
                        throw new InvalidDataException("More than one living single defense target");
                    singleHero = index;
                }
                if (singleHero == null) throw new InvalidDataException("Missing single defense target");
            }
            if (reactions != "-")
            {
                var hits = reactions.Split(',');
                if (hits.Length > 128) throw new InvalidDataException("Too many combat observations");
                foreach (var hit in hits)
                {
                    if (hit.Length < 2) throw new InvalidDataException("Empty observation");
                    if (cue == 'q')
                    {
                        // Blueprint track indices are zero-based. A silent prompt has no result.
                        if (hit[0] is not ('s' or 'f' or 'p') ||
                            hit[1..] != "0" && (!Number(hit[1..], out int track) || track > 255))
                            throw new InvalidDataException("Bad attack QTE observation");
                    }
                    else if (hit[0] is not ('p' or 'd' or 'h' or 'n') && !(cue=='g' && hit[0]=='j' && f.Length==13) ||
                        !Number(hit[1..], out int n) || n > count || f[3][n - 1] != 'p' ||
                        singleHero != null && hit[1..] != singleHero)
                        throw new InvalidDataException("Bad defense observation");
                }
            }
        }
        var opening = f.Length == 13 ? Windup.Parse(f[12],seq) : null;
        if (opening != null && (cue == 't' || opening.Phase == 'w' && reactions != "-"))
            throw new InvalidDataException("Invalid windup phase");
        return new(f[0] == "!H", battle, seq, f[3], f[4], f[5], f[6], f[7], f[8], history[0], shape.ToString(), cue, seat, reactions, opening, damage,IndividualMask:individual);
    }

    public bool SameBattle(BattleResult other) =>
        Encounter == other.Encounter && Trial == other.Trial && Enemy == other.Enemy && Kinds == other.Kinds;

    public bool SameLife(BattleResult other) =>
        Life == other.Life && !Life.Contains('q') && Events == other.Events;

    public bool SameCue(BattleResult other) => Cue == other.Cue && Seat == other.Seat &&
        IndividualMask==other.IndividualMask && Reactions == other.Reactions;

    public bool SameTargets(BattleResult other) =>
        Targets == other.Targets && Acquired == other.Acquired && Single == other.Single;

    // Different targets can imply different owners. Only allow retargeting
    // before either side saw a hit. Never infer a controller from a packet.
    public bool CanRetarget(BattleResult other) => Cue == 's' && other.Cue == 's' &&
        Reactions == "-" && other.Reactions == "-" && !SameTargets(other);

    public bool SameOpening(BattleResult other) => Opening == null ? other.Opening == null :
        other.Opening != null && Opening.Live(other.Opening);

    bool SameAction(BattleResult other) => SameBattle(other) && SameLife(other) &&
        SameCue(other) && Damage == other.Damage && SameTargets(other);

    public bool Aligned(BattleResult other) => HitReceipt.Aligned(Hit,other.Hit) &&
        SameAction(other) && SameOpening(other);

    // A later sample on this PC still has the original ticket orientation.
    // Only the opposite PC reverses the opening and hit revision pairs.
    public bool Continues(BattleResult next) => Host == next.Host && SameAction(next) &&
        Hit == next.Hit && Hit?.Waiting != true && Opening == next.Opening &&
        (Opening == null || Opening.Phase == 'a');
}
