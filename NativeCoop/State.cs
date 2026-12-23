using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace NativeCoop;

// One deliberately narrow schema on both sides of the Lua boundary.
// The guest can describe its context to the server, never write server state.
internal sealed record State(string Text, string Context, double[]? Position)
{
    public const int MaxSize = 4096;
    public Transition? Script { get; private init; }
    public string Wire => Script==null ? Text : Text+"|"+Script.Wire;
    public sealed record BattleAction(string Phase, string Owner, string Skill, int Effect);
    public BattleAction? Action { get; private init; }
    public BattleResult? Battle { get; private init; }
    internal string? Vitals { get; private init; }
    public BattleOutcome? Outcome { get; private init; }
    internal string? Screen { get; private init; }
    internal int Sample { get; private init; }
    internal int ControlRevision => Battle is { Cue:'t', Seat:1 } turn ? turn.Revision : Sample;
    internal int Round { get; private init; }
    internal int ActingIndex { get; private init; }
    public bool Paused { get; private init; }
    internal bool Conflict => Paused && Text.EndsWith(" M conflict",StringComparison.Ordinal);
    internal string MapKey => Text[..Text.IndexOf(' ')];
    internal int LoadNumber
    {
        get
        {
            int at = MapKey.IndexOf('@');
            return at < 0 ? 0 : int.Parse(MapKey[(at+1)..],CultureInfo.InvariantCulture);
        }
    }

