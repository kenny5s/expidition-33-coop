using NativeCoop;
using NativeCoop.Shadow;

internal static class ShadowTests
{
    static readonly Scope Attack = new(1, 1, 1);
    static readonly Edge Hit = new(Read.Hit, 1000, 1000);
    static readonly Edge Retarget = new(Read.Target, 1600, 24000);
    static readonly Edge Next = new(Read.Hit, 13600, 24000);

    static Arena Party(PadLayout layout, int enemy = 30) =>
        new(new(14, 14, 1), new(10, 10, 0, true, true, true),
            layout.Total == 3 ? new(8, 8, 8, false, true) : default, enemy);

    static Simulation Pair(Limits? limits = null, int enemy = 30) =>
        new(Attack, PadLayout.Pair, Party(PadLayout.Pair, enemy), limits ?? Limits.Default);

    static Ticket Start(Simulation s, long now, int mask, int damage, params Edge[] reads) =>
        s.Open(now, new(mask, damage), reads) ?? throw new Exception("Unexpected hold while opening a test hit");

    static string Encode(int count, Arena board, Effects e)
    {
        List<int> values = [];
        for (int slot = 0; slot < count; slot++)
        {
            var h = board[slot];
            values.AddRange([h.Hp, h.Ap, h.SecondChance ? 1 : 0]);
        }
        values.AddRange([board.EnemyHp, e.Defenses.Bits, e.Deaths, e.Revivals, e.Bombs]);
        return string.Join(",", values);
    }

    internal static void Compare(string[] row, int line)
    {
        int N(int i) => int.Parse(row[i], System.Globalization.CultureInfo.InvariantCulture);
        var layout = PadLayout.Parse(row[1]);
        var original = Party(layout, N(3));
        var sim = new Simulation(Attack, layout, original, Limits.Default with { Branches = N(8) });
        var ticket = Start(sim, 0, (1 << layout.Total) - 1, N(2), new Edge((Read)N(5), N(6), 1000));
        var reports = new Answers(N(4));
        for (int i = layout.Total - 1; i >= 0; --i)
            if (reports[i] != Defense.Unknown && !sim.Report(ticket, i < layout.Host, i, reports[i]))
                throw new InvalidDataException($"Shadow report rejected at {line}");

        var prediction = sim.Preview(N(7));
        string branches = prediction.Futures.IsEmpty ? "-" : string.Join(";",
            prediction.Futures.Select(p => Encode(layout.Total, p.World, p.Staged.Single())));
        if ((prediction.Gate == Gate.Agreed ? "1" : "0") != row[9] || branches != row[10] ||
            sim.Committed != original || sim.Revision != 0)
            throw new InvalidDataException($"Shadow forecast differs at line {line}, {prediction.Gate}, {branches}");

        // Rollback must not affect the eventual host result.
        sim.Rollback();
        var receipt = sim.Confirm(ticket, true);
        string actual = receipt is { } r ? Encode(layout.Total, r.Result.World, r.Result.Effects) : "-";
        if (actual != row[11] || sim.Committed != (receipt?.Result.World ?? original) ||
            sim.Revision != (receipt.HasValue ? 1 : 0) || sim.Confirm(ticket, true) != null)
            throw new InvalidDataException($"Shadow settlement differs at line {line}, {actual}");
    }

