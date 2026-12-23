using RemotePlay;

namespace NativeCoop;

// Counts determine ownership. Neither peer can send an arbitrary slot index.
internal sealed record PadLayout
{
    public static readonly PadLayout Pair = new(1, 1);
    public static readonly PadLayout TwoHost = new(2, 1);
    public static readonly PadLayout TwoGuest = new(1, 2);

    public static readonly PadLayout SharedHost = new(2, 1, true);
    public static readonly PadLayout SharedGuest = new(1, 2, true);

    private PadLayout(int host, int guest, bool shared=false) => (Host, Guest, Shared) = (host, guest, shared);
    public bool Shared { get; }
    public bool SharesHere(bool host) => Shared && Count(host)==2;
    public int Partner => Host==2 ? 1 : 3;
    public string Label(int seat) => Shared && seat==2 ? $"P2 + P{Partner}" : $"P{seat}";
    public int Host { get; }
    public int Guest { get; }
    public int Total => Host + Guest;
    public bool Multi => Total == 3;
    public string Code => $"{Host}+{Guest}"+(Shared ? "s" : "");
    public int First(bool host) => host ? 0 : Host;
    public int Count(bool host) => host ? Host : Guest;
    public int Mask(bool host) => ((1 << Count(host)) - 1) << First(host);
    public Pads Route(bool senderHost, int seat, Pads pads)
    {
        int port = seat - 1 - First(senderHost);
        if (port < 0 || port >= Count(senderHost)) return default;
        return port == 0 ? new(pads.First) : new(default, pads.Second);
    }
    public string Slots(bool host) => Count(host) == 1 ? $"P{First(host)+1}" : $"P{First(host)+1} + P{First(host)+2}";

    public static PadLayout SharedLayout(string code) => code switch
    {
        "2+1s" => SharedHost, "1+2s" => SharedGuest,
        _ => throw new FormatException("Unknown shared controller layout.")
    };

    public static PadLayout Parse(string code) => code switch
    {
        "1+1" => Pair, "2+1" => TwoHost, "1+2" => TwoGuest,
        _ => throw new FormatException("Choose 1+1, 2+1 or 1+2. The co-op mod supports three players.")
    };
}

// Adjacent reports in local order, without an allocation on each input poll.
internal readonly record struct Pads(PadState First, PadState Second = default)
{
    public static implicit operator Pads(PadState pad) => new(pad);
    public PadState this[int i] => i switch
    {
        0 => First, 1 => Second, _ => throw new ArgumentOutOfRangeException(nameof(i))
    };
    public bool Start => ((First.Buttons | Second.Buttons) & 0x10) != 0;
    public Pads WithoutStart() => new(First with { Buttons = (ushort)(First.Buttons & ~0x10) },
        Second with { Buttons = (ushort)(Second.Buttons & ~0x10) });
}

internal readonly record struct PadCheck(bool Ready, uint Revision, string Prompt = "");

// In this optional layout P2 is a reaction pad for two people on one PC.
// No stick movement, menu shortcuts or START/BACK. A held button across a
// roster change or a stall must be released before the next grant.
internal sealed class SharedReaction
{
    (string World,int Encounter,int Turn,char Cue,int Opening,string Owner,string Skill)? prior;
    bool armed;
    public PadState Sample(PadLayout layout,bool host,State? state,Pads pads,bool agreed)
    {
        if (!agreed || !layout.SharesHere(host) ||
            state is not { Paused:false, Script:null, Battle:{} b, Action:{Phase:"act"} action } ||
            !(b is { Cue:'g' or 'q' or 's', Seat:2, Opening.Phase:'a' } ||
                b.Cue=='i' && (b.IndividualMask&2)!=0))
        {
            prior=null;
            armed=false;
            return default;
        }
        var key=(state.MapKey,b.Encounter,state.Round,b.Cue,b.Opening?.Start ?? 0,action.Owner,action.Skill);
        if (key!=prior) armed=false;
        prior=key;
        var a=pads.First;
        var z=pads.Second;
        var value=new PadState((ushort)((a.Buttons | z.Buttons)&0xf300),
            Math.Max(a.LT,z.LT),Math.Max(a.RT,z.RT),0,0,0,0);
        if (armed) return value;
        armed=value.Buttons==0 && value.LT<30 && value.RT<30;
        return default;
    }
}

// Check each local pad independently. The initial release prevents a held LB
// from certifying a new assignment. Recheck on both peers after hot-plug.
internal sealed class PadConfirmation(PadLayout layout, bool host)
{
    int released, pressed;
    bool allPresent, verified;
    uint revision;
    public void Reset()
    {
        released = pressed = 0;
        verified = false;
    }

    public PadCheck Poll(int connected, Pads local)
    {
        int expected = (1 << layout.Total) - 1;
        if (connected != expected)
        {
            if (allPresent) revision++;
            allPresent = false;
            Reset();
            if ((connected & ~expected) != 0) return new(false, revision, "Disconnect extra controllers");
            if ((connected & layout.Mask(!host)) != layout.Mask(!host))
                return new(false, revision, "Virtual pad missing. Return to controller setup");
            return new(false, revision, $"Connect {layout.Slots(host)}    /    Virtual {layout.Slots(!host)} ready");
        }

        allPresent = true;
        if (!layout.Multi || verified) return new(true, revision);
        for (int i = 0; i < layout.Count(host); i++)
        {
            int bit = 1 << i;
            if ((local[i].Buttons & 0x100) == 0) released |= bit;
            else if ((released & bit) != 0) pressed |= bit;
        }
        for (int i = 0; i < layout.Count(host); i++)
        {
            int slot = layout.First(host) + i + 1;
            if ((local[i].Buttons & 0x100) != 0) return new(false, revision, $"Release LB on P{slot}");
            if ((pressed & (1 << i)) == 0) return new(false, revision, $"Press and release LB on P{slot}");
        }
        verified = true;
        return new(true, revision);
    }
}