    internal static bool Name(string s) => s.Length is > 0 and <= 160 &&
        s.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '.' or '-');

    public static State Parse(string text)
    {
        if (text.Length > MaxSize) throw new InvalidDataException("Oversize state");
        int divider=text.IndexOf('|');
        if (divider>=0)
        {
            var report=Transition.Parse(text[(divider+1)..]);
            var state=Parse(text[..divider]);
            if (state.LoadNumber==0 || !state.Paused && report.Tick!=(state.Battle?.Revision ?? state.Sample))
                throw new InvalidDataException("Transition outside its campaign sample");
            return state with { Script=report };
        }
        string[] f = text.Split(' ');
        if (f.Length < 3) throw new InvalidDataException("Bad map");
        // A load can recreate the same map and party at nearly the same coordinates.
        // Include the load number in the context used for every match and correction.
        var map = f[0].Split('@');
        if (!Name(map[0]) || map.Length > 2 || (map.Length == 2 &&
            (!int.TryParse(map[1], NumberStyles.None, CultureInfo.InvariantCulture, out int epoch)
            || epoch <= 0 || map[1][0] == '0'))) throw new InvalidDataException("Bad map or load number");
        if (f[1] == "M" && f.Length == 3 && f[2] is "pause" or "loading" or "conflict" or "menu" or "painting" or "dialogue")
        {
            if (f[2]=="painting" && map[0]!=TowerTrial.Map) throw new InvalidDataException("Bad painting map");
            return new(text, text, null) { Paused = true };
        }
        static int Revision(string s) =>
            int.TryParse(s,NumberStyles.None,CultureInfo.InvariantCulture,out int n) && n>0 && s[0]!='0'
                ? n : throw new InvalidDataException("Invalid campaign sample");
        if (map.Length==2 && f is [_, "V", var sample, var screen, var result])
        {
            bool inventory=Inventory.Valid(screen) || screen.Split('.') is ["inventory",var page] &&
                byte.TryParse(page,NumberStyles.None,CultureInfo.InvariantCulture,out var p) && p.ToString()==page;
            if (!inventory && screen is not ("savepoint" or "verdict.1" or "result.1" or "result.2" or "result.3") &&
                screen.Split('.') is not ["cinema" or "dialogue",_] ||
                !Name(screen) || screen.EndsWith('.') || screen.EndsWith(".None",StringComparison.Ordinal))
                throw new InvalidDataException("Invalid campaign screen");
            var outcome=result=="-" ? null : BattleOutcome.Parse(result);
            if ((screen.StartsWith("result.") || screen=="verdict.1") && (outcome==null || outcome.Result!=screen[^1]-'0'))
                throw new InvalidDataException("Missing battle result");
            return new(text,$"{f[0]} V {screen}",null) { Screen=screen, Sample=Revision(sample), Outcome=outcome };
        }
        if (f[1] == "W" && f.Length is >=11 and <=13 && Name(f[2]))
        {
            bool numbered=map.Length==2 && f.Length>11 && f[^1].StartsWith('+');
            if (f.Length==13 && !numbered) throw new InvalidDataException("Bad world revision");
            var pos = new double[3];
            for (int i = 3; i < 11; i++)
            {
                if (!double.TryParse(f[i], NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint,
                    CultureInfo.InvariantCulture, out var v) || !double.IsFinite(v) ||
                    Math.Abs(v) > (i < 6 ? 100_000_000 : 3600))
                    throw new InvalidDataException("Bad transform");
                if (i < 6) pos[i - 3] = v;
            }
            return new(text, string.Join(' ', f, 0, 3), pos)
                { Outcome = f.Length==(numbered?13:12) ? BattleOutcome.Parse(f[11]) : null,
                  Sample = numbered ? Revision(f[^1][1..]) : 0 };
        }
        if (f[1] != "B" || f.Length is < 5 or > 37 ||
            !int.TryParse(f[2], NumberStyles.None, CultureInfo.InvariantCulture, out var turn))
            throw new InvalidDataException("Bad battle phase");
        int first = f[4].StartsWith('!') ? 5 : 4;
        if (f.Length - first is < 1 or > 32) throw new InvalidDataException("Bad battle count");
        var a = f[3].Split(':');
        if (a.Length != 4 || a[0] is not ("act" or "wait" or "choose") || !Name(a[1]) || !Name(a[2]) ||
            !int.TryParse(a[3], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out int effect) ||
            (a[0] != "act" && (a[2] != "-" || effect != 0)) || (a[0] == "wait") != (a[1] == "-"))
            throw new InvalidDataException("Bad battle action");
        bool hasOwner = false;
        var context = new StringBuilder(f[0]).Append(" B ").Append(turn);
        var marked = first == 5 ? f[4].Split('^',2) : null;
        var header = marked?[0].Split('~',2);
        var battle = header != null ? BattleResult.Parse(header[0], f.Length - first) : null;
        if (marked is [_,var selection])
            battle = selection.StartsWith('E')
                ? battle! with { Enemy = WorldEnemy.Parse(selection[1..],f[0]) }
                : battle! with { Trial = TowerTrial.Parse(selection,f[0]) };
        var vitals = header?.Length == 2 ? new StringBuilder() : null;
        int owner = 0;
        if (battle?.Opening?.Phase == 'w' && effect != 0)
            throw new InvalidDataException("Windup after first effect");
        string? previous = null;
        for (int i = 0; i < f.Length - first; i++)
        {
            var p = f[first + i].Split(':');
            const NumberStyles real = NumberStyles.AllowDecimalPoint;
            if (p.Length != 5 || !Name(p[0]) || string.CompareOrdinal(previous, p[0]) >= 0 ||
                !double.TryParse(p[1], real, CultureInfo.InvariantCulture, out var hp) ||
                !double.IsFinite(hp) || hp > int.MaxValue ||
                !double.TryParse(p[2], real, CultureInfo.InvariantCulture, out var ap) ||
                !double.IsFinite(ap) || ap > 999 || p[3] is not ("0" or "1") ||
                !double.TryParse(p[4], real | NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var initiative) ||
                !double.IsFinite(initiative) || Math.Abs(initiative) > 10_000_000)
                throw new InvalidDataException("Bad battle roster");
            previous = p[0];
            hasOwner |= p[0] == a[1];
            if (p[0] == a[1]) owner = i+1;
            vitals?.Append(p[1]).Append(':').Append(p[2]).Append(' ');
            if (p[0] == a[1] && (battle is { Seat: > 0 } or { Cue:'i' }))
            {
                bool choosing = battle.Cue == 't';
                bool correctAction = choosing ? a[0] == "choose" : a[0] == "act" && a[2] != "-";
                if (!correctAction || battle.Kinds[i] != (choosing || battle.Cue == 'q' ? 'p' : 'e'))
                    throw new InvalidDataException("Combat controller does not match acting side");
            }
            if (battle != null && (battle.Life[i] == 'a' && hp == 0 || battle.Life[i] == 'd' && hp != 0 ||
                p[0].Contains(".-1.", StringComparison.Ordinal) && battle.Kinds[i] != 'x'))
                throw new InvalidDataException("Inconsistent combat status");
            context.Append(' ').Append(p[0]).Append(hp == 0 ? ":dead:" : ":alive:").Append(p[3]);
        }
        if (a[0] != "wait" && !hasOwner) throw new InvalidDataException("Turn owner missing from roster");
        if (battle is { Seat: > 0 } or { Cue:'i' } && !hasOwner) throw new InvalidDataException("Combat cue without acting character");
        if (battle != null && header is [_,var hit])
            battle = battle with { Hit = HitReceipt.Parse(hit,battle,owner) };
        return new(text, context.ToString(), null) { Action = new(a[0], a[1], a[2], effect), Battle = battle,
            Round=turn, ActingIndex=owner, Vitals = vitals?.ToString() };
    }

    internal bool CanPrepareInteraction(State host) =>
        Script==null && Position!=null && Sample>0 && Matches(host with {Script=null});

    public bool Matches(State? other) => Compare(other,false);
    public bool Continues(State next) => Compare(next,true);

    bool Compare(State? other,bool sameSide)
    {
        if (Script!=null || other?.Script!=null || Screen=="verdict.1" || Paused || Context != other?.Context || Action != other.Action || Action?.Phase == "wait" ||
            Outcome != other.Outcome) return false;
        if (Battle != null || other.Battle != null)
            return Battle != null && other.Battle != null &&
                (sameSide ? Battle.Continues(other.Battle) : Battle.Aligned(other.Battle));
        if (Position is not { } a) return true;
        var b = other.Position!;
        double dx = a[0] - b[0], dy = a[1] - b[1], dz = a[2] - b[2];
        return dx*dx + dy*dy + dz*dz <= 2500 * 2500;
    }

    // Both game threads have to observe the same action before either
    // accepts a peer revision. An offer is never sufficient to start.
    public string? WindupSignal(State other)
    {
        if (Script!=null || other.Script!=null || Battle is not { Opening: { Phase:'w' } here } a || other.Battle is not { Opening: {} there } b ||
            a.Host == b.Host || Context != other.Context || Action != other.Action || !HitReceipt.Aligned(a.Hit,b.Hit) ||
            !a.SameBattle(b) || !a.SameLife(b) || a.Damage!=b.Damage || !a.SameCue(b) || !a.SameTargets(b)) return null;
        int decision = here.Decision(there);
        return decision == 0 ? null : $"W{here.Start}.{there.Start}.{decision} ";
    }

    // Corrections and input are independent. An unaligned guest can receive
    // a host result while both virtual controllers remain neutral.
    public bool CanInstall(State update) =>
        Script==null && update.Script==null && Battle is { Host: false } here && update.Battle is { Host: true } there &&
        Context == update.Context && Action is { Phase: not "wait" } && Action == update.Action && here.SameBattle(there) &&
        HitReceipt.Aligned(here.Hit,there.Hit) && here.SameLife(there) && here.Damage==there.Damage && here.Shape == there.Shape &&
        (here.Opening != null || there.Opening != null
            ? here.Aligned(there) ||
                here.Opening is { Phase:'w', Peer:0 } && there.Opening is { Phase:'w', Peer:0 } &&
                !here.SameTargets(there) && (here.CanRetarget(there) || here.SameCue(there))
            : here.Cue == 's' && !here.SameTargets(there)
                ? Action.Effect == 0 && here.CanRetarget(there) : here.SameCue(there));

    public bool WaitingForLife(State other) =>
        Battle is { } a && other.Battle is { } b && a.SameBattle(b) &&
        Context.Split(' ')[0] == other.Context.Split(' ')[0] && !a.SameLife(b);

    public string Difference(State other)
    {
        var a = Context.Split(' ');
        var b = other.Context.Split(' ');
        if (Paused || other.Paused)
        {
            if (Conflict || other.Conflict) return "different combat results. Reload a shared checkpoint";
            if (a[2] == "loading" && Paused || b[2] == "loading" && other.Paused)
                return "loading a level. Wait for both games";
            if (Paused && other.Paused) return "both games paused. Choose matching checkpoints locally";
            return Paused ? "local game paused" : "other game paused. Menus are controlled locally";
        }
        if (a[0].Split('@').ElementAtOrDefault(1) != b[0].Split('@').ElementAtOrDefault(1))
            return $"different loads ({a[0]} / {b[0]}). Load the same checkpoint on both PCs, then re-arm F8 on both";
        if (a[0] != b[0]) return $"different maps ({a[0]} / {b[0]})";
        if (Screen!=null || other.Screen!=null) return "waiting for matching host screen";
        if (a[1] != b[1]) return "one PC is in battle";
        if (Outcome != other.Outcome) return "different last battle results";
        if (Position != null) return a[2] != b[2] ? "different exploration leaders" : "players over 25 m apart";
        if (a[2] != b[2]) return $"different turns ({a[2]} / {b[2]})";
        if (Battle?.Encounter != other.Battle?.Encounter) return "different battle instances";
        if (Battle?.Damage != other.Battle?.Damage) return "different damage observations";
        if (WaitingForLife(other)) return "waiting for natural KO and revival agreement";
        if (a.Length != b.Length) return "different battle rosters";
        for (int i = 3; i < a.Length; ++i)
        {
            if (a[i] == b[i]) continue;
            var left = a[i].Split(':');
            var right = b[i].Split(':');
            if (left[0] != right[0]) return "different battle rosters";
            return left[1] != right[1] ? $"KO mismatch for {left[0]}" : "different active characters";
        }
        if (Action!.Phase == "wait" || other.Action!.Phase == "wait") return "waiting for turn owner";
        if (Action.Owner != other.Action.Owner) return "different turn owners";
        if (Action.Phase != other.Action.Phase) return "waiting for action selection";
        if (Action.Skill != other.Action.Skill) return $"different skills ({Action.Skill} / {other.Action.Skill})";
        if (Action.Effect == other.Action.Effect) return "waiting for host combat result";
        return $"waiting for the same hit ({Action.Effect} / {other.Action.Effect})";
    }
}

