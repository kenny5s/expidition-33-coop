using System.Security.Cryptography;
using System.Text;

namespace NativeCoop;

// A completed archive is a slot AND its matching index from the same
// double-read snapshot. No game runs in an archive directory. The seal is
// written last and checked before a new mode can launch.
internal static class CampaignArchive
{
    const string Seal = "snapshot.txt";
    internal const string Marker = "mode.txt";

    internal static string ModeOf(string run, string account, int slot)
    {
        string file=Path.Combine(run,Marker);
        // Original releases only ever created multiplayer host profiles.
        if (!File.Exists(file)) return "multi";
        var fields=File.ReadAllText(CampaignFiles.Ordinary(file)).Split(' ');
        if (fields.Length!=3 || fields[0] is not ("multi" or "solo") ||
            fields[1]!=account || fields[2]!=slot.ToString())
            throw new InvalidDataException("Campaign mode, profile or slot mismatch.");
        return fields[0];
    }

    static string Receipt(string mode,string account,Checkpoint image) =>
        $"{mode} {account} {image.Slot} {Convert.ToHexString(SHA256.HashData(image.Encode()))}";

    internal static Checkpoint Verify(string directory,string mode,string account,int slot)
    {
        var image=CampaignFiles.Read(directory,slot);
        var seal=CampaignFiles.Ordinary(Path.Combine(directory,Seal));
        if (File.ReadAllText(seal)!=Receipt(mode,account,image))
            throw new InvalidDataException("Campaign backup slot and save index do not match the verified pair.");
        return image;
    }

    internal static string Preserve(string root,string mode,string account,Checkpoint image)
    {
        image.Validate();
        if (mode is not ("multi" or "solo") || account.Length!=17 || !account.All(char.IsAsciiDigit))
            throw new InvalidDataException("Invalid campaign backup identity.");
        var parent=Directory.CreateDirectory(Path.Combine(CampaignFiles.Ordinary(root),"Backups"));
        CampaignFiles.Ordinary(parent.FullName);
        string path=Path.Combine(parent.FullName,$"{mode}-{Guid.NewGuid():N}");
        if (Directory.Exists(path)) throw new IOException("Backup already exists.");
        Directory.CreateDirectory(path);
        CampaignFiles.Install(path,image);
        CampaignFiles.Publish(path,Seal,Encoding.ASCII.GetBytes(Receipt(mode,account,image)));
        Verify(path,mode,account,image.Slot);
        return path;
    }
}
