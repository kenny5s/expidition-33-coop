using System.Globalization;

namespace NativeCoop;

// Compact metadata for the complete, sorted roster which follows it. References
// are one-based indices in that roster. They never identify arbitrary UObjects.
internal sealed record BattleResult(bool Host, int Encounter, int Revision,
    string Kinds, string Life, string Defense, string Targets, string Acquired, string Single,
    string Events, string Shape, char Cue, int Seat, string Reactions)
{
    public int Defender => Cue == 'g' ? Seat : 0;
    public static BattleResult Parse(string word, int count)
    {
        string[] f = word.Split(':');
        static bool Number(string value, out int n) =>
            int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out n) &&
            n > 0 && value[0] != '0';
        if (f.Length is not (10 or 12) || f[0] is not ("!H" or "!G") ||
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
        if (f[9] != "-")
        {
            var events = f[9].Split(',');
            if (events.Length > 128 || events.Any(e => e.Length < 2 || e[0] is not ('d' or 'r') ||
                (e[1] == '.' ? !State.Name(e[2..]) :
                    !Number(e[1..], out int n) || n > count || f[3][n - 1] == 'x')))
                throw new InvalidDataException("Bad combat history");
        }
        int seat = 0;
        char cue = '-';
        string reactions = "-";
        if (f.Length == 12)
        {
            if (f[10] is not [('g' or 's' or 'q' or 't'), >= '1' and <= '3'])
                throw new InvalidDataException("Bad combat controller");
            cue = f[10][0];
            seat = f[10][1] - '0';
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
                    else if (hit[0] is not ('p' or 'd' or 'h' or 'n') ||
                        !Number(hit[1..], out int n) || n > count || f[3][n - 1] != 'p' ||
                        singleHero != null && hit[1..] != singleHero)
                        throw new InvalidDataException("Bad defense observation");
                }
            }
        }
        return new(f[0] == "!H", battle, seq, f[3], f[4], f[5], f[6], f[7], f[8], f[9], shape.ToString(), cue, seat, reactions);
    }

    public bool SameBattle(BattleResult other) =>
        Encounter == other.Encounter && Kinds == other.Kinds;

    public bool SameLife(BattleResult other) =>
        Life == other.Life && !Life.Contains('q') && Events == other.Events;

    public bool SameCue(BattleResult other) => Cue == other.Cue && Seat == other.Seat && Reactions == other.Reactions;

    public bool SameTargets(BattleResult other) =>
        Targets == other.Targets && Acquired == other.Acquired && Single == other.Single;

    // Different targets can imply different owners. Only allow retargeting
    // before either side saw a hit. Never infer a controller from a packet.
    public bool CanRetarget(BattleResult other) => Cue == 's' && other.Cue == 's' &&
        Reactions == "-" && other.Reactions == "-" && !SameTargets(other);

    public bool Aligned(BattleResult other) => SameBattle(other) && SameLife(other) && SameCue(other) && SameTargets(other);
}
