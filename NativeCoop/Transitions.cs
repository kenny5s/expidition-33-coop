using System.Globalization;

namespace NativeCoop;

// A report belongs to the authenticated campaign connection. The key is
// equality evidence only. Never dispatch a game function by a peer's key.
internal sealed record Transition(int Serial, char Phase, int Tick, string Key)
{
    public string Wire => $"{Serial}:{Phase}:{Tick}:{Key}";
    internal static Transition Parse(string text)
    {
        static int Natural(string value) =>
            int.TryParse(value,NumberStyles.None,CultureInfo.InvariantCulture,out int n) &&
            (value.Length==1 || value[0]!='0') ? n : throw new InvalidDataException("Bad transition counter");
        if (text.Split(':') is not [var id, [var phase], var stamp, var key] ||
            phase is not ('p' or 'c' or 'd' or 'v' or 'x') ||
            key.Length is <3 or >384 || !key.Contains('.') || key.EndsWith('.') ||
            key.Any(c=>!char.IsAsciiLetterOrDigit(c) && c is not ('.' or '_' or '-' or '@')) ||
            key.Split('.')[0] is not ("zone" or "portal" or "exit" or "menu" or "tower" or "enemy" or
                "battle" or "result" or "travel" or "cinema" or "action" or "dialogue" or "screen" or "map" or "fault"))
            throw new InvalidDataException("Invalid scripted transition");
        int serial=Natural(id), tick=Natural(stamp);
        if (serial==0 || tick==0) throw new InvalidDataException("Missing transition identity");
        return new(serial,phase,tick,key);
    }
}

// p prepared, c host committed, d guest applied, v verified, x stopped.
// The guest only releases its own queued continuation after receiving c.
// The host cannot retire c until it has seen the guest's d. While retiring,
// one side might already have moved to the next event.
internal sealed class Transitions
{
    Transition? here,peer;
    long since;
    public bool Failed { get; private set; }

    // A diverged screen alone must not open a guest interaction. Bind
    // preparation to the host queue head as well as the observed state.
    public static bool Proposed(State host,char adapter)
    {
        if (host.Script is not { Phase:'p' or 'c' } head) return false;
        string? expected=adapter switch
        {
            'O' when host.Screen?.StartsWith("inventory.")==true => $"menu.{host.MapKey}.open",
            'C' when host.Position!=null => $"menu.{host.MapKey}.close",
            'T' when host.Battle is {Host:true,Trial:{} row} t =>
                $"tower.{host.MapKey}.{t.Encounter}.{row.Index}.{row.Count}",
            'E' when host.Battle is {Host:true,Enemy:{} enemy} e =>
                $"enemy.{host.MapKey}.{e.Encounter}.{enemy.Key}",
            _ => null
        };
        return head.Key==expected;
    }

    internal static char Decide(bool host, char here, char there) => (host,here,there) switch
    {
        (true,'p','p') => 'c',
        (false,'p','c') => 'd',
        (true,'c','d') => 'v',
        (false,'d','v') => 'v',
        (true,'v','v') => 'r',
        _ => '-'
    };

    static bool Ordered(Transition? prior, Transition? next, bool fromHost)
    {
        // Delivery may coalesce frames. For example the guest can prepare
        // first and see the host's commit as its first host observation.
        if (next==null) return true;
        if (next.Phase=='x' || next.Phase==(fromHost?'d':'c')) return false;
        if (prior==null) return next.Serial==1 && (next.Phase=='p' || fromHost && next.Phase=='c');
        if (next.Tick<=prior.Tick) return prior==next;
        if (next.Serial!=prior.Serial)
            return prior.Phase=='v' && next.Serial==prior.Serial+1 && (next.Phase=='p' || fromHost && next.Phase=='c');
        return next.Key==prior.Key && (prior.Phase==next.Phase ||
            prior.Phase=='p' && next.Phase is 'c' or 'd' ||
            prior.Phase is 'c' or 'd' && next.Phase=='v');
    }

    public string? Step(bool host, Transition? local, Transition? remote, long now)
    {
        if (Failed) return null;
        if (!Ordered(here,local,host) || !Ordered(peer,remote,!host)) Failed=true;
        here=local ?? here;
        if (remote!=null && remote!=peer) (peer,since)=(remote,now);
        if (Failed || local==null) return null;
        if (remote==null)
            return !host && local.Phase=='v' && peer is {Phase:'v'} && peer.Serial==local.Serial && peer.Key==local.Key
                ? $"X{local.Serial}.{local.Tick}.r " : null;
        if (now-since>250) return null;
        if (local.Serial!=remote.Serial)
        {
            // The guest retains v until the next host proposal or idle stamp.
            if (!host && local.Phase=='v' && remote.Serial==local.Serial+1 && remote.Phase=='p')
                return $"X{local.Serial}.{local.Tick}.r ";
            if (host && remote.Phase=='v' && local.Serial==remote.Serial+1 && local.Phase=='p') return null;
            Failed=true;
            return null;
        }
        if (local.Key!=remote.Key) { Failed=true; return null; }
        char next=Decide(host,local.Phase,remote.Phase);
        return next=='-' ? null : $"X{local.Serial}.{local.Tick}.{next} ";
    }
}
