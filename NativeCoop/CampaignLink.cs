using System.Buffers.Binary;

namespace NativeCoop;

// All file and engine interaction is local. A peer can only supply a bounded
// checkpoint and a monotonically increasing load number, never a command.
internal interface ICampaignGame
{
    bool Host { get; }
    bool Requested { get; }
    Task<Checkpoint> Capture(CancellationToken ct);
    void Begin(int epoch, Checkpoint? received);
    bool Loaded(int epoch);
}

internal interface ICampaignEndpoint : ICampaignGame
{
    bool Isolated { get; }
    void Connected();
}

// Only negotiated campaign sessions have this prefix before each normal frame.
// Each side sends its last *completed* load. Payloads are split to keep sending
// controller status and heartbeats during a long transfer.
// Session owns one connection. A guest has one incoming checkpoint
// stream. The host advances the shared campaign once per session tick.
internal interface ICampaignTransfer
{
    bool Ready { get; }
    (int Load,string Digest) Receipt { get; }
    bool Sending { get; }
    string Status { get; }
    void Advance(long now,CancellationToken ct);
    Task Read(Stream stream,CancellationToken ct);
    Task Write(Stream stream,CancellationToken ct);
}

internal sealed class CampaignLink(ICampaignGame game) : ICampaignTransfer
{
    internal const int Chunk = 32768;
    const int Header = 14;
    readonly byte[] header = new byte[Header];
    byte[]? outgoing, incoming;
    int sent, received, slot = -1;
    Task<Checkpoint>? capture;
    int epoch, completed, acknowledged;
    bool launched;
    long started;
    public bool Ready => epoch != 0 && completed == epoch && acknowledged == epoch;
    public (int Load,string Digest) Receipt { get; private set; }
    internal bool PeerLoaded(int load) => load!=0 && load==epoch && acknowledged==load;
    internal int Epoch => epoch;
    public string Status => Ready ? "" : epoch == 0 ? (game.Host ? "Preparing host checkpoint" : "Waiting for host checkpoint") :
        capture != null ? "Reading host checkpoint" : outgoing != null ? "Sending checkpoint" :
        !launched ? "Receiving checkpoint" : completed != epoch ? "Loading checkpoint" : "Waiting for peer to load";

    // Called by the send loop. The receive loop only queues validated blocks.
    readonly System.Threading.Channels.Channel<Block> inbox =
        System.Threading.Channels.Channel.CreateBounded<Block>(new System.Threading.Channels.BoundedChannelOptions(4)
            { SingleReader = true, SingleWriter = true });

    internal readonly record struct Block(int Epoch, int Completed, int Size, byte[] Bytes);

    public async Task Read(Stream stream, CancellationToken ct)
    {
        var h = new byte[Header];
        await stream.ReadExactlyAsync(h, ct);
        int id = BinaryPrimitives.ReadInt32LittleEndian(h), done = BinaryPrimitives.ReadInt32LittleEndian(h.AsSpan(4));
        int size = BinaryPrimitives.ReadInt32LittleEndian(h.AsSpan(8));
        int length = BinaryPrimitives.ReadUInt16LittleEndian(h.AsSpan(12));
        if (id < 0 || done < 0 || done > id || size is < 0 or > Checkpoint.MaxSize ||
            length > Chunk || length > size || (length == 0) != (size == 0) || (size != 0 && (game.Host || id == 0)))
            throw new InvalidDataException("Unexpected campaign block.");
        byte[] bytes = new byte[length];
        if (length != 0) await stream.ReadExactlyAsync(bytes, ct);
        await inbox.Writer.WriteAsync(new(id, done, size, bytes), ct);
    }

    // Formal/Coop/Admission.lean, canAdvance. A new header may also be the first
    // report of completion for the preceding load. Never skip local completion.
    internal static bool CanAdvance(int current, int localDone, int heard, int next, int peerDone) =>
        current < int.MaxValue && next == current + 1 && localDone == current &&
        heard <= peerDone && current <= peerDone && peerDone <= next;

