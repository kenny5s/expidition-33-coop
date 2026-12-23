using System.Buffers.Binary;
using System.Security.Cryptography;

namespace NativeCoop;

// One campaign slot. The sender never supplies a file name or destination.
// Index is kept separate because it is metadata, never another playable slot.
internal sealed record Checkpoint(int Slot, byte[] Save, byte[] Index)
{
    internal const int MaxSlot = 9, MaxSave = 16 * 1024 * 1024, MaxIndex = 1024 * 1024;
    const int Header = 9, Digest = 32;
    internal const int MaxSize = Header + MaxSave + MaxIndex + Digest;

    internal static string FileName(int slot) => slot is >= 0 and <= MaxSlot
        ? $"EXPEDITION_{slot}.sav" : throw new InvalidDataException("Invalid campaign slot.");

    internal void Validate()
    {
        _ = FileName(Slot);
        if (Save.Length is < 32 or > MaxSave || Index.Length is < 32 or > MaxIndex)
            throw new InvalidDataException("Invalid checkpoint size.");
    }

    internal byte[] Encode()
    {
        Validate();
        byte[] data = new byte[Header + Save.Length + Index.Length + Digest];
        data[0] = (byte)Slot;
        BinaryPrimitives.WriteInt32LittleEndian(data.AsSpan(1), Save.Length);
        BinaryPrimitives.WriteInt32LittleEndian(data.AsSpan(5), Index.Length);
        Save.CopyTo(data, Header);
        Index.CopyTo(data, Header + Save.Length);
        SHA256.HashData(data.AsSpan(0, data.Length - Digest), data.AsSpan(data.Length - Digest));
        return data;
    }

    // Only call after Encode or a successful Decode. The final bytes
    // identify the exact slot, save and index bytes in the transfer.
    internal static string Receipt(ReadOnlySpan<byte> envelope) =>
        Convert.ToHexString(envelope[^Digest..]);

    internal static Checkpoint Decode(ReadOnlySpan<byte> data)
    {
        if (data.Length is < Header + Digest or > MaxSize)
            throw new InvalidDataException("Invalid checkpoint envelope.");
        int save = BinaryPrimitives.ReadInt32LittleEndian(data[1..]);
        int index = BinaryPrimitives.ReadInt32LittleEndian(data[5..]);
        if (save is < 32 or > MaxSave || index is < 32 or > MaxIndex ||
            Header + save + index + Digest != data.Length ||
            !SHA256.HashData(data[..^Digest]).AsSpan().SequenceEqual(data[^Digest..]))
            throw new InvalidDataException("Incomplete or damaged checkpoint.");
        var result = new Checkpoint(data[0], data.Slice(Header, save).ToArray(), data.Slice(Header + save, index).ToArray());
        result.Validate();
        return result;
    }
}

// Reject reparse points, including at a parent. Do not follow links from a
// user-selected source into a different profile, or from a private destination.
internal static class CampaignFiles
{
    internal const string Index = "SavesContainer.sav";

    internal static string Ordinary(string path)
    {
        path = Path.GetFullPath(path);
        if (OperatingSystem.IsWindows() && (path.StartsWith(@"\\") || path[2..].Contains(':')))
            throw new InvalidDataException("Use a local, ordinary campaign directory.");
        for (string? p = path; p != null; p = Path.GetDirectoryName(p))
        {
            if ((File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0)
                throw new InvalidDataException("Linked campaign files are not supported.");
        }
        return path;
    }

    internal static Checkpoint Read(string folder, int slot)
    {
        using var save = File.Open(Ordinary(Path.Combine(folder, Checkpoint.FileName(slot))), FileMode.Open, FileAccess.Read, FileShare.Read);
        using var index = File.Open(Ordinary(Path.Combine(folder, Index)), FileMode.Open, FileAccess.Read, FileShare.Read);
        static byte[] ReadBounded(FileStream file, int limit)
        {
            if (file.Length < 32 || file.Length > limit) throw new InvalidDataException("Unexpected save size.");
            byte[] bytes = new byte[file.Length];
            file.ReadExactly(bytes);
            return bytes;
        }
        var result = new Checkpoint(slot, ReadBounded(save, Checkpoint.MaxSave), ReadBounded(index, Checkpoint.MaxIndex));
        result.Validate();
        return result;
    }

    internal static async Task<Checkpoint> Stable(string folder, int slot, CancellationToken ct)
    {
        Checkpoint? previous = null;
        for (int i = 0; i < 20; i++)
        {
            ct.ThrowIfCancellationRequested();
            try
            {
                var next = Read(folder, slot);
                if (previous != null && next.Save.AsSpan().SequenceEqual(previous.Save) &&
                    next.Index.AsSpan().SequenceEqual(previous.Index)) return next;
                previous = next;
            }
            catch (IOException) { previous = null; }
            await Task.Delay(175, ct);
        }
        throw new IOException("Checkpoint unavailable or still being saved.");
    }

    // A crash never leaves a partially written file. Only publish a load
    // request once both files have been read back and compared to the offer.
    internal static void Publish(string directory, string name, ReadOnlySpan<byte> data)
    {
        Ordinary(directory);
        if (Path.GetFileName(name) != name || name.Contains(':')) throw new InvalidDataException("Invalid file name.");
        var path = Path.Combine(directory, name);
        if (File.Exists(path)) Ordinary(path);
        string temp = Path.Combine(directory, $".nativecoop-{Guid.NewGuid():N}.tmp");
        using (var f = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
        {
            f.Write(data);
            f.Flush(true);
        }
        try
        {
            for(int attempt=0;;attempt++)
            {
                try { File.Move(temp,path,true); break; }
                // Unreal briefly opens this mailbox without FILE_SHARE_DELETE.
                // Retry only the same atomic rename on a Windows sharing conflict.
                // MoveFileEx on a destination held without delete sharing can
                // also report ERROR_ACCESS_DENIED. Never change its attributes.
                catch(Exception e) when(name=="campaign.txt" && OperatingSystem.IsWindows() && attempt<10 &&
                    (e is IOException && (e.HResult & 0xffff) is 32 or 33 ||
                     e is UnauthorizedAccessException && (e.HResult & 0xffff)==5 && File.Exists(path)))
                {
                    Thread.Sleep(10);
                }
            }
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }

    internal static void Install(string privateDirectory, Checkpoint snapshot)
    {
        snapshot.Validate();
        Publish(privateDirectory, Checkpoint.FileName(snapshot.Slot), snapshot.Save);
        Publish(privateDirectory, Index, snapshot.Index);
        var verified = Read(privateDirectory, snapshot.Slot);
        if (!snapshot.Save.AsSpan().SequenceEqual(verified.Save) || !snapshot.Index.AsSpan().SequenceEqual(verified.Index))
            throw new IOException("Checkpoint changed during installation.");
    }
}
