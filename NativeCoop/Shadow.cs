using System.Collections.Immutable;

namespace NativeCoop.Shadow;

// One offline attack. The caller supplies a fresh scope for every load, encounter
// and attack. Controller slots are zero based and frozen before the first beat.
internal readonly record struct Scope(long Epoch, long Encounter, long Attack);
internal readonly record struct Ticket(Scope Scope, long Revision);
internal enum Defense { Unknown, Miss, Dodge, Parry }
internal enum Read { Hit, Target, Counter, Life, Status, Unknown, Boundary }
internal enum Gate { Empty, Agreed, Split, Limit, Expired, Review, Interrupted }

internal readonly record struct Edge(Read Kind, int Ticks, int Hz)
{
    internal bool Known => Kind is >= Read.Hit and <= Read.Status && Hz > 0 && Ticks >= 0;

    // Deadline.before, evaluated at the time of the proposed speculative read.
    internal bool Before(long elapsed, Limits limits)
    {
        int lead = Kind is Read.Hit or Read.Counter ? limits.LeadMs : 0;
        return Known && elapsed >= 0 &&
            ((Int128)elapsed + lead) * Hz * limits.PeakRatePct < (Int128)Ticks * 100000;
    }
}

internal readonly record struct Limits(int Depth, int Branches, int HorizonMs, int LeadMs, int PeakRatePct)
{
    internal static Limits Default => new(3, 81, 250, 100, 100);

    internal void Validate()
    {
        if (Depth is < 1 or > 8 || Branches is < 1 or > 243 || HorizonMs is < 1 or > 2000 ||
            LeadMs is < 0 or > 2000 || PeakRatePct is < 1 or > 1000)
            throw new ArgumentOutOfRangeException(nameof(Limits));
    }
}

internal readonly record struct Hero(int Hp, int MaxHp, int Ap = 0, bool SecondChance = false,
    bool DeathBomb = false, bool EnergisingRevive = false);

internal readonly record struct Arena(Hero P1, Hero P2, Hero P3, int EnemyHp)
{
    internal Hero this[int slot] => slot switch
    {
        0 => P1, 1 => P2, 2 => P3, _ => throw new ArgumentOutOfRangeException(nameof(slot))
    };

    internal int Alive => (P1.Hp > 0 ? 1 : 0) | (P2.Hp > 0 ? 2 : 0) | (P3.Hp > 0 ? 4 : 0);
    internal bool Interrupted => EnemyHp == 0 || Alive == 0;
}

// Two bits per slot. Zero means no answer, never an implicit miss.
internal readonly record struct Answers(int Bits)
{
    internal Defense this[int slot] => (Defense)((Bits >> (2 * slot)) & 3);
    internal Answers With(int slot, Defense d) => new(Bits | ((int)d << (2 * slot)));
}

internal readonly record struct Impact(int Targets, int Damage);
internal readonly record struct Effects(Answers Defenses, int Deaths, int Revivals, int Bombs);
internal readonly record struct Resolution(Arena World, Effects Effects);

// Synthetic rules for testing causal dependencies. Damage is simultaneous,
// then every death proc, then one-shot revivals, then ally AP grants.
// A pure call cannot reach the bridge, filesystem, controller or network.
internal static class Combat
{
    internal static Resolution Resolve(Arena world, Impact hit, Answers answers)
    {
        Span<Hero> party = stackalloc Hero[3] { world.P1, world.P2, world.P3 };
        int deaths = 0, revivals = 0, bombs = 0, enemy = world.EnemyHp;
        for (int i = 0; i < party.Length; i++)
        {
            if ((hit.Targets & (1 << i)) == 0) continue;
            if (answers[i] == Defense.Unknown) throw new InvalidOperationException("Missing defense");
            if (answers[i] != Defense.Miss) continue;
            ref Hero hero = ref party[i];
            hero = hero with { Hp = Math.Max(0, hero.Hp - hit.Damage) };
            if (hero.Hp == 0) deaths |= 1 << i;
        }
        for (int i = 0; i < party.Length; i++)
        {
            if ((deaths & (1 << i)) == 0) continue;
            ref Hero hero = ref party[i];
            if (hero.DeathBomb)
            {
                bombs |= 1 << i;
                enemy = Math.Max(0, enemy - 10);
            }
            if (hero.SecondChance)
            {
                revivals |= 1 << i;
                hero = hero with { Hp = hero.MaxHp, SecondChance = false };
            }
        }
        for (int i = 0; i < party.Length; i++)
        {
            if ((revivals & (1 << i)) == 0 || !party[i].EnergisingRevive) continue;
            for (int j = 0; j < party.Length; j++)
                if (j != i && party[j].Hp > 0) party[j] = party[j] with { Ap = Math.Min(9, party[j].Ap + 3) };
        }
        return new(new(party[0], party[1], party[2], enemy), new(answers, deaths, revivals, bombs));
    }
}

