using NativeCoop;

// Passive observer for the two local bridge readers. Only count a release
// after observing both original proposals and all three protocol decisions.
// A persisted release marker can outlive the action by many turns.
internal sealed class DualMonitor(Action<string> log)
{
    readonly Lock gate = new();
    State? host, guest;
    string? lastTurn;
    (string Map,int Encounter,int Serial,int Host,int Guest) ticket;
    int stage;
    string? proposal, response, outcome;
    public int Confirmed { get; private set; }
    // Report the first stable disagreement to the unattended trial. Do
    // not infer a desync while one game is finishing the previous move.
    public (int Turn,int HostHits,int GuestHits)? DifferentDamage
    {
        get
        {
            lock (gate)
            {
                if (host is not {Script:null, Battle:{Host:true,Cue:'t'} a, Action.Phase:"choose"} ||
                    guest is not {Script:null, Battle:{Host:false,Cue:'t'} b, Action.Phase:"choose"} ||
                    host.MapKey!=guest.MapKey || host.Round!=guest.Round || host.Action!=guest.Action ||
                    !a.SameBattle(b) || a.Damage==b.Damage) return null;
                return (host.Round,a.Damage.Length/3,b.Damage.Length/3);
            }
        }
    }

    public State? Choice
    {
        get
        {
            lock (gate)
                return host is {Script:null, Battle.Cue:'t', Action.Phase:"choose"} &&
                    guest is {Script:null, Battle.Cue:'t'} && host.Matches(guest) ? host : null;
        }
    }

    public void Observe(bool fromHost, State? sample)
    {
        lock (gate)
        {
            if (fromHost) host = sample;
            else guest = sample;
            if (host?.Battle is not { Host:true } a || guest?.Battle is not { Host:false } b ||
                host.MapKey != guest.MapKey || a.Encounter != b.Encounter)
            {
                stage = 0;
                return;
            }
            if (a.Cue == 't' && host.Matches(guest))
            {
                var turn = $"{host.MapKey} encounter {a.Encounter} turn {host.Context.Split(' ')[2]} {host.Action!.Owner}";
                if (lastTurn != turn) log($"Matched choice {turn}");
                lastTurn = turn;
            }
            if (a.Hit is not {} h || b.Hit is not {} g || h.Serial != g.Serial)
            {
                stage = 0;
                return;
            }
            var key = (host.MapKey,a.Encounter,h.Serial,h.Start,g.Start);
            if (ticket != key)
            {
                ticket = key;
                stage = 0;
            }
            if (stage == 0 && HitReceipt.Signal(guest,host) != null && g.Phase == 'p')
            {
                stage = 1;
                proposal = h.Evidence;
                response = g.Evidence;
                outcome = HostImpact.Resolve(host,guest,1)?.Token;
            }
            else if (stage == 1 && h.Evidence == proposal && g.Evidence == response &&
                g.Outcome == outcome && HitReceipt.Signal(host,guest) != null)
                stage = 2;
            else if (stage == 2 && g.Evidence == response && h.Outcome == outcome &&
                HitReceipt.Signal(guest,host) != null && g.Phase == 'a')
                stage = 3;
            else if (stage == 3 && h.Outcome == outcome && HitReceipt.Aligned(h,g))
            {
                stage = 4;
                Confirmed++;
                log($"Verified hit {h.Serial} in {host.MapKey} encounter {a.Encounter}, reciprocal releases {h.Start}/{g.Start}");
            }
        }
    }
}