internal sealed class Bridge(string directory)
{
    internal string Folder => directory;
    long lastTick, lastSeen, applied;
    State? latest;
    string? invalid;
    string? pause;
    bool idle;

    public long Frame => lastTick;
    public string Status(long now)
    {
        if (lastTick == 0 || now - lastSeen > (idle ? 3500 : 250))
            return "No fresh samples. Check that the game and UE4SS are running.";
        if (invalid != null) return "Invalid sample. " + invalid;
        if (pause != null) return "Bridge paused. " + pause;
        if (idle) return "Standby. Load a checkpoint and press F8. Check UE4SS.log if already armed.";
        if (latest == null) return "Waiting for the next game frame.";
        if (latest.Paused) return $"Input suspended. {latest.Context}";
        if (latest.Screen != null) return $"Shared screen  {latest.Context}";
        if (latest.Action is not { } a) return "Exploration  " + latest.Context;
        return $"Battle  {latest.Context.Split(' ')[0]}  turn {latest.Context.Split(' ')[2]}  {a.Phase}  {a.Owner}  {a.Skill}  hit {a.Effect}";
    }

    public static Bridge Observer(string game)
    {
        var dir = Path.Combine(game, "Sandfall", "Binaries", "Win64", "ue4ss", "Mods", "NativeCoop");
        if (!File.Exists(Path.Combine(dir, "role.txt"))) throw new InvalidOperationException("Bridge missing. Check the game path and run Setup.ps1 first.");
        return new(dir);
    }