// Preview data is deliberately a different type from a committed receipt.
internal sealed record Future(Arena World, ImmutableArray<Effects> Staged)
{
    internal Future Step(Impact hit, Answers answers)
    {
        var r = Combat.Resolve(World, hit, answers);
        return new(r.World, Staged.Add(r.Effects));
    }

    internal bool Agrees(Future other, Read kind)
    {
        if (World.Interrupted || other.World.Interrupted || World.Alive != other.World.Alive) return false;
        if (kind is Read.Hit or Read.Target) return true; // fixed roster eligibility only
        if (kind is not (Read.Life or Read.Counter or Read.Status)) return false;
        if (kind == Read.Status && World != other.World) return false;
        for (int i = 0; i < Staged.Length; i++)
        {
            var a = Staged[i];
            var b = other.Staged[i];
            if (a.Deaths != b.Deaths || a.Revivals != b.Revivals) return false;
            if (kind is Read.Counter or Read.Status && a != b) return false;
        }
        return true;
    }
}

internal readonly record struct Forecast(Gate Gate, ImmutableArray<Future> Futures);
internal readonly record struct Receipt(Ticket Ticket, Resolution Result);

/// <summary>
/// Single-threaded, bounded replay from an immutable committed checkpoint.
/// Input records survive prediction expiry. No speculative world is promoted.
/// </summary>
internal sealed class Simulation
{
    sealed record Frame(Ticket Ticket, long Start, Impact Hit, ImmutableArray<Edge> Reads, Answers Reports);

    readonly Scope scope;
    readonly PadLayout layout;
    readonly Limits limits;
    readonly List<Frame> journal = [];
    long clock;
    bool stopped, suspended;

    internal Arena Committed { get; private set; }
    internal long Revision { get; private set; }
    internal int Pending => journal.Count;

    internal Simulation(Scope scope, PadLayout layout, Arena initial, Limits limits)
    {
        limits.Validate();
        if (scope.Epoch < 0 || scope.Encounter < 0 || scope.Attack < 0 || initial.EnemyHp <= 0 ||
            initial.Alive == 0 || (layout.Total == 2 && initial.P3 != default))
            throw new ArgumentException("Invalid shadow battle");
        for (int i = 0; i < layout.Total; ++i)
        {
            var h = initial[i];
            if (h.MaxHp <= 0 || h.Hp < 0 || h.Hp > h.MaxHp || h.Ap is < 0 or > 9)
                throw new ArgumentException("Invalid fighter");
        }
        this.scope = scope;
        this.layout = layout;
        this.limits = limits;
        Committed = initial;
    }

    // Stage only a beat with fixed targets that are eligible in every future.
    // The head remains admissible for real reports even if prediction is disabled.
    internal Ticket? Open(long now, Impact hit, params Edge[] reads)
    {
        var prior = Preview(now);
        if (journal.Count >= limits.Depth || reads.Length > 16 || hit.Damage < 0 ||
            hit.Targets <= 0 || prior.Gate is not (Gate.Empty or Gate.Agreed)) return null;
        int alive = journal.Count == 0 ? Committed.Alive : prior.Futures[0].World.Alive;
        if ((alive & hit.Targets) != hit.Targets) return null;
        var ticket = new Ticket(scope, checked(Revision + journal.Count));
        var frame = new Frame(ticket, now, hit, [.. reads], default);
        if (journal.Count != 0 && prior.Futures.Length > limits.Branches / Width(frame)) return null;
        journal.Add(frame);
        return ticket;
    }

