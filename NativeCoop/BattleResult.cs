using System.Globalization;

namespace NativeCoop;

// Compact metadata for the complete, sorted roster which follows it. References
// are one-based indices in that roster. They never identify arbitrary UObjects.
internal sealed record BattleResult(bool Host, int Encounter, int Revision,
    string Kinds, string Life, string Defense, string Targets, string Acquired, string Single,
    string Events, string Shape)
{
    public static BattleResult Parse(string word, int count)
    {
        string[] f = word.Split(':');
        static bool Number(string value, out int n) =>
            int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out n) &&
            n > 0 && value[0] != '0';
        if (f.Length != 10 || f[0] is not ("!H" or "!G") ||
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
        return new(f[0] == "!H", battle, seq, f[3], f[4], f[5], f[6], f[7], f[8], f[9], shape.ToString());
    }

    public bool SameBattle(BattleResult other) =>
        Encounter == other.Encounter && Kinds == other.Kinds;

    public bool SameLife(BattleResult other) =>
        Life == other.Life && !Life.Contains('q') && Events == other.Events;

    public bool Aligned(BattleResult other) => SameBattle(other) && SameLife(other) &&
        Targets == other.Targets && Acquired == other.Acquired && Single == other.Single;
}