    public static (Bridge, byte[]) FromGame(string game, bool host, bool localRuntime = false)
    {
        string sandfall = Path.Combine(game, "Sandfall");
        string bin = Path.Combine(sandfall, "Binaries", "Win64");
        string dir = Path.Combine(bin, "ue4ss", "Mods", "NativeCoop");
        if (File.ReadAllText(Path.Combine(dir, "role.txt")).Trim() != (host ? "host" : "join"))
            throw new InvalidOperationException("Wrong bridge role. Check Setup.ps1 -Role.");
        string mods = Path.Combine(sandfall, "Content", "Paks", "~mods");
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        hash.AppendData("NativeCoop-combat-1"u8);
        // Hash the executable actually launched. Both runtime paths must agree on the build.
        string executable = Path.Combine(bin, "SandFall-Win64-Shipping.exe");
        string marker = Path.Combine(game, "NativeCoop.view.json");
        if (localRuntime || File.Exists(marker))
        {
            using var view = System.Text.Json.JsonDocument.Parse(File.ReadAllText(marker));
            var root = view.RootElement;
            string? source = root.GetProperty("game").GetString();
            if (root.GetProperty("kind").GetString() != (localRuntime ? "NativeCoop-Local-1" : "NativeCoop-Steam-1") ||
                !string.Equals(root.GetProperty("view").GetString(), Path.TrimEndingDirectorySeparator(Path.GetFullPath(game)),
                    StringComparison.OrdinalIgnoreCase) ||
                source is not [_, ':', '\\', ..] || !char.IsAsciiLetter(source[0]) ||
                !File.Exists(Path.Combine(source, "Expedition33_Steam.exe")))
                throw new InvalidDataException("Invalid private view. Prepare a fresh folder.");
            if (!localRuntime) executable = Path.Combine(source, "Sandfall", "Binaries", "Win64", "SandFall-Win64-Shipping.exe");
        }
        var paths = new List<string> { executable,
            Path.Combine(dir, "Scripts", "main.lua"), Path.Combine(dir, "Scripts", "sync.lua"),
            Path.Combine(dir, "Scripts", "probe.lua"), Path.Combine(dir, "Scripts", "menu.lua"),
            Path.Combine(dir, "Scripts", "campaign.lua"), Path.Combine(dir, "Scripts", "battle.lua"),
            Path.Combine(dir, "Scripts", "rolls.lua"), Path.Combine(dir, "Scripts", "combat_trace.lua"),
            Path.Combine(dir, "Scripts", "encounter.lua"), Path.Combine(dir, "Scripts", "inventory.lua"),
            Path.Combine(dir, "Scripts", "transitions.lua"), Path.Combine(dir, "Scripts", "jump.lua"),
            Path.Combine(bin, "ue4ss", "UE4SS.dll") };
        foreach (var stem in new[] { "expedition33_coop_P", "expedition33_coop_rebinduibuttons_P" })
        {
            var files = Directory.GetFiles(mods, stem + ".*", SearchOption.AllDirectories);
            if (files.Length == 0 && stem.Contains("rebind")) continue;
            foreach (var ext in new[] { ".pak", ".utoc", ".ucas" })
            {
                var matches = files.Where(f => Path.GetExtension(f).Equals(ext, StringComparison.OrdinalIgnoreCase)).ToArray();
                if (matches.Length != 1) throw new InvalidDataException($"Need exactly one {stem}{ext} in ~mods");
                paths.Add(matches[0]);
            }
        }
        foreach (var path in paths)
        {
            using var file = File.OpenRead(path);
            hash.AppendData(SHA256.HashData(file));
        }
        return (new(dir), hash.GetHashAndReset());
    }

