using System.Security.Cryptography;
using System.Text;

namespace NativeCoop;

// Recompute from each local game. A matching Lua key alone does not show
// that the same encounter, party, inventory row or damage history is held.
internal static class RoomEvidence
{
    // A guest can have the local continuation prepared while the host
    // has already entered the destination. Check each side at its actual
    // stage. Battle arrival is a separate unanimous event.
    internal static bool Prepared(State host,State guest,string? priorWorld=null)
    {
        if (host.Script is not {Phase:'p'} h || guest.Script is not {Phase:'p'} g ||
            h.Serial!=g.Serial || h.Key!=g.Key || host.MapKey!=guest.MapKey ||
            host.LoadNumber==0 || guest.Paused || host.Paused) return false;
        // ForceLoadLastSave dispatches ChangeMapByName from the departing
        // world. Only the new, already loaded world can report that receipt.
        // Bind it to the last granted world and the exact next destination.
        if (h.Key.StartsWith("travel.",StringComparison.Ordinal) &&
            !h.Key.StartsWith($"travel.{host.MapKey}.",StringComparison.Ordinal))
        {
            var destination=host.MapKey.Split('@')[0];
            return host.LoadNumber>1 && priorWorld==$"{destination}@{host.LoadNumber-1}" &&
                host.Position!=null && guest.Position!=null && host.Context==guest.Context &&
                host.Outcome==null && guest.Outcome==null &&
                h.Key==$"travel.{priorWorld}.{destination}.Level.SpawnPoint.Generic.Dynamic";
        }
        if (h.Key.StartsWith("tower.") && guest.Position!=null)
            return Transitions.Proposed(host,'T') && TowerTrial.Follow(guest,host)!=null;
        if (h.Key.StartsWith("enemy.") && guest.Position!=null)
            return Transitions.Proposed(host,'E') && WorldEnemy.Follow(guest,host)!=null;
        if (h.Key.StartsWith("menu.") && host.Outcome==guest.Outcome &&
            (Transitions.Proposed(host,'O') && guest.Position!=null ||
            Transitions.Proposed(host,'C') && guest.Screen?.StartsWith("inventory.")==true)) return true;
        if (h.Key==$"menu.{host.MapKey}.items") return Inventory.Agree(host,guest,h);
        if (h.Key.StartsWith("towerexit.") && guest.Screen=="dialogue.towerreturn" &&
            host.Outcome==guest.Outcome)
        {
            _=Identity(host,true,host.LoadNumber);
            return true;
        }
        return Identity(host,true,host.LoadNumber)==Identity(guest,false,host.LoadNumber);
    }

    internal static string Identity(State s,bool host,int epoch)
    {
        if (epoch<=0 || s.LoadNumber!=epoch || s.Paused || s.Script is not {Phase:'p'} t ||
            s.Battle is {} local && local.Host!=host)
            throw new InvalidDataException("Unconfirmed local room load or role");
        string kind=t.Key.Split('.')[0];
        string start=$"{kind}.{s.MapKey}.";
        if (!t.Key.StartsWith(start,StringComparison.Ordinal))
            throw new InvalidDataException("Room event outside the loaded map");
        string detail=t.Key[start.Length..];
        string key=$"script/{t.Serial}/{t.Key}";
        if (kind is "zone" or "interact" or "portal" or "travel" or "cinema" or "action" or "dialogue" or "screen" ||
            kind=="map" && detail=="arrive") return key;

        var o=s.Outcome;
        var b=s.Battle;
        bool valid=kind switch
        {
            "battle" => b!=null && detail==$"{b.Encounter}",
            "tower" => b?.Trial is {} stage && detail==$"{b.Encounter}.{stage.Index}.{stage.Count}",
            "enemy" => b?.Enemy is {} enemy && detail==$"{b.Encounter}.{enemy.Key}",
            "pick" => CombatChoice.Pick(s,t.Key),
            "forced" => CombatChoice.Forced(s,t.Key),
            "menu" when detail=="open" => s.Screen?.StartsWith("inventory.",StringComparison.Ordinal)==true,
            "menu" when detail=="close" => s.Position!=null,
            "menu" => Inventory.Panel(s.Screen) && Inventory.Agree(s,s,t),
            "verdict" => o is {Result:1} && s.Screen=="verdict.1" && detail==$"{o.Encounter}.{o.LastTurn}.1",
            "rewards" => o is {Result:1} && detail==$"{o.Encounter}",
            "result" => o is {Result:>0} && detail==$"{o.Encounter}.{o.Result}",
            "towerexit" => o is {Result:>0} && s.Position!=null &&
                detail.Split('.') is [var encounter,var index,var count,var result] && encounter==$"{o.Encounter}" &&
                result==$"{o.Result}" && TowerTrial.Parse(index+"."+count,s.MapKey).Count>0,
            _ => false
        };
        if (!valid) throw new InvalidDataException("Missing local room evidence");
        string evidence;
        if (b!=null)
        {
            if (b.Life.Contains('q') || b.Hit?.Waiting==true || b.Opening!=null)
                throw new InvalidDataException("Unsettled battle event");
            // Initiative ticks while a different PC is loading. Compare
            // the exact turn, identity, HP, AP and status, excluding the
            // last continuously advancing initiative field on each row.
            // Preserve the full ordered roster and the committed receipt.
            var words=s.Text.Split(' ');
            evidence=string.Join('|',words[3],s.Round,b.Encounter,b.Kinds,b.Life,b.Defense,b.Targets,b.Acquired,
                b.Single,b.Events,b.Damage,b.Cue,b.Seat,b.IndividualMask,b.Reactions,b.Trial?.Index,b.Trial?.Count,
                b.Enemy?.Key,b.Hit?.Serial,b.Hit?.Evidence,b.Hit?.Outcome,string.Join(' ',words[5..].Select(row=>row[..row.LastIndexOf(':')])));
        }
        else evidence=string.Join('|',kind=="menu" ? s.Screen : null,o?.Encounter,o?.LastTurn,o?.Result,o?.Damage);
        // A full history can exceed the 1024-byte room frame.
        return key+"/"+Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(evidence)));
    }
}
