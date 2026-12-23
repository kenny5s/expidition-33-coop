using System.Diagnostics;
using System.Runtime.InteropServices;
using Nefarius.ViGEm.Client;
using Nefarius.ViGEm.Client.Targets;
using RemotePlay;

namespace NativeCoop;

internal interface IPlayer : IGame, IDisposable
{
    PadLayout Layout { get; }
    PadCheck Check { get; }
    string ActivePads { get; }
    int NameButtons { get; }
    void Recheck();
}

internal interface IPadBackend : IDisposable
{
    PadState? Read(int index);
    void Reserve(int index);
    void Write(int index, PadState pad);
}

// Owns the backend and every reservation, including those made before a
// partially failed setup. Only slots in the local range reach the network.
internal sealed class ControllerSet : IDisposable
{
    readonly IPadBackend backend;
    readonly bool host;
    readonly PadLayout layout;
    readonly PadConfirmation confirmation;
    readonly Lock gate = new();
    Pads last;
    PadState lastShared;

    internal static bool CanStart(PadLayout layout, bool host, int connected) => layout.SharesHere(host)
        ? connected==(host ? 1 : 0) : host
        ? connected == layout.Mask(true)
        : (connected & ~layout.Mask(false)) == 0;

    public ControllerSet(IPadBackend backend, PadLayout layout, bool host)
    {
        this.backend = backend;
        this.layout = layout;
        this.host = host;
        confirmation = new(layout, host);
        try
        {
            int occupied = 0;
            for (int i = 0; i < 4; i++) if (backend.Read(i) != null) occupied |= 1 << i;
            if (!CanStart(layout, host, occupied))
                throw new InvalidOperationException(layout.SharesHere(host) && host ? "Connect only P1 before reserving shared P2." :
                    host ? $"Connect only {layout.Slots(true)} before hosting."
                    : "Unplug controllers before reserving host slots.");
            // On the dual side keep physical P1 (host) or P3 (guest).
            // Slot 2 is a virtual reaction pad. The second physical input
            // always uses XInput slot 4, outside the mod's three positions.
            for (int i=0; i<layout.Total; i++)
                if ((layout.Mask(!host)&(1<<i))!=0 || layout.SharesHere(host) && i==1)
                    backend.Reserve(i);
        }
        catch
        {
            backend.Dispose();
            throw;
        }
    }

    public (PadCheck Check, Pads Local) Poll()
    {
        lock (gate)
        {
            int connected = 0;
            Pads local = default;
            for (int i = 0; i < 4; ++i)
            {
                if (backend.Read(i) is not { } input) continue;
                connected |= 1 << i;
                if (layout.SharesHere(host))
                {
                    if (i==3) local=host ? local with {Second=input} : local with {First=input};
                    if (i==layout.Partner-1) local=host ? local with {First=input} : local with {Second=input};
                    continue;
                }
                if ((layout.Mask(host) & (1 << i)) != 0)
                    local = i == layout.First(host) ? local with { First = input } : local with { Second = input };
            }
            if (layout.SharesHere(host))
            {
                bool missing=(connected&8)==0;
                connected &= 7;
                if (missing) connected &= ~2;
                var check=confirmation.Poll(connected,local);
                if (missing)
                    check=check with { Prompt=host ? "Connect second pad as XInput 4 for shared P2" :
                        "Connect P3 first, then XInput 4 for shared P2" };
                return (check,local);
            }
            return (confirmation.Poll(connected, local), local);
        }
    }

    public void Recheck() { lock (gate) confirmation.Reset(); }

    public void Submit(Pads pads)
    {
        for (int i = 0; i < layout.Count(!host); ++i)
        {
            if (pads[i] == last[i]) continue;
            backend.Write(layout.First(!host) + i, pads[i]);
            last = i == 0 ? last with { First = pads.First } : last with { Second = pads.Second };
        }
    }

    public void Shared(PadState pad)
    {
        if (!layout.SharesHere(host) || lastShared==pad) return;
        backend.Write(1,pad);
        lastShared=pad;
    }

    public void Dispose() => backend.Dispose();
}

internal sealed class WindowsPads : IPadBackend
{
    readonly ViGEmClient bus = new();
    readonly IXbox360Controller?[] devices = new IXbox360Controller?[4];
    readonly uint[] packets = new uint[4];

    [DllImport("xinput1_4.dll")]
    static extern uint XInputGetState(uint index, out InputState state);

    [StructLayout(LayoutKind.Sequential)]
    struct InputState
    {
        public uint Packet;
        public ushort Buttons;
        public byte LT, RT;
        public short LX, LY, RX, RY;
    }

    internal static bool Connected(uint index) => XInputGetState(index, out _) == 0;

    public PadState? Read(int index)
    {
        if (XInputGetState((uint)index, out var raw) != 0)
        {
            packets[index] = 0;
            return null;
        }
        if (devices[index] is { } remote)
        {
            if (remote.UserIndex != index) throw new InvalidOperationException("Virtual controller moved. Restart setup.");
            return new PadState(); // Occupied, but never read virtual input into a local report.
        }
        // A reset packet counter can reveal a replacement between two polls.
        bool reset = raw.Packet < packets[index];
        packets[index] = raw.Packet;
        if (reset) return null;
        return new((ushort)(raw.Buttons & 0xf3ff), raw.LT, raw.RT, raw.LX, raw.LY, raw.RX, raw.RY);
    }