    public State? Read(long now)
    {
        try
        {
            using var file = new FileStream(Path.Combine(directory, "state.txt"), FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            if (file.Length is > 0 and < State.MaxSize + 64)
            {
                var data = new byte[file.Length];
                file.ReadExactly(data);
                var line = Encoding.ASCII.GetString(data);
                int a = line.IndexOf(' '), b = line.LastIndexOf(' ');
                if (line.EndsWith('\n') && a > 0 && b > a && line[..a] == line[(b + 1)..^1] &&
                    long.TryParse(line[..a], out var tick) && tick > 0 && tick != lastTick)
                {
                    // Require two advancing samples. A stale file left after an exit is never live.
                    bool moving = lastTick > 0 && tick > lastTick && now - lastSeen <= 250;
                    if (tick < lastTick) applied = 0;
                    lastTick = tick;
                    lastSeen = now;
                    latest = null;
                    var body = line[(a + 1)..b];
                    invalid = null;
                    pause = body.StartsWith("idle ", StringComparison.Ordinal) && body.Length is > 5 and <= 256
                        && body.All(c => c is >= ' ' and <= '~') ? body[5..] : null;
                    idle = body == "idle" || pause != null;
                    if (moving && !idle) latest = State.Parse(body);
                }
            }
        }
        catch (IOException) { /* Writer is replacing a frame. Expire the sample below. */ }
        catch (InvalidDataException e) { latest = null; invalid = e.Message; }
        return now - lastSeen <= 250 ? latest : null;
    }

    public void Correct(State update)
    {
        if (applied == lastTick || latest == null ||
            !(update.Battle != null ? latest.CanInstall(update) : latest.Matches(update))) return;
        try
        {
            File.WriteAllText(Path.Combine(directory, "target.txt"),
                $"{DateTimeOffset.UtcNow.ToUnixTimeSeconds()} {lastTick} {update.Text}\n", Encoding.ASCII);
            applied = lastTick;
        }
        catch (IOException) { /* Retry a busy mailbox on the next poll. */ }
    }
}
