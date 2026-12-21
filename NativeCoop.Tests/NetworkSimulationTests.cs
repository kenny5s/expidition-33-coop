using System.Net;
using System.Net.Sockets;
using NativeCoop;

internal static class NetworkSimulationTests
{
    public static async Task Run(Action<bool,string> check, Action<Action,string> bad)
    {
        check(NetworkSimulation.Parse([]) == null && NetworkSimulation.Parse(["--latency","0"]) == null,
            "direct connection by default and at zero added latency");
        check(NetworkSimulation.Parse(["--latency","121"]) is { Down:60, Up:61, MinimumRtt:121 },
            "round trip budget split once including odd milliseconds");
        check(NetworkSimulation.Parse(["--latency","40/80","--jitter","15","--seed","42"])
            is { Down:40, Up:80, Jitter:15, MinimumRtt:90, Seed:42 }, "asymmetric link settings");
        foreach (var invalid in new[] { "--latency", "--latency 0/-1", "--latency 20/30/40", "--latency 2001",
            "--latency 20 --jitter 11", "--latency 50 --seed 1 --seed 2", "--latency 10 --delay 0", "--jitter 30" })
            bad(() => NetworkSimulation.Parse(invalid.Split(' ')), $"reject {invalid}");

        var steady = new NetworkSimulation.Schedule(120,0,1);
        check(steady.Due(0) == 120 && steady.Due(8) == 128 && steady.Due(9) == 129,
            "multiple writes in flight do not pay the delay serially");
        var a = new NetworkSimulation.Schedule(60,20,42);
        var b = new NetworkSimulation.Schedule(60,20,42);
        var times = Enumerable.Range(0,500).Select(t => a.Due(t)).ToArray();
        check(times.SequenceEqual(Enumerable.Range(0,500).Select(t => b.Due(t))) &&
            !times.Where((t,i) => t-i is < 40 or > 80).Any(), "bounded repeatable jitter for the same arrivals");
        check(times.SequenceEqual(times.Order()) && times.Distinct().Count() < times.Length,
            "delayed chunks can bunch up without reordering");

        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var token = deadline.Token;
        using var listener = new TcpListener(IPAddress.Loopback,0);
        listener.Start();
        using var client = new TcpClient { NoDelay = true };
        await client.ConnectAsync((IPEndPoint)listener.LocalEndpoint, token);
        using var peer = await listener.AcceptTcpClientAsync(token);
        peer.NoDelay = true;
        var profile = new NetworkSimulation(50,35,10,42);
        using var wire = new LatencyStream(client.GetStream(),profile);
        var other = peer.GetStream();
        var before = NetworkSimulation.Now;
        var small = new byte[] { 42, 17, 6 };
        await wire.WriteAsync(small,token);
        small.AsSpan().Clear();
        await other.ReadExactlyAsync(small,token);
        check(small is [42,17,6] && NetworkSimulation.Now-before >= 25,
            "scheduled writes own their data and wait at least the uplink floor");

        before = NetworkSimulation.Now;
        await other.WriteAsync(small,token);
        using (var canceled = new CancellationTokenSource())
        {
            var pending = wire.ReadAsync(small,canceled.Token);
            canceled.Cancel();
            try { await pending; throw new Exception("Delivered a chunk before cancellation"); }
            catch (OperationCanceledException) when (canceled.IsCancellationRequested) { }
        }
        small.AsSpan().Clear();
        await wire.ReadExactlyAsync(small.AsMemory(0,1),token);
        await wire.ReadExactlyAsync(small.AsMemory(1),token);
        check(small is [42,17,6] && NetworkSimulation.Now-before >= 40,
            "canceled and partial reads preserve queued bytes and the downlink floor");

        // Exceed the queue in both directions, as with a large checkpoint.
        byte[] upload=new byte[3_000_003], download=new byte[3_000_007];
        var random = new Random(33);
        random.NextBytes(upload);
        random.NextBytes(download);
        byte[] atHost = new byte[upload.Length], atGuest = new byte[download.Length];
        await Task.WhenAll(wire.WriteAsync(upload,token).AsTask(), other.WriteAsync(download,token).AsTask(),
            other.ReadExactlyAsync(atHost,token).AsTask(), wire.ReadExactlyAsync(atGuest,token).AsTask());
        check(atHost.SequenceEqual(upload) && atGuest.SequenceEqual(download),
            "simultaneous transfers beyond both queue limits preserve every byte in order");
        peer.Client.Shutdown(SocketShutdown.Send);
        check(await wire.ReadAsync(small,token) == 0, "network simulation propagates EOF after the last byte");
    }
}
