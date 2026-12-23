namespace NativeCoop;

// Optional checks for the physical trial. None of this data travels to the
// peer or authorizes controls. Preserve only a local pass/fail and a code
// covering the common observations that each launcher can compare.
internal sealed class TrialAudit
{
    readonly string game, normal, view;
    readonly Stamp[] installed, saves;
    readonly record struct Stamp(string Relative, long Length, long Written);
    CampaignReport? recording;
    RoomPlan? plan;
    bool repeated;

    // File names, sizes and timestamps only. Never follow directory links or
    // open normal save contents. An inaccessible tree is not an empty one.
    static Stamp[] Snapshot(string path, bool optional)
    {
        var entries = new List<Stamp>();
        try { CampaignFiles.Ordinary(path); }
        catch (Exception ex) when (optional && ex is FileNotFoundException or DirectoryNotFoundException)
        {
            // Even a missing final component must not be under a linked parent.
            var ancestor = Directory.GetParent(path);
            while (ancestor != null)
            {
                try { CampaignFiles.Ordinary(ancestor.FullName); break; }
                catch (Exception e) when (e is FileNotFoundException or DirectoryNotFoundException)
                { ancestor = ancestor.Parent; }
            }
            if (ancestor == null) throw;
            return [];
        }
        void Visit(DirectoryInfo directory)
        {
            entries.Add(new(Path.GetRelativePath(path,directory.FullName), -1, 0));
            foreach (var item in directory.EnumerateFileSystemInfos())
            {
                if ((item.Attributes & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidDataException("Cannot verify a linked installation or save tree.");
                if (item is DirectoryInfo child) Visit(child);
                else entries.Add(new(Path.GetRelativePath(path,item.FullName), ((FileInfo)item).Length,
                    item.LastWriteTimeUtc.Ticks));
            }
        }
        Visit(new DirectoryInfo(path));
        return entries.OrderBy(e=>e.Relative,StringComparer.Ordinal).ToArray();
    }

    internal TrialAudit(string game, string normal, string view)
    {
        this.game=game;
        this.normal=normal;
        this.view=view;
        installed=Snapshot(game,false);
        saves=Snapshot(normal,true);
    }

    internal void CheckRestored()
    {
        var sandfall=CampaignFiles.Ordinary(Path.Combine(view,"Sandfall"));
        if (Directory.EnumerateFileSystemEntries(sandfall,"Content").Any())
            throw new InvalidDataException("Private Content still attached.");
        if (!installed.SequenceEqual(Snapshot(game,false)))
            throw new InvalidDataException("Installed file metadata changed. Check Steam before trying again.");
        if (!saves.SequenceEqual(Snapshot(normal,true)))
            throw new InvalidDataException("Normal save metadata changed. Check the original slots.");
    }

    internal static RoomPlan DefaultPlan(PadLayout layout) =>
        new(2,layout,owners:"AAAAA"+(char)('A'+layout.Host)+"A"); // Party on host, Verso on guest.

    internal void Enrolled(RoomPlan room, CampaignReport report, IPlayer player)
    {
        if (recording!=null) repeated=true;
        plan=room;
        recording=report;
        if (player is WindowsGame gamepad) gamepad.TrialInputs=Inputs;
    }

    internal TrialInputs Inputs { get; } = new();

    // The original report has been flushed by Lobby.DisposeAsync. A partial
    // session, interrupted cleanup or a stale report never produces a code.
    internal string Result(string userDir, bool host, bool cleanExit)
    {
        CheckRestored();
        Console.WriteLine("Private link detached. Installed file and normal save metadata unchanged.");
        if (!cleanExit) throw new InvalidDataException("Game did not exit normally.");
        if (recording==null || repeated || plan is not {Count:2})
            throw new InvalidDataException("Need one two-PC campaign room.");
        if (!Inputs.Played) throw new InvalidDataException("No fresh local XInput button press during the battle.");
        string path=Path.Combine(userDir,"trial.txt");
        return TrialCheck.LocalResult(path,host,plan,recording.Text());
    }
}

// Observe only the local slots returned by ControllerSet while focused.
// Require a release first. Retain neither the actual buttons nor timestamps.
internal sealed class TrialInputs
{
    int released;
    internal bool Played { get; private set; }
    internal void Observe(bool battle, Pads pads, int count)
    {
        if (Played) return;
        if (!battle) { released=0; return; }
        for (int i=0;i<count;i++)
        {
            var pad=pads[i];
            if (pad.Buttons==0 && pad.LT<30 && pad.RT<30) released |= 1<<i;
            else if ((released & (1<<i))!=0) Played=true;
        }
    }
}
