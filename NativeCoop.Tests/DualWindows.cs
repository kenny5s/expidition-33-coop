using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

// Loaded by the test launcher with Add-Type. Work in physical pixels even
// when PowerShell and the two UE windows use different DPI contexts.
public static class DualWindows
{
    [StructLayout(LayoutKind.Sequential)]
    public struct Bounds
    {
        public int Left, Top, Right, Bottom;
        public int Width => Right - Left;
        public int Height => Bottom - Top;
        public override string ToString() => $"{Width}x{Height} at {Left},{Top}";
    }

    public static Bounds Half(Bounds work, bool host)
    {
        if (work.Width < 640 || work.Height < 320)
            throw new ArgumentException("Primary work area too small for two windows.");
        int mid = work.Left + work.Width / 2;
        if (host) work.Right = mid;
        else work.Left = mid;
        return work;
    }

    // Keep both windows adjacent at the divider and stay inside the work area.
    public static Bounds Compact(Bounds half, bool host)
    {
        int width = Math.Min(half.Width, 1280);
        int height = Math.Min(half.Height, Math.Max(320, width * 9 / 16));
        half.Top += (half.Height - height) / 2;
        half.Bottom = half.Top + height;
        if (host) half.Left = half.Right - width;
        else half.Right = half.Left + width;
        return half;
    }

    public static string Options(Bounds b, bool pad)
    {
        string flags = $"-windowed -ForceRes -ResX={b.Width} -ResY={b.Height} -WinX={b.Left} -WinY={b.Top}";
        return flags + (pad ? " -ini:Engine:[ConsoleVariables]:Slate.RequireFocusForGamepadInput=0" :
            " -NoGamepad -DefaultViewportMouseCaptureMode=NoCapture");
    }

