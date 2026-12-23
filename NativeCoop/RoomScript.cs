namespace NativeCoop;

// The network key only compares queue heads. Commands come from this
// machine's current tick and serial, never a remote Unreal object or method.
internal sealed class RoomScript(Func<State?> read,Action<string?> publish)
{
    public static RoomScript FromBridge(Bridge bridge,Action<string?> publish) =>
        new(()=>bridge.Read(Environment.TickCount64),publish);

    Transition? head;
    string? key;
    bool host;
    int last;

    internal static string Identity(Transition t)
    {
        // These adapters only need exact queue equality. Keep decisions
        // requiring actor ownership, inventory or victory evidence separate.
        if (t.Phase!='p' || t.Key.Split('.')[0] is not ("map" or "zone" or "interact" or "portal" or
            "travel" or "cinema" or "action" or "dialogue" or "screen" or "tower" or "enemy" or "battle"))
            throw new InvalidDataException("Script requires dedicated evidence");
        return $"script/{t.Serial}/{t.Key}";
    }

    internal string Prepare(bool fromHost,int serial)
    {
        if (head!=null || read() is not {Conflict:false,Script:{} t} || t.Serial!=serial)
            throw new InvalidDataException("Expected the next local queue head");
        key=Identity(t);
        host=fromHost;
        head=t;
        last=t.Tick;
        return key;
    }

    internal async Task<bool> Confirm(RoomDecision id,RoomPhase phase,CancellationToken ct)
    {
        if (key!=id.Key || head==null) return false;
        if (phase==RoomPhase.Proposed)
        {
            if (read() is not {Conflict:false,Script:{Phase:'p'} q} || q.Serial!=head.Serial ||
                q.Key!=head.Key || q.Tick<last) return false;
            last=q.Tick;
            return true;
        }
        await Move(phase==RoomPhase.Applied ? host?'c':'d' : 'v',ct);
        return true;
    }

    internal async Task Retire(RoomDecision id,CancellationToken ct)
    {
        if (key!=id.Key) throw new InvalidDataException("Mismatched release");
        await Move('r',ct);
        head=null;
        key=null;
    }

    async Task Move(char next,CancellationToken ct)
    {
        char from=next switch { 'r'=>'v', 'v'=>host?'c':'d', _=>'p' };
        int issued=0;
        var expected=head!;
        try
        {
            while (true)
            {
                ct.ThrowIfCancellationRequested();
                var s=read();
                if (s==null) { await Task.Delay(5,ct); continue; }
                if (s.Conflict) throw new InvalidDataException("Local script stopped");
                var q=s.Script;
                if (next=='r' && issued>0)
                {
                    if (q==null && (s.Battle?.Revision ?? s.Sample)>issued ||
                        q is {Phase:'p'} && q.Serial==expected.Serial+1 && q.Tick>issued) return;
                    if (q==null && s.Paused) { await Task.Delay(5,ct); continue; }
                }
                if (q==null || q.Serial!=expected.Serial || q.Key!=expected.Key || q.Tick<last)
                    throw new InvalidDataException("Local queue changed during room decision");
                last=q.Tick;
                if (q.Phase==next && issued>0 && last>issued) return;
                if (q.Phase!=from) throw new InvalidDataException("Unexpected local script phase");
                if (issued==0 || last-issued>=4)
                {
                    issued=last;
                    publish($"X{q.Serial}.{issued}.{next} ");
                }
                await Task.Delay(5,ct);
            }
        }
        finally { publish(null); }
    }
}

internal sealed partial class RoomConnection
{
    int scriptSerial;

    public Task<RoomDecision> DecideScript(RoomScript script,CancellationToken ct)
    {
        if (!Ready) throw new InvalidOperationException("Room unavailable for script");
        return DecideCore(script.Confirm,script,ct);
    }
}