    internal static void ReplayAtlas(string filename)
    {
        using var input = File.OpenText(filename);
        int expected = int.Parse(input.ReadLine()!);
        int rows = 0, agreement = 0, split = 0, held = 0;
        while (input.ReadLine() is { } raw)
        {
            string[] f = raw.Split(' ');
            int age = int.Parse(f[0]);
            var limits = new Limits(3, 81, 500, int.Parse(f[1]), int.Parse(f[2]));
            var edges = f.Skip(4).Select(value =>
            {
                var e = value.Split(',');
                return new Edge(Enum.Parse<Read>(e[0], true), int.Parse(e[1]), int.Parse(e[2]));
            }).ToArray();
            var sim = Pair(limits);
            var original = sim.Committed;
            var ticket = Start(sim, 0, 3, 10, edges);
            sim.Report(ticket, true, 0, Defense.Dodge);
            // A miss would cause a KO, revival and AP grant. Check whether
            // this particular read can proceed across all three futures.
            var gate = sim.Preview(age).Gate;
            if (gate == Gate.Agreed) agreement++;
            else if (gate == Gate.Split) split++;
            else held++;
            var target = f[3] switch
            {
                "fits" => Gate.Agreed,
                "review" => Gate.Review,
                "hold" => Gate.Expired,
                _ => throw new InvalidDataException("Unknown forecast")
            };
            bool sensitive = edges.Any(e => e.Kind is Read.Life or Read.Counter or Read.Status);
            var before = target == Gate.Agreed && sensitive ? Gate.Split : target;
            // With the last defense known, only the timing checks remain.
            if (gate != before || !sim.Report(ticket, false, 1, Defense.Parry) ||
                sim.Preview(age).Gate != target || sim.Committed != original ||
                sim.Confirm(ticket,true)?.Result.World != original || sim.Confirm(ticket,true) != null)
                throw new InvalidDataException($"Shadow atlas case {rows + 1} failed");
            ++rows;
        }
        if (rows != expected || rows == 0) throw new InvalidDataException("Incomplete shadow atlas");
        Console.WriteLine($"Replayed {rows} mined scenarios with a synthetic KO risk. " +
            $"Agreed {agreement}, split {split}, expired or unresolved {held}. All late parries settled once.");
    }

    internal static void Demo()
    {
        var sim = Pair();
        var hit = Start(sim, 0, 3, 10, Retarget, Next);
        sim.Report(hit, true, 0, Defense.Dodge);
        var preview = sim.Preview(50);
        Console.WriteLine("Offline shadow demo. Two slots, synthetic Death Bomb and Second Chance.");
        Console.WriteLine("50 ms. Host dodged, guest defense in flight.");
        foreach (var f in preview.Futures)
            Console.WriteLine($"  {f.Staged[0].Defenses[1],5}   enemy HP {f.World.EnemyHp,2}   ally AP {f.World.P1.Ap}   revive used {!f.World.P2.SecondChance}");
        Console.WriteLine($"67 ms. Projection {sim.Preview(67).Gate}. Enemy HP still {sim.Committed.EnemyHp}.");
        sim.Report(hit, false, 1, Defense.Parry);
        var receipt = sim.Confirm(hit, true)!.Value;
        Console.WriteLine($"Late parry. Revision {sim.Revision}, enemy HP {sim.Committed.EnemyHp}, ally AP {sim.Committed.P1.Ap}, deaths {receipt.Result.Effects.Deaths}.");
        Console.WriteLine($"Duplicate confirmation ignored {sim.Confirm(hit, true) == null}.");
    }

    // After reordering every three-hit input sequence, compare the remaining
    // futures, receipts and checkpoint with in-order execution after each prefix.
    static bool Reordered()
    {
        int[][] orders = [[0,1,2],[0,2,1],[1,0,2],[1,2,0],[2,0,1],[2,1,0]];
        int[] damage = [3,3,4];
        foreach (var order in orders)
        for (int code = 0; code < 27; code++)
        {
            var replay = Pair();
            var serial = Pair();
            var replies = new Defense[3];
            var ids = new Ticket[3];
            var gold = new Receipt[3];
            for (int i = 0, n = code; i < 3; i++, n /= 3)
            {
                replies[i] = (Defense)(1 + n % 3);
                ids[i] = Start(replay, i, 2, damage[i], Hit);
                var ticket = Start(serial, i, 2, damage[i], Hit);
                serial.Report(ticket, false, 1, replies[i]);
                gold[i] = serial.Confirm(ticket,true)!.Value;
            }
            if (replay.Preview(3).Futures.Length != 27) return false;
            int head = 0;
            foreach (int i in order)
            {
                if (!replay.Report(ids[i], false, 1, replies[i])) return false;
                var paths = replay.Preview(4).Futures;
                if (!paths.Any(p => p.World == serial.Committed &&
                    p.Staged.SequenceEqual(gold.Skip(head).Select(x => x.Result.Effects)))) return false;
                while (head < 3 && replay.Confirm(ids[head],true) is { } receipt)
                {
                    if (receipt != gold[head] || replay.Committed != gold[head].Result.World) return false;
                    ++head;
                }
            }
            if (head != 3 || replay.Pending != 0 || replay.Committed != serial.Committed) return false;
        }
        return true;
    }

