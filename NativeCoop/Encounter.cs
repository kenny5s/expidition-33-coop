using System.Globalization;

namespace NativeCoop;

// The painting presents a contiguous list of unlocked trials and then
// Leave. Send the zero-based row and the size of the unlocked list. No
// actor, Blueprint path, save data or arbitrary dialogue strings travel.
internal sealed record TowerTrial(int Index, int Count)
{
    public const string Map = "Level_Side_CleasTower";

    public static TowerTrial Parse(string value, string map)
    {
        static int Number(string s) =>
            int.TryParse(s,NumberStyles.None,CultureInfo.InvariantCulture,out int n) &&
            (s.Length == 1 || s[0] != '0') ? n : -1;
        if (!map.StartsWith(Map+"@",StringComparison.Ordinal) ||
            value.Split('.') is not [var a,var b] || Number(b) is <1 or >33 ||
            Number(a)<0 || Number(a)>=Number(b))
            throw new InvalidDataException("Bad tower trial");
        return new(Number(a),Number(b));
    }

    // Only the local guest companion may issue a mailbox instruction.
    // This is called after the campaign, connection and freshness checks.
    public static string? Follow(State local, State peer)
    {
        if (local.Position == null || local.MapKey != peer.MapKey ||
            peer.Battle is not {Host:true, Trial:{} trial} battle ||
            battle.Encounter-1 != (local.Outcome?.Encounter ?? 0)) return null;
        return $"T{local.LoadNumber}.{battle.Encounter}.{trial.Index}.{trial.Count}.{battle.Revision} ";
    }
}

// Resolve an ordinary world encounter only against an already loaded
// local actor. This key is for equality, never for object lookup by path.
internal sealed record WorldEnemy(string Key)
{
    public static WorldEnemy Parse(string key, string map)
    {
        if (!map.Contains('@') || map.StartsWith(TowerTrial.Map+"@",StringComparison.Ordinal) || key.Length>260 ||
            key.Split('.') is not [[('0' or '1'),('0' or '1')],_,_,_,_] ||
            key.Split('.').Skip(1).Any(p=>p is "" or "None" || p.Length>96 ||
                !p.All(c=>char.IsAsciiLetterOrDigit(c) || c=='_')))
            throw new InvalidDataException("Bad world enemy identity");
        return new(key);
    }

    public static string? Follow(State local, State peer)
    {
        if (local.Position==null || local.MapKey!=peer.MapKey ||
            peer.Battle is not {Host:true, Enemy:{} enemy} battle ||
            battle.Encounter-1 != (local.Outcome?.Encounter ?? 0)) return null;
        return $"E{local.LoadNumber}.{battle.Encounter}.{battle.Revision}.{enemy.Key} ";
    }
}

// The host names a guest observation it has matched. The guest returns
// that number with its inputs. Never carry a grant through a different
// load, screen, turn, change of seat, pause or link stall.
internal sealed class ChoiceWindow
{
    State? current;
    int first;
    public int Outgoing { get; private set; }
    internal static bool Fresh(int first,int revision,int received) =>
        first>0 && received>=first && received<=revision && revision-received<=6;

    // A network round trip can span far more than six game ticks. Keep
    // the exact observations of this uninterrupted turn, on a local clock.
    // Repeated samples cannot refresh their timestamp or rewind an echo.
    readonly Dictionary<int,long> observed = [];
    readonly Queue<int> order = new();
    int latest, accepted;
    internal static bool TurnFresh(int first,int current,int received,int accepted,long seen,long now) =>
        first>0 && received>=first && received<=current && received>=accepted &&
        seen>=0 && now>=seen && now-seen<=500;

    public bool Advance(bool host, State? local, State? peer, int received, long now)
    {
        Outgoing = 0;
        if (local is not { ControlRevision:>0 } || peer is not { ControlRevision:>0 } ||
            local.Battle?.Host == !host || peer.Battle?.Host == host || !local.Matches(peer))
        {
            current = null;
            return false;
        }
        int revision = host ? peer.ControlRevision : local.ControlRevision;
        if (current?.Continues(local) != true)
        {
            first = revision;
            observed.Clear();
            order.Clear();
            accepted = latest = 0;
        }
        current = local;
        bool valid;
        if (local.Battle!=null)
        {
            if (revision<latest) { current=null; return false; }
            if (revision>latest)
            {
                if (order.Count==512) observed.Remove(order.Dequeue());
                observed.Add(revision,now);
                order.Enqueue(revision);
                latest=revision;
            }
            valid=observed.TryGetValue(received,out long seen) &&
                TurnFresh(first,revision,received,accepted,seen,now);
            if (valid) accepted=received;
        }
        else valid=Fresh(first,revision,received);
        Outgoing = host ? revision : valid ? received : 0;
        return valid;
    }
}

internal static class CampaignControls
{
    // Navigation uses P1. Remote pads may submit only their own observed
    // combat reaction. Apply this policy at both ends of the connection.
    public static Pads Filter(PadLayout layout,bool senderHost,State? state,Pads pads,bool approved)
    {
        if (state is not { Paused:false, Script:null }) return default;
        if (Inventory.Panel(state.Screen)) return default;
        // A bound campaign combo has a grade channel. Never deliver a
        // second physical edge to the follower while it awaits that grade.
        if (state.Battle is { Cue:'q', Opening.Phase:'a' }) return default;
        if (DefensePlayback.Eligible(state)) return default;
        if (state.Battle is { Cue:'g' or 'q' or 's' } reaction)
            return layout.Route(senderHost,reaction.Seat,pads.WithoutStart());
        if (state.Battle is { Cue:'i' } group)
        {
            int local=(group.IndividualMask & layout.Mask(senderHost)) >> layout.First(senderHost);
            return new Pads((local & 1)!=0 ? pads.First : default, (local & 2)!=0 ? pads.Second : default).WithoutStart();
        }
        if (!senderHost || !approved || state.ControlRevision==0) return default;
        return layout.Route(true,1,pads.WithoutStart());
    }
}