    void Start(int id, int peerDone, long now)
    {
        if (!CanAdvance(epoch, completed, acknowledged, id, peerDone))
            throw new InvalidDataException("Checkpoint load out of order.");
        epoch = id;
        launched = false;
        started = now;
        sent = received = 0;
    }

    void CheckSlot(Checkpoint snapshot)
    {
        if (slot != -1 && snapshot.Slot != slot) throw new InvalidDataException("Campaign slot changed.");
        slot = snapshot.Slot;
    }

    void Accept(Block block, long now)
    {
        if (block.Epoch != epoch)
        {
            if (game.Host)
            {
                // One flight of guest status may still refer to the previous load.
                if (block.Epoch == epoch - 1 && block.Completed == acknowledged && acknowledged == epoch - 1) return;
                throw new InvalidDataException("Guest cannot request a checkpoint.");
            }
            Start(block.Epoch, block.Completed, now);
        }
        if (block.Completed < acknowledged || game.Host && epoch != 0 && block.Completed == epoch && (!launched || outgoing != null))
            throw new InvalidDataException("Invalid checkpoint acknowledgment.");
        acknowledged = block.Completed;
        if (block.Bytes.Length == 0) return;
        if (game.Host || launched) throw new InvalidDataException("Unexpected checkpoint data.");
        incoming ??= new byte[block.Size];
        if (block.Size != incoming.Length || block.Bytes.Length != Math.Min(Chunk, incoming.Length - received))
            throw new InvalidDataException("Inconsistent checkpoint length.");
        block.Bytes.CopyTo(incoming, received);
        received += block.Bytes.Length;
        if (received != incoming.Length) return;
        var snapshot = Checkpoint.Decode(incoming);
        Receipt=(epoch,Checkpoint.Receipt(incoming));
        incoming = null;
        CheckSlot(snapshot);
        game.Begin(epoch, snapshot);
        launched = true;
    }

    public void Advance(long now, CancellationToken ct)
    {
        while (inbox.Reader.TryRead(out var block)) Accept(block, now);
        if (game.Host && (epoch == 0 || Ready) && game.Requested)
        {
            if (epoch == int.MaxValue) throw new InvalidDataException("Checkpoint counter exhausted. Restart the campaign session.");
            Start(epoch + 1, acknowledged, now);
            capture = game.Capture(ct);
        }
        if (capture is { IsCompleted: true })
        {
            var snapshot = capture.GetAwaiter().GetResult();
            capture = null;
            CheckSlot(snapshot);
            outgoing = snapshot.Encode();
            Receipt=(epoch,Checkpoint.Receipt(outgoing));
            game.Begin(epoch, null);
            launched = true;
        }
        if (launched && completed != epoch && game.Loaded(epoch)) completed = epoch;
        if (epoch != 0 && !Ready && now - started > 120000)
            throw new TimeoutException("Timed out loading the host checkpoint.");
    }

    public async Task Write(Stream stream, CancellationToken ct)
    {
        var size = outgoing?.Length ?? 0;
        int length = outgoing == null ? 0 : Math.Min(Chunk, size - sent);
        BinaryPrimitives.WriteInt32LittleEndian(header, epoch);
        BinaryPrimitives.WriteInt32LittleEndian(header.AsSpan(4), completed);
        BinaryPrimitives.WriteInt32LittleEndian(header.AsSpan(8), size);
        BinaryPrimitives.WriteUInt16LittleEndian(header.AsSpan(12), (ushort)length);
        await stream.WriteAsync(header, ct);
        if (outgoing == null) return;
        await stream.WriteAsync(outgoing.AsMemory(sent, length), ct);
        sent += length;
        if (sent == size) outgoing = null;
    }

    public bool Sending => outgoing != null;
}