    internal static void Run(Action<bool, string> check, Action<Action, string> bad)
    {
        check(Reordered(), "all 162 three-hit reply permutations retain the true path and converge to serial execution");
        var sim = Pair();
        var original = sim.Committed;
        var first = Start(sim, 0, 3, 10, Retarget, Next);
        check(sim.Preview(0).Futures.Length == 9, "two simultaneous defenses produce the full Cartesian product");
        check(!sim.Report(first, true, 1, Defense.Miss) && !sim.Report(first, false, 0, Defense.Parry) &&
            !sim.Report(first, false, 2, Defense.Dodge), "another controller cannot settle a defense");
        check(!sim.Report(first with { Scope = new(2,1,1) }, false, 1, Defense.Miss) &&
            !sim.Report(first with { Scope = new(1,2,1) }, false, 1, Defense.Miss) &&
            !sim.Report(first with { Scope = new(1,1,2) }, false, 1, Defense.Miss), "reject another load, encounter or attack");
        check(sim.Report(first, true, 0, Defense.Dodge) && !sim.Report(first, true, 0, Defense.Miss),
            "a conflicting resend cannot replace an accepted defense");
        var p = sim.Preview(66);
        check(p.Gate == Gate.Agreed && p.Futures.Length == 3 &&
            p.Futures[0].World == original with { P1 = original.P1 with { Ap = 4 },
                P2 = original.P2 with { SecondChance = false }, EnemyHp = 20 } &&
            p.Futures[0].Staged[0].Deaths == 2 && p.Futures[0].Staged[0].Revivals == 2 &&
            p.Futures[0].Staged[0].Bombs == 2, "predicted lethal miss stages bomb, revival and ally AP on one branch");
        check(sim.Confirm(first, true) == null && sim.Committed == original && sim.Revision == 0,
            "speculation cannot publish an unreported defense or any passive");
        check(sim.Preview(67) is { Gate: Gate.Expired, Futures.IsEmpty: true } &&
            sim.Open(67, new(3,3), Hit) == null, "Mask of Sadness retarget stops the preview before the next hit");
        bad(() => sim.Preview(66), "clock rollback cannot extend the speculation window");
        check(sim.Report(first, false, 1, Defense.Parry) && sim.Confirm(first, false) == null &&
            sim.Confirm(first, true, reactionsPending:true) == null, "host settlement waits for actual reports and drained reactions");
        sim.Rollback();
        sim.Rollback();
        check(sim.Preview(800).Futures.IsEmpty && sim.Pending == 1, "rollback is idempotent and preserves reports");
        var result = sim.Confirm(first, true);
        check(result?.Result.Effects is { Deaths: 0, Revivals: 0, Bombs: 0 } &&
            sim.Committed == original && sim.Pending == 0 && sim.Revision == 1,
            "late parry eliminates the entire predicted death cascade");
        check(sim.Confirm(first, true) == null && !sim.Report(first, false, 1, Defense.Miss),
            "late conflicting inputs cannot reopen a confirmed impact");

        sim = Pair();
        var a = Start(sim, 0, 2, 3, Hit);
        var b = Start(sim, 20, 2, 8, Hit);
        check(sim.Report(b, false, 1, Defense.Miss) && sim.Confirm(b, true) == null,
            "future reports can arrive early but cannot commit before their predecessor");
        var prior = sim.Preview(30);
        check(prior.Futures.Length == 3 && prior.Futures.Any(f => f.World.EnemyHp == 20) &&
            prior.Futures.Any(f => f.World.P2.Hp == 2), "earlier defense changes later lethal-hit branches");
        sim.Report(a, false, 1, Defense.Parry);
        var corrected = sim.Preview(40).Futures.Single();
        check(corrected.World.P2.Hp == 2 && corrected.World.EnemyHp == 30 && corrected.Staged.Length == 2 &&
            sim.Committed == original, "late correction replays the entire suffix without modifying the checkpoint");
        var head = sim.Confirm(a, true);
        var suffix = sim.Preview(41).Futures.Single();
        check(head?.Result.Effects == corrected.Staged[0] && suffix.World == corrected.World &&
            suffix.Staged.Single() == corrected.Staged[1] && sim.Confirm(a,true) == null,
            "rebase drops exactly the confirmed prefix");
        check(sim.Confirm(b,true)?.Result.World == corrected.World && sim.Revision == 2,
            "delayed replay converges to chronological resolution");

        sim = Pair(enemy: 8);
        var lethal = Start(sim, 0, 2, 10, Hit);
        check(sim.Preview(5).Gate == Gate.Split && sim.Open(6,new(1,1),Hit) == null,
            "possible attacker death blocks another hit");
        sim.Report(lethal, false, 1, Defense.Miss);
        check(sim.Confirm(lethal,true)?.Result.Effects.Bombs == 2 && sim.Committed.EnemyHp == 0 &&
            sim.Preview(10).Gate == Gate.Interrupted && sim.Open(11,new(2,3),Hit) == null,
            "committed Death Bomb cancels the attack even if the defender revived");

        sim = Pair();
        var cancelled = Start(sim, 0, 2, 1, Hit);
        sim.Report(cancelled, false, 1, Defense.Parry);
        sim.Interrupt();
        check(sim.Confirm(cancelled,true) == null && sim.Committed == original && sim.Pending == 0,
            "external interruption discards every speculative receipt");

        foreach (var kind in new[] { Read.Life, Read.Counter, Read.Status })
        {
            sim = Pair();
            Start(sim, 0, 2, 10, new Edge(kind, 500, 1000));
            check(sim.Preview(0).Gate == Gate.Split, $"equal final HP does not establish {kind} agreement");
        }
        foreach (var kind in new[] { Read.Unknown, Read.Boundary })
        {
            sim = Pair();
            Start(sim, 0, 2, 1, new Edge(kind, 100, 1000));
            check(sim.Preview(0).Gate == Gate.Review, $"no speculative extension through {kind}");
        }
        sim = Pair(new(2, 8, 100, 0, 100));
        a = Start(sim, 0, 3, 1, Hit);
        check(sim.Preview(10) is { Gate: Gate.Limit, Futures.IsEmpty: true },
            "a branch cap rejects the whole forecast without pruning outcomes");
        sim.Report(a,true,0,Defense.Miss);
        check(sim.Preview(20).Futures.Length == 3 && sim.Open(21,new(2,1),Hit) == null,
            "reports shrink the frontier and extension respects the product cap");
        sim.Report(a,false,1,Defense.Dodge);
        Start(sim, 40, 2, 1, Hit);
        check(sim.Open(50,new(2,1),Hit) == null && sim.Pending == 2, "bounded depth includes resolved but uncommitted hits");
        check(sim.Preview(99).Gate == Gate.Agreed && sim.Preview(100).Gate == Gate.Expired,
            "the time cap is measured from the oldest unresolved hit");
        sim.Confirm(a,true);
        check(sim.Preview(140).Gate == Gate.Expired, "rebase never resets the next hit's original timestamp");
        sim = Pair(new(3,81,500,100,125));
        Start(sim, 0, 1, 2, new Edge(Read.Hit,300,1000));
        check(sim.Preview(139).Gate == Gate.Agreed && sim.Preview(140).Gate == Gate.Expired,
            "input lead and rate bound apply before an exact timing tie");
        bad(() => Pair(new(9,1,1,0,100)), "reject unbounded speculation depth");
        bad(() => Pair(new(1,244,1,0,100)), "reject unbounded branch sets");
    }
}
