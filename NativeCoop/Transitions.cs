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
            key.Split('.')[0] is not ("zone" or "interact" or "towerexit" or "portal" or "exit" or "menu" or "tower" or "enemy" or
                "battle" or "pick" or "forced" or "grade" or "jump" or "verdict" or "rewards" or "result" or "travel" or "cinema" or "action" or "dialogue" or "screen" or "map" or "fault"))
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
internal sealed class Transitions(CampaignRoles? initial=null)
{
    internal CampaignRoles? Roles { get; private set; }=initial;
    Transition? here,peer;
    long since;
    public bool Failed { get; private set; }
    internal string? FirstConflict { get; private set; }
    internal int Verified { get; private set; }
    public bool Pending => Failed || here is {Phase:not 'v'} || peer is {Phase:not 'v'};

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

    internal static bool AgreedVictory(bool host,string key,State local,State remote) =>
        local.Screen=="verdict.1" && (!host || remote.Screen=="verdict.1") &&
        local.Outcome is {Result:1} evidence && evidence==remote.Outcome &&
        local.MapKey==remote.MapKey && key==$"verdict.{local.MapKey}.{evidence.Encounter}.{evidence.LastTurn}.1";

    public string? Step(bool host,State local,State remote,long now,PadLayout? layout=null)
    {
        // A load marker carries no retirement evidence. An active game
        // dropping an unverified head is a discontinuity, even on both PCs.
        if (local is {Paused:true,Script:null} || remote is {Paused:true,Script:null}) return null;
        var order=Advance(host,local.Script,remote.Script,now,local,remote,layout);
        if (!Failed && layout!=null && local.Script==null && remote.Script is {Phase:'p'} proposal &&
            now-since<=250 && CombatChoice.Prepare(host,layout,local,remote,proposal) is {} command)
        {
            return command;
        }
        if (!host && !Failed && local.Script==null && remote.Script is {Phase:'p'} head && now-since<=250)
        {
            if (Roles?.Edit(layout,remote,local,head) is {} edit)
                return $"Z{local.LoadNumber}.{head.Serial}.{local.Sample}.{edit.Revision}.{Roles.Snapshot}.{edit.Changed} ";
            if (Inventory.Prepare(local,remote,head) is {} inventory) return inventory;
            bool zone=head.Key.StartsWith($"interact.{local.MapKey}.",StringComparison.Ordinal) &&
                local.CanPrepareInteraction(remote);
            bool returning=local.Screen=="dialogue.towerreturn" && remote.Position!=null &&
                local.MapKey==remote.MapKey && local.Outcome is {Result:>0} last && remote.Outcome==last &&
                head.Key.StartsWith($"towerexit.{local.MapKey}.{last.Encounter}.",StringComparison.Ordinal);
            if (zone || returning) return $"J{local.LoadNumber}.{head.Serial}.{local.Sample} ";
        }
        return order;
    }

    internal string? Advance(bool host, Transition? local, Transition? remote, long now,
        State? sample=null,State? other=null,PadLayout? layout=null)
    {
        if (Failed) return null;
        var prior=here ?? peer;
        string? order=Compare(host,local,remote,now,sample,other,layout);
        if (Failed)
        {
            var eventId=local ?? remote ?? prior;
            var label=eventId?.Key.Split('.')[0] switch {
                "pick" => "Attack target", "grade" => "QTE", "jump" => "Jump counter", "verdict" => "Victory",
                "rewards" => "Rewards", "forced" => "Forced turn", "portal" => "Map portal",
                "menu" => "Shared menu", _ => "Transition"
            };
            FirstConflict=$"{label} {eventId?.Serial} after {Verified} verified";
        }
        else if (local is {Phase:'v'} && remote is {Phase:'v'} && local.Serial==remote.Serial)
        {
            if (local.Serial>Verified && local.Key.StartsWith("menu.",StringComparison.Ordinal) &&
                local.Key.Contains(".roles.",StringComparison.Ordinal))
            {
                if (sample==null || other==null || Roles?.Edit(layout,host?sample:other,host?other:sample,local) is not {} edit)
                {
                    Failed=true;
                    FirstConflict=$"Role edit {local.Serial} left the overview before verification";
                    return null;
                }
                Roles=edit;
            }
            Verified=local.Serial;
        }
        return order;
    }

    string? Compare(bool host, Transition? local, Transition? remote, long now,
        State? sample,State? other,PadLayout? layout)
    {
        if (Failed) return null;
        if (here is {Phase:not 'v'} && local==null || peer is {Phase:not 'v'} && remote==null) Failed=true;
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
        if (next is 'c' or 'd' && local.Key.StartsWith("menu.",StringComparison.Ordinal) &&
            local.Key.Split('.') is not ["menu",_, "open" or "close"] &&
            (sample==null || other==null || !Inventory.Agree(host?sample:other,host?other:sample,local) &&
                Roles?.Edit(layout,host?sample:other,host?other:sample,local)==null))
        {
            Failed=true;
            return null;
        }
        if (next is 'c' or 'd' && (local.Key.StartsWith("pick.",StringComparison.Ordinal) ||
            local.Key.StartsWith("forced.",StringComparison.Ordinal) ||
            local.Key.StartsWith("grade.",StringComparison.Ordinal) ||
            local.Key.StartsWith("jump.",StringComparison.Ordinal)) &&
            (sample==null || other==null || layout==null ||
             !CombatChoice.Agree(layout,host ? sample : other,host ? other : sample,local.Key)))
        {
            Failed=true;
            return null;
        }
        if (next is 'c' or 'd' && local.Key.StartsWith("towerexit.",StringComparison.Ordinal) &&
            (sample?.Outcome is not {Result:>0} final || final!=other?.Outcome ||
             sample.MapKey!=other.MapKey || (host?sample:other).Position==null ||
             !local.Key.StartsWith($"towerexit.{sample.MapKey}.{final.Encounter}.",StringComparison.Ordinal) ||
             !local.Key.EndsWith($".{final.Result}",StringComparison.Ordinal)))
        {
            Failed=true;
            return null;
        }
        if (next is 'c' or 'd' && local.Key.StartsWith("verdict.",StringComparison.Ordinal))
        {
            // After c the host can be between the camera and the results
            // screen. Only the host's actual final receipt unlocks the guest.
            if (!host && other?.Outcome==null) return null;
            if (sample==null || other==null || !AgreedVictory(host,local.Key,sample,other))
            {
                Failed=true;
                return null;
            }
        }
        return next=='-' ? null : $"X{local.Serial}.{local.Tick}.{next} ";
    }
}