    // First authenticated answer wins. A retransmission, conflicting input or
    // answer from an old load cannot change the recorded defense.
    internal bool Report(Ticket ticket, bool host, int slot, Defense defense)
    {
        if (slot < 0 || slot >= layout.Total || (layout.Mask(host) & (1 << slot)) == 0 ||
            defense is < Defense.Miss or > Defense.Parry) return false;
        int i = journal.FindIndex(f => f.Ticket == ticket);
        if (i < 0) return false;
        var f = journal[i];
        if ((f.Hit.Targets & (1 << slot)) == 0 || f.Reports[slot] != Defense.Unknown) return false;
        journal[i] = f with { Reports = f.Reports.With(slot, defense) };
        return true;
    }

    static bool Missing(Frame f, int i) =>
        (f.Hit.Targets & (1 << i)) != 0 && f.Reports[i] == Defense.Unknown;

    static int Width(Frame f)
    {
        int n = 1;
        for (int i = 0; i < 3; ++i) if (Missing(f, i)) n *= 3;
        return n;
    }

    static IEnumerable<Answers> Expand(Frame f, Answers a, int slot = 0)
    {
        if (slot == 3) { yield return a; yield break; }
        if (!Missing(f, slot))
        {
            foreach (var x in Expand(f, a, slot + 1)) yield return x;
            yield break;
        }
        for (var d = Defense.Miss; d <= Defense.Parry; ++d)
            foreach (var x in Expand(f, a.With(slot, d), slot + 1)) yield return x;
    }

    internal Forecast Preview(long now)
    {
        if (now < clock) throw new ArgumentOutOfRangeException(nameof(now));
        clock = now;
        if (stopped || Committed.Interrupted) return new(Gate.Interrupted, []);
        if (journal.Count == 0) return new(Gate.Empty, []);
        if (suspended || now - journal[0].Start >= limits.HorizonMs) return new(Gate.Expired, []);

        ImmutableArray<Future> paths = [new(Committed, [])];
        foreach (var f in journal)
        {
            if (f.Reads.IsEmpty || f.Reads.Any(e => !e.Known)) return new(Gate.Review, []);
            if (f.Reads.Any(e => !e.Before(now - f.Start, limits))) return new(Gate.Expired, []);
            var width = Width(f);
            if (paths.Length > limits.Branches / width) return new(Gate.Limit, []);
            var next = ImmutableArray.CreateBuilder<Future>(paths.Length * width);
            foreach (var a in Expand(f, f.Reports))
                foreach (var p in paths) next.Add(p.Step(f.Hit, a));
            paths = next.MoveToImmutable();
            if (f.Reads.Any(e => paths.Any(p => !paths[0].Agrees(p, e.Kind))))
                return new(Gate.Split, paths);
        }
        return new(Gate.Agreed, paths);
    }

    // Rollback drops the entire projection, retaining only input evidence.
    // A matching late host resolution may still settle a held head.
    internal void Rollback() => suspended = journal.Count != 0;

    internal Receipt? Confirm(Ticket ticket, bool host, bool reactionsPending = false)
    {
        if (!host || reactionsPending || journal.Count == 0 || journal[0].Ticket != ticket) return null;
        var f = journal[0];
        if (Width(f) != 1 || ticket.Revision != Revision) return null;
        var resolved = Combat.Resolve(Committed, f.Hit, f.Reports);
        Revision = checked(Revision + 1);
        Committed = resolved.World;
        journal.RemoveAt(0);
        suspended = false;
        if (Committed.Interrupted) Interrupt();
        return new(ticket, resolved);
    }

    internal void Interrupt()
    {
        stopped = true;
        journal.Clear();
    }
}