    [DllImport("user32.dll", SetLastError=true)]
    static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll", SetLastError=true)]
    static extern bool SystemParametersInfoW(uint action, uint param, out Bounds rect, uint flags);
    [DllImport("user32.dll", SetLastError=true)]
    static extern bool GetWindowRect(IntPtr window, out Bounds rect);
    [DllImport("user32.dll")]
    static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll", SetLastError=true)]
    static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll")]
    static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")]
    static extern bool GetClipCursor(out Bounds rect);
    [DllImport("user32.dll")]
    static extern bool ClipCursor(IntPtr rect);
    [DllImport("user32.dll")]
    static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string type, IntPtr title);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    static extern IntPtr SendMessageTimeoutW(IntPtr window,uint message,IntPtr capacity,
        [Out] StringBuilder text,uint flags,uint timeout,out IntPtr result);

    // A shipping build can exit without a log. Only classify static labels
    // of the failed test process's own error dialog. Keep paths, dumps and
    // account information out of diagnostic output.
    public static string CrashCategory(IntPtr dialog,int pid)
    {
        Check(dialog,pid);
        var child=IntPtr.Zero;
        for (int i=0;i<8;i++)
        {
            child=FindWindowExW(dialog,child,"Static",IntPtr.Zero);
            if (child==IntPtr.Zero) break;
            Check(child,pid);
            var label=new StringBuilder(4096);
            if (SendMessageTimeoutW(child,0x000D,(IntPtr)label.Capacity,label,2,100,out _)==IntPtr.Zero) continue;
            var text=label.ToString();
            foreach (var category in new[]{"Out of video memory","Out of memory","DXGI_ERROR_DEVICE_REMOVED",
                "GPU Crashed","D3D12","EXCEPTION_ACCESS_VIOLATION","Assertion failed","LowLevelFatalError"})
                if (text.Contains(category,StringComparison.OrdinalIgnoreCase)) return category;
        }
        return "No recognized error label";
    }

    static IntPtr PhysicalPixels()
    {
        var prior = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (prior == IntPtr.Zero) throw new Win32Exception();
        return prior;
    }

    public static Bounds WorkArea()
    {
        var prior = PhysicalPixels();
        try
        {
            if (!SystemParametersInfoW(0x30, 0, out var rect, 0)) throw new Win32Exception();
            return rect;
        }
        finally { SetThreadDpiAwarenessContext(prior); }
    }

    static void Check(IntPtr window, int pid)
    {
        if (window == IntPtr.Zero || GetWindowThreadProcessId(window, out uint owner) == 0 || owner != pid)
            throw new InvalidOperationException("Test window changed.");
    }

    public static Bounds Measure(IntPtr window, int pid)
    {
        Check(window, pid);
        var prior = PhysicalPixels();
        try
        {
            if (!GetWindowRect(window, out var current)) throw new Win32Exception();
            return current;
        }
        finally { SetThreadDpiAwarenessContext(prior); }
    }

    public static bool Place(IntPtr window, int pid, Bounds b)
    {
        Check(window, pid);
        var prior = PhysicalPixels();
        try
        {
            if (!GetWindowRect(window, out var current)) throw new Win32Exception();
            if (current.Left == b.Left && current.Top == b.Top &&
                current.Right == b.Right && current.Bottom == b.Bottom) return true;
            // Async positioning without activating either window or changing Z order.
            if (!SetWindowPos(window, IntPtr.Zero, b.Left, b.Top, b.Width, b.Height, 0x4014))
                throw new Win32Exception();
            return false;
        }
        finally { SetThreadDpiAwarenessContext(prior); }
    }

    public static bool NeedsRepair(Bounds current, Bounds wanted, bool minimized) =>
        !minimized && (current.Left != wanted.Left || current.Right != wanted.Right ||
            current.Top != wanted.Top || current.Bottom != wanted.Bottom);

    // A checkpoint load can reapply fullscreen settings after title placement.
    // Keep the original HWND and PID. Never activate or unminimize either game.
    public static bool Repair(IntPtr window, int pid, Bounds wanted)
    {
        var current = Measure(window, pid);
        return NeedsRepair(current, wanted, IsIconic(window)) && !Place(window, pid, wanted);
    }

    public static bool Focus(IntPtr window, int pid)
    {
        Check(window, pid);
        return GetForegroundWindow() == window || SetForegroundWindow(window);
    }

    public static bool Inside(Bounds clip, Bounds game) =>
        clip.Width > 0 && clip.Height > 0 && clip.Left >= game.Left && clip.Top >= game.Top &&
        clip.Right <= game.Right && clip.Bottom <= game.Bottom;

    // Only the interactive menu test reads the state of these three controls.
    // Start disarmed so a held key cannot make a choice on focus transfer.
    public sealed class Navigation
    {
        int held = 7;
        int row = 1;
        int revision;

        public string Step(int pressed, int count)
        {
            if (count != 3 && count != 4) throw new ArgumentException("Unknown test page.");
            int edge = pressed & ~held;
            held = pressed;
            if (pressed != edge || (edge != 1 && edge != 2 && edge != 4)) return "";
            if (edge == 1) row = row == 1 ? count : row - 1;
            if (edge == 2) row = row == count ? 1 : row + 1;
            return $"{++revision} {row} {(edge == 4 ? "select" : "focus")}";
        }

        public int Releases { get; private set; }

        public string Poll(IntPtr window, int pid, int menuRows)
        {
            if (window == IntPtr.Zero || GetForegroundWindow() != window) { held = 7; return ""; }
            Check(window, pid);
            var prior = PhysicalPixels();
            try
            {
                // Never clear another app's restriction. Leave an already
                // free desktop cursor alone. Do not move or hide the cursor.
                if (GetClipCursor(out var clip) && GetWindowRect(window, out var bounds) &&
                    Inside(clip, bounds) && GetForegroundWindow() == window && ClipCursor(IntPtr.Zero))
                    Releases++;
            }
            finally { SetThreadDpiAwarenessContext(prior); }
            if (menuRows == 0 || GetForegroundWindow() != window) return "";
            int keys = (GetAsyncKeyState(0x26)<0 ? 1 : 0) |
                       (GetAsyncKeyState(0x28)<0 ? 2 : 0) |
                       (GetAsyncKeyState(0x0d)<0 ? 4 : 0);
            return Step(keys, menuRows);
        }
    }
}
