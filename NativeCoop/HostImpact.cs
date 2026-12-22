using System.Globalization;

namespace NativeCoop;

// The authenticated session supplies the sender. A response is scoped by the
// fixed opening and damage ordinal, never by an actor pointer or arrival time.
internal sealed record ImpactKey(string Map, int Encounter, int Turn, State.BattleAction Action,
    int HostOpening, int GuestOpening, int Revision, int Ordinal, int Source, int Target, int Seat);

internal sealed record DefenseReport(ImpactKey Key, bool FromHost, char Result);
internal sealed record HostImpact(ImpactKey Key, decimal Before, decimal Damage)
{
    public decimal After => Before - Damage;
    public string Token => FormattableString.Invariant($"{Key.Target}.{Key.Seat}.{After:F6}");

    // One ordinary connected hit. The host supplies the native amount. No
    // inferred misses, healing, shield costs, KO or synthetic combat callbacks.
    internal static HostImpact? Decide(ImpactKey key, DefenseReport? response, int hosts,
        decimal before, decimal damage)
    {
        if (hosts is <1 or >2 || key.Revision < 0 || key.Ordinal <= 0 || key.Seat is < 1 or > 3 ||
            key.Target == key.Source || response is not {Result:'h'} || response.Key != key ||
            response.FromHost != (key.Seat <= hosts) || damage <= 0 || damage >= before) return null;
        return new(key,before,damage);
    }

    // Identity, history, critical roll, shield roster and all non-HP fields
    // agree before making a decision. Only the defender's final positive HP
    // can differ. Other effects retain the conservative exact-match barrier.
    internal static HostImpact? Resolve(State host, State guest, int hosts)
    {
        if (host.Battle is not {Host:true, Cue:'s', Opening.Phase:'a', Hit:{Waiting:true} h} a ||
            guest.Battle is not {Host:false, Cue:'s', Opening.Phase:'a', Hit:{Waiting:true} g} b ||
            host.Action is not {Phase:"act"} action || host.Round<1 || h.Serial!=g.Serial ||
            host.Vitals==null || guest.Vitals==null || !HitReceipt.SameContext(host,guest)) return null;
        var x=h.Evidence.Split(',');
        var y=g.Evidence.Split(',');
        if (x.Length!=12 || y.Length!=12 || x[10]!="0" || x[8]!=x[9] ||
            !x.AsSpan(0,7).SequenceEqual(y.AsSpan(0,7)) || !x.AsSpan(8).SequenceEqual(y.AsSpan(8))) return null;

        int source=int.Parse(x[1]), target=int.Parse(x[2]);
        var key=new ImpactKey(host.MapKey,a.Encounter,host.Round,action,a.Opening.Start,b.Opening.Start,
            h.Serial-1,int.Parse(x[0]),source,target,a.Seat);
        if (a.Life[target-1]!='a' || x[11].Split('.')[target-1]!=x[9]) return null;
        var owner=a.Seat<=hosts ? a : b;
        var hits=owner.Reactions.Split(',');
        if (hits[^1]!=$"h{target}") return null;
        var report=new DefenseReport(key,owner.Host,hits[^1][0]);

        var left=host.Vitals.Split(' ',StringSplitOptions.RemoveEmptyEntries);
        var right=guest.Vitals.Split(' ',StringSplitOptions.RemoveEmptyEntries);
        if (left.Length!=a.Kinds.Length || right.Length!=left.Length) return null;
        for (int i=0;i<left.Length;i++)
        {
            if (i!=target-1) { if (left[i]!=right[i]) return null; continue; }
            var l=left[i].Split(':');
            var r=right[i].Split(':');
            if (l[0]!=x[7] || r[0]!=y[7] || l[1]!=r[1]) return null;
        }
        decimal before=decimal.Parse(x[6],CultureInfo.InvariantCulture);
        decimal observed=decimal.Parse(y[7],CultureInfo.InvariantCulture);
        if (observed<=0 || observed>=before) return null;
        return Decide(key,report,hosts,before,before-decimal.Parse(x[7],CultureInfo.InvariantCulture));
    }
}
