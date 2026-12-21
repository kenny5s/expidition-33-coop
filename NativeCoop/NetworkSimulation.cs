using System.Diagnostics;
using System.Globalization;
using System.Threading.Channels;

namespace NativeCoop;

// Set on the joining side only. Both directions are simulated before TLS.
internal sealed class NetworkSimulation(int down, int up, int jitter, int seed)
{
    public int Down { get; } = down;
    public int Up { get; } = up;
    public int Jitter { get; } = jitter;
    public int Seed { get; } = seed;
    public int MinimumRtt => Down + Up - 2 * Jitter;
    public override string ToString() =>
        $"Added host to guest {Down} ms, guest to host {Up} ms, jitter +/-{Jitter} ms each way, seed {Seed}";

    public static NetworkSimulation? Parse(string[] options)
    {
        if (options.Length == 0) return null;
        const string help = "Use --latency RTT or --latency DOWN/UP in ms (0-1000 per direction), " +
            "optionally followed by --jitter MS and --seed N. Jitter may not exceed either delay.";
        static int Number(string value) =>
            int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out var n)
                ? n : throw new ArgumentException(help);
        if (options is not ["--latency", var pair, ..] || options.Length % 2 != 0)
            throw new ArgumentException(help);
        var times = pair.Split('/');
        var down = Number(times[0]);
        int up;
        if (times.Length == 1) { up = down - down / 2; down /= 2; }
        else if (times.Length == 2) up = Number(times[1]);
        else throw new ArgumentException(help);
        int? jitter = null, seed = null;
        for (int i = 2; i < options.Length; i += 2)
        {
            int value = Number(options[i + 1]);
            switch (options[i])
            {
                case "--jitter" when jitter == null: jitter = value; break;
                case "--seed" when seed == null: seed = value; break;
                default: throw new ArgumentException(help);
            }
        }
        if (down > 1000 || up > 1000 || jitter > Math.Min(down, up)) throw new ArgumentException(help);
        return down + up == 0 ? null : new(down, up, jitter ?? 0, seed ?? 33);
    }

    // The paired test can interrupt a known active turn. Chunks already in
    // flight finish normally. Later chunks line up behind the interruption.
    long resumeAt;
    internal static long Now => (long)Stopwatch.GetElapsedTime(0).TotalMilliseconds;
    internal void Pause(int ms) => Volatile.Write(ref resumeAt, Now + ms);
    internal long Delivery(long due) => Math.Max(Volatile.Read(ref resumeAt), due);

    internal sealed class Schedule(int delay, int jitter, int seed)
    {
        readonly Random random = new(seed);
        long lastDue;
        // Compute at enqueue time. A delayed chunk holds later bytes behind it
        // in TCP order, but independent flights do not each pay a new delay.
        public long Due(long now) =>
            lastDue = Math.Max(lastDue, now + delay + random.Next(-jitter, jitter + 1));
    }
}

// Duplex transport for the optional guest test mode. The queues carry opaque
// TLS bytes. No listener, packet rewriting or machine-wide traffic control.
internal sealed class LatencyStream : Stream
{
    const int ChunkSize = 16384;
    readonly record struct Chunk(long Due, ReadOnlyMemory<byte> Bytes);
    static Channel<Chunk> Queue() => Channel.CreateBounded<Chunk>(new BoundedChannelOptions(128)
    {
        SingleReader = true, FullMode = BoundedChannelFullMode.Wait
    });
    readonly Channel<Chunk> incoming = Queue(), outgoing = Queue();
    readonly Stream wire;
    readonly NetworkSimulation profile;
    readonly NetworkSimulation.Schedule down, up;
    readonly CancellationTokenSource stop = new();
    readonly Task reader, writer;
    Chunk current;
    int disposed;

    public LatencyStream(Stream wire, NetworkSimulation simulation)
    {
        this.wire = wire;
        profile = simulation;
        down = new(simulation.Down, simulation.Jitter, simulation.Seed);
        up = new(simulation.Up, simulation.Jitter, simulation.Seed ^ 0x33A593);
        reader = Receive(stop.Token);
        writer = Send(stop.Token);
    }

    static async ValueTask Wait(long due, CancellationToken token)
    {
        long remaining;
        while ((remaining = due - NetworkSimulation.Now) > 0)
            await Task.Delay((int)remaining, token);
    }

    async Task Receive(CancellationToken token)
    {
        try
        {
            var buffer = new byte[ChunkSize];
            int count;
            while ((count = await wire.ReadAsync(buffer, token)) > 0)
            {
                long due = profile.Delivery(down.Due(NetworkSimulation.Now));
                await incoming.Writer.WriteAsync(new(due, buffer[..count]), token);
            }
            incoming.Writer.TryComplete();
        }
        catch (Exception e) { Abort(e); }
    }

    async Task Send(CancellationToken token)
    {
        try
        {
            await foreach (var chunk in outgoing.Reader.ReadAllAsync(token))
            {
                await Wait(chunk.Due, token);
                await wire.WriteAsync(chunk.Bytes, token);
            }
        }
        catch (Exception e) { Abort(e); }
    }

    void Abort(Exception error)
    {
        var failure = new IOException("Simulated connection closed.", error);
        incoming.Writer.TryComplete(failure);
        outgoing.Writer.TryComplete(failure);
        stop.Cancel();
    }

    public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken token = default)
    {
        token.ThrowIfCancellationRequested();
        if (buffer.IsEmpty) return 0;
        if (current.Bytes.IsEmpty)
        {
            if (!await incoming.Reader.WaitToReadAsync(token)) return 0;
            current = await incoming.Reader.ReadAsync(token);
        }
        // Retain the queued bytes even if this particular read gets canceled.
        await Wait(current.Due, token);
        int count = Math.Min(current.Bytes.Length, buffer.Length);
        current.Bytes[..count].CopyTo(buffer);
        current = current with { Bytes = current.Bytes[count..] };
        return count;
    }

    public override async ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken token = default)
    {
        try
        {
            while (!buffer.IsEmpty)
            {
                token.ThrowIfCancellationRequested();
                int count = Math.Min(ChunkSize, buffer.Length);
                long due = profile.Delivery(up.Due(NetworkSimulation.Now));
                await outgoing.Writer.WriteAsync(new(due, buffer[..count].ToArray()), token);
                buffer = buffer[count..];
            }
        }
        catch (ChannelClosedException e) { throw new IOException("Simulated connection closed.", e); }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing && Interlocked.Exchange(ref disposed, 1) == 0)
        {
            Abort(new ObjectDisposedException(nameof(LatencyStream)));
            wire.Dispose();
            _ = Task.WhenAll(reader, writer).ContinueWith(_ => stop.Dispose(), TaskScheduler.Default);
        }
        base.Dispose(disposing);
    }

    public override int Read(byte[] buffer, int offset, int count) =>
        ReadAsync(buffer.AsMemory(offset, count)).AsTask().GetAwaiter().GetResult();
    public override void Write(byte[] buffer, int offset, int count) =>
        WriteAsync(buffer.AsMemory(offset, count)).AsTask().GetAwaiter().GetResult();
    public override void Flush() { }
    public override bool CanRead => wire.CanRead;
    public override bool CanWrite => wire.CanWrite;
    public override bool CanSeek => false;
    public override long Length => throw new NotSupportedException();
    public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
    public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
    public override void SetLength(long value) => throw new NotSupportedException();
}
