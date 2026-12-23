using System.Buffers.Binary;
using System.Net.Security;
using System.Text;

namespace NativeCoop;

// Host side of one authenticated room connection. The sender is assigned
// at admission. A receipt can carry an event and phase, never a PC id.
// One reader per stream, with the coordinator selecting the frame type.
internal sealed class RoomChannel
{
    const int Header=39;
    static readonly UTF8Encoding Utf8=new(false,true);
    readonly int pc;
    readonly SslStream stream;

    public RoomChannel(int pc,SslStream stream)
    {
        if (pc is <1 or >5 || !stream.IsServer || !stream.IsAuthenticated || !stream.IsEncrypted)
            throw new ArgumentException("Expected an authenticated guest channel");
        this.pc=pc;
        this.stream=stream;
    }

    const byte Release=0x80, Retire=0x81;
    internal static Task Write(SslStream stream,RoomDecision id,RoomPhase phase,CancellationToken ct,bool release=false,bool retire=false)
    {
        int size=Utf8.GetByteCount(id.Key);
        if (size is 0 or >1024 || !Enum.IsDefined(phase)) throw new InvalidDataException("Invalid room event");
        var frame=new byte[Header+size];
        id.Session.TryWriteBytes(frame);
        BinaryPrimitives.WriteInt32LittleEndian(frame.AsSpan(16),id.Load);
        BinaryPrimitives.WriteInt64LittleEndian(frame.AsSpan(20),id.Revision);
        BinaryPrimitives.WriteInt64LittleEndian(frame.AsSpan(28),id.Serial);
        if (release && retire || (release || retire) && phase!=RoomPhase.Verified) throw new InvalidDataException("Premature room release");
        frame[36]=release ? Release : retire ? Retire : (byte)phase;
        BinaryPrimitives.WriteUInt16LittleEndian(frame.AsSpan(37),(ushort)size);
        Utf8.GetBytes(id.Key,frame.AsSpan(Header));
        return stream.WriteAsync(frame,ct).AsTask();
    }

    internal static async Task<(RoomDecision Id,RoomPhase Phase)> Read(SslStream stream,CancellationToken ct,bool release=false,bool retire=false)
    {
        byte[] frame=new byte[Header];
        await stream.ReadExactlyAsync(frame,ct);
        int size=BinaryPrimitives.ReadUInt16LittleEndian(frame.AsSpan(37));
        if (release!=(frame[36]==Release) || retire!=(frame[36]==Retire)) throw new InvalidDataException("Missing or premature room release");
        var phase=release || retire ? RoomPhase.Verified : (RoomPhase)frame[36];
        if (size is 0 or >1024 || !Enum.IsDefined(phase)) throw new InvalidDataException("Invalid room event");
        var body=new byte[size];
        await stream.ReadExactlyAsync(body,ct);
        var id=new RoomDecision(new Guid(frame.AsSpan(0,16)),
            BinaryPrimitives.ReadInt32LittleEndian(frame.AsSpan(16)),
            BinaryPrimitives.ReadInt64LittleEndian(frame.AsSpan(20)),
            BinaryPrimitives.ReadInt64LittleEndian(frame.AsSpan(28)),Utf8.GetString(body));
        if (id.Session==Guid.Empty || id.Load<=0 || id.Serial<=0 || id.Revision<0)
            throw new InvalidDataException("Invalid room identity");
        return (id,phase);
    }

    public Task Send(RoomDecision id,RoomPhase phase,CancellationToken ct) => Write(stream,id,phase,ct);

    public static async Task Grade(SslStream stream,AttackResponse answer,CancellationToken ct)
    {
        var body=new byte[6];
        body[0]=checked((byte)answer.Pad.Port);
        body[1]=(byte)answer.Grade;
        BinaryPrimitives.WriteInt32LittleEndian(body.AsSpan(2),answer.LocalMs);
        await Write(stream,answer.Opening,RoomPhase.Verified,ct);
        await stream.WriteAsync(body,ct);
    }

    public async Task<bool> ReceiveGrade(AttackPrompt prompt,CancellationToken ct)
    {
        var (id,phase)=await Read(stream,ct);
        var body=new byte[6];
        await stream.ReadExactlyAsync(body,ct);
        return phase==RoomPhase.Verified && prompt.Submit(pc,new AttackResponse(id,new ControllerId(pc,body[0]),
            BinaryPrimitives.ReadInt32LittleEndian(body.AsSpan(2)),(AttackGrade)body[1]));
    }

    public static async Task Answer(SslStream stream,BeatResponse answer,CancellationToken ct)
    {
        var body=new byte[7];
        body[0]=checked((byte)answer.Pad.Port);
        body[1]=(byte)answer.Role;
        body[2]=(byte)answer.Input;
        BinaryPrimitives.WriteInt32LittleEndian(body.AsSpan(3),answer.LocalMs);
        await Write(stream,answer.Opening,RoomPhase.Verified,ct);
        await stream.WriteAsync(body,ct);
    }

    public async Task<bool> ReceiveAnswer(DefenseBeat beat,CancellationToken ct)
    {
        var (id,phase)=await Read(stream,ct);
        var body=new byte[7];
        await stream.ReadExactlyAsync(body,ct);
        return phase==RoomPhase.Verified && beat.Submit(pc,new BeatResponse(id,new ControllerId(pc,body[0]),
            (ControlRole)body[1],BinaryPrimitives.ReadInt32LittleEndian(body.AsSpan(3)),(DefenseInput)body[2]));
    }

    // Serialize acceptance on the host's room loop. A missing connection
    // never reduces the required set, even on a timeout during release.
    public async Task<bool> Receive(RoomAgreement decisions,CancellationToken ct)
    {
        try
        {
            var (id,phase)=await Read(stream,ct);
            return decisions.Accept(pc,id,phase);
        }
        catch { decisions.Stop(); throw; }
    }
}
