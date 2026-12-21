using System.Runtime.InteropServices;
using System.Text;

namespace NativeCoop;

// Invoked only for explicit clipboard actions in the local menu.
internal static class InvitationClipboard
{
    const uint UnicodeText = 13;
    [DllImport("kernel32.dll")] static extern nint GetConsoleWindow();
    [DllImport("kernel32.dll")] static extern nint GlobalAlloc(uint flags, nuint size);
    [DllImport("kernel32.dll")] static extern nint GlobalFree(nint memory);
    [DllImport("kernel32.dll")] static extern nint GlobalLock(nint memory);
    [DllImport("kernel32.dll")] static extern bool GlobalUnlock(nint memory);
    [DllImport("kernel32.dll")] static extern nuint GlobalSize(nint memory);
    [DllImport("user32.dll")] static extern bool OpenClipboard(nint owner);
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("user32.dll")] static extern nint GetClipboardData(uint format);
    [DllImport("user32.dll")] static extern nint SetClipboardData(uint format, nint memory);

    static InvalidOperationException Busy() => new("Clipboard unavailable. Try again");
    static void Open()
    {
        var owner = GetConsoleWindow();
        if (owner == 0 || !OpenClipboard(owner)) throw Busy();
    }

    public static Invite Paste() => Invite.Parse(ReadText());
    internal static string ReadText()
    {
        Open();
        try
        {
            var h = GetClipboardData(UnicodeText);
            if (h == 0 || GlobalSize(h) is < 2 or > 2048) throw new FormatException();
            var p = GlobalLock(h);
            if (p == 0) throw Busy();
            try
            {
                var text = Marshal.PtrToStringUni(p, (int)GlobalSize(h) / 2);
                int end = text.IndexOf('\0');
                if (end < 0 || end > 256) throw new FormatException();
                return text[..end];
            }
            finally { GlobalUnlock(h); }
        }
        finally { CloseClipboard(); }
    }

    public static void Copy(Invite invitation)
    {
        byte[] data = Encoding.Unicode.GetBytes(invitation.ToString() + "\0");
        var h = GlobalAlloc(2, (nuint)data.Length); // GMEM_MOVEABLE
        if (h == 0) throw Busy();
        try
        {
            var p = GlobalLock(h);
            if (p == 0) throw Busy();
            try { Marshal.Copy(data, 0, p, data.Length); }
            finally { GlobalUnlock(h); }
            Open();
            try
            {
                if (!EmptyClipboard() || SetClipboardData(UnicodeText, h) == 0) throw Busy();
                h = 0; // Windows owns the buffer after a successful transfer.
            }
            finally { CloseClipboard(); }
        }
        finally { if (h != 0) GlobalFree(h); }
    }
}
