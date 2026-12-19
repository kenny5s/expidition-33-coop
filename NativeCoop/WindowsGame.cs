using System.Diagnostics;
using System.Runtime.InteropServices;
using Nefarius.ViGEm.Client;
using Nefarius.ViGEm.Client.Targets;
using RemotePlay;

namespace NativeCoop;

// Both games must use the same device order, including at the character assignment screen.
// Host P1 is physical and P2 virtual. Guest P1 is virtual and P2 physical.
internal interface IPlayer : IGame, IDisposable
{
    bool Ready { get; }
    bool PadActive { get; }
}

internal sealed class WindowsGame : IPlayer
{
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

    [DllImport("user32.dll")]
    static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);

    readonly Bridge bridge;
    readonly uint physical, virtualSlot;
    readonly ViGEmClient bus;
    readonly IXbox360Controller device;
    uint gamePid;
    State? state;
    long nextRead;
    PadState last;
    internal bool P2AlreadyConnected { get; }
    internal static bool Connected(uint index) => XInputGetState(index, out _) == 0;
    public bool Ready => Connected(physical) && Connected(virtualSlot);
    public bool PadActive => XInputGetState(physical, out var raw) == 0 &&
        (raw.Buttons != 0 || raw.LT > 40 || raw.RT > 40 ||
        Math.Abs((int)raw.LX) > 9000 || Math.Abs((int)raw.LY) > 9000 ||
        Math.Abs((int)raw.RX) > 9000 || Math.Abs((int)raw.RY) > 9000);

    // After a previous guest exits, the physical pad can remain in P2 with P1 free.
    internal static bool CanStart(bool host, bool p1, bool p2) => host ? p1 && !p2 : !p1;

    public WindowsGame(bool host, Bridge bridge)
    {
        this.bridge = bridge;
        physical = host ? 0U : 1U;
        virtualSlot = 1 - physical;
        P2AlreadyConnected = XInputGetState(1, out _) == 0;
        if (!CanStart(host, XInputGetState(0, out _) == 0, P2AlreadyConnected))
            throw new InvalidOperationException(host ? "Connect only P1 before hosting." : "Unplug all controllers before joining.");
        bus = new ViGEmClient();
        try
        {
            device = bus.CreateXbox360Controller();
            device.AutoSubmitReport = false;
            device.Connect();
            if (!SpinWait.SpinUntil(() => XInputGetState(virtualSlot, out _) == 0, 5000))
                throw new InvalidOperationException("XInput did not register the virtual controller.");
        }
        catch
        {
            device?.Disconnect();
            bus.Dispose();
            throw;
        }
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

    public (State?, PadState) Capture(long now)
    {
        if (now >= nextRead)
        {
            nextRead = now + 20;
            state = bridge.Read(now);
        }
        if (state == null || !Focused() || XInputGetState(physical, out var raw) != 0 ||
            XInputGetState(virtualSlot, out _) != 0) return default;
        return (state, new((ushort)(raw.Buttons & 0xf3ff), raw.LT, raw.RT, raw.LX, raw.LY, raw.RX, raw.RY));
    }

    public void Apply(PadState pad, State? correction)
    {
        if ((pad != default || correction != null) && !Focused())
        {
            correction = null;
            pad = default;
        }
        if (pad != last)
        {
            device.ButtonState = pad.Buttons;
            device.LeftTrigger = pad.LT;
            device.RightTrigger = pad.RT;
            device.LeftThumbX = pad.LX;
            device.LeftThumbY = pad.LY;
            device.RightThumbX = pad.RX;
            device.RightThumbY = pad.RY;
            device.SubmitReport();
            last = pad;
        }
        if (correction != null) bridge.Correct(correction);
    }

    public void Dispose()
    {
        device.Disconnect();
        bus.Dispose();
    }
}