    public void Reserve(int index)
    {
        if (Connected((uint)index)) throw new InvalidOperationException($"P{index+1} is already occupied.");
        var device = devices[index] = bus.CreateXbox360Controller();
        device.AutoSubmitReport = false;
        device.Connect();
        if (!SpinWait.SpinUntil(() =>
        {
            if (!Connected((uint)index)) return false;
            try { return device.UserIndex == index; }
            catch (Nefarius.ViGEm.Client.Targets.Xbox360.Exceptions.Xbox360UserIndexNotReportedException) { return false; }
        }, 3500)) throw new InvalidOperationException($"Could not reserve P{index+1}. Check controller order.");
    }

    public void Write(int index, PadState pad)
    {
        var device = devices[index] ?? throw new InvalidOperationException("Unreserved virtual slot");
        device.ButtonState = pad.Buttons;
        device.LeftTrigger = pad.LT;
        device.RightTrigger = pad.RT;
        device.LeftThumbX = pad.LX;
        device.LeftThumbY = pad.LY;
        device.RightThumbX = pad.RX;
        device.RightThumbY = pad.RY;
        device.SubmitReport();
    }

    public void Dispose()
    {
        for (int i = devices.Length - 1; i >= 0; i--)
        {
            if (devices[i] is not { } device) continue;
            try { device.Disconnect(); }
            catch (Exception e) { Console.Error.WriteLine($"Failed to release P{i+1}: {e.Message}"); }
            devices[i] = null;
        }
        bus.Dispose();
    }
}

internal interface ISharedReaction
{
    void Shared(PadState pad);
}

internal sealed class WindowsGame : IPlayer, ISharedReaction
{
    [DllImport("user32.dll")]
    static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);

    readonly Bridge bridge;
    readonly bool host;
    readonly ControllerSet controllers;
    uint gamePid;
    State? state;
    long nextRead;

    public PadLayout Layout { get; }
    internal TrialInputs? TrialInputs { get; set; }
    public PadCheck Check => controllers.Poll().Check;
    public int NameButtons
    {
        get
        {
            if (!Focused()) return 0;
            var sample = controllers.Poll();
            if (!sample.Check.Ready) return 0;
            var buttons = 0;
            for (int i=0; i<Layout.Count(host); i++)
                if ((sample.Local[i].Buttons & 0x8000) != 0) buttons |= 1 << (Layout.First(host)+i);
            return buttons;
        }
    }
    public void Recheck() => controllers.Recheck();
    public string ActivePads
    {
        get
        {
            var local = controllers.Poll().Local;
            var active = new List<string>();
            for (int i = 0; i < Layout.Count(host); i++)
            {
                var p = local[i];
                if (p.Buttons != 0 || p.LT > 40 || p.RT > 40 ||
                    Math.Abs((int)p.LX) > 9000 || Math.Abs((int)p.LY) > 9000 ||
                    Math.Abs((int)p.RX) > 9000 || Math.Abs((int)p.RY) > 9000)
                    active.Add($"P{Layout.First(host)+i+1}");
            }
            return active.Count == 0 ? "Move a stick on each pad" : "Input  /  " + string.Join(" + ", active);
        }
    }

    public WindowsGame(bool host, Bridge bridge, PadLayout layout)
    {
        this.bridge = bridge;
        this.host = host;
        Layout = layout;
        controllers = new(new WindowsPads(), layout, host);
    }

    bool Focused()
    {
        GetWindowThreadProcessId(GetForegroundWindow(), out uint pid);
        if (pid == 0) return false;
        if (pid == gamePid) return true;
        try
        {
            using var p = Process.GetProcessById((int)pid);
            if (!p.ProcessName.Equals("SandFall-Win64-Shipping", StringComparison.OrdinalIgnoreCase)) return false;
            gamePid = pid;
            return true;
        }
        catch (ArgumentException) { return false; }
    }

    public (State?, Pads, PadCheck) Capture(long now)
    {
        if (now >= nextRead)
        {
            nextRead = now + 20;
            state = bridge.Read(now);
        }
        var sample = controllers.Poll();
        if (!sample.Check.Ready || state == null || !Focused())
        {
            TrialInputs?.Observe(false,default,0);
            return (null, default, sample.Check);
        }
        TrialInputs?.Observe(state is {LoadNumber:1,Battle.Encounter:1,Paused:false},sample.Local,Layout.Count(host));
        return (state, sample.Local, sample.Check);
    }

    public void Apply(Pads pads, State? correction)
    {
        if ((pads != default || correction != null) && !Focused())
        {
            correction = null;
            pads = default;
        }
        controllers.Submit(pads);
        if (!host && correction != null) bridge.Correct(correction);
    }

    public void Shared(PadState pad) => controllers.Shared(Focused() ? pad : default);
    public void Dispose() => controllers.Dispose();
}
