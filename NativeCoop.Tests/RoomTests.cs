using System.Net;
using System.Net.Security;
using NativeCoop;

internal static class RoomTests
{
    sealed class Game(bool host) : ICampaignEndpoint
    {
        public bool Host { get; } = host;
        public bool Isolated { get; set; } = true;
        public bool Requested { get; set; }
        public int ConnectedCount { get; private set; }
        public void Connected()
        {
            if (++ConnectedCount!=1) throw new InvalidOperationException("Repeated connection");
            Requested=Host;
        }
        internal int Captures, Begun, Completed;
        internal Checkpoint? Image;
        internal TaskCompletionSource<Checkpoint> Source=new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task<Checkpoint> Capture(CancellationToken ct)
        {
            if (!Host || !Requested) throw new InvalidDataException("Unauthorized room capture");
            Requested=false;
            Captures++;
            return Source.Task;
        }
        public void Begin(int epoch,Checkpoint? received)
        {
            if (epoch!=Begun+1 || Host!=(received==null)) throw new InvalidDataException("Duplicate room load");
            Begun=epoch;
            Image=received;
        }
        public bool Loaded(int epoch) => Completed==epoch;
    }

    // A new session must download again after an interrupted transfer.
    // Use fresh authenticated streams, IDs and private guest endpoints
    // each time. The same host snapshot models its preserved checkpoint.
    static async Task Recovery(Action<bool,string> check)
    {
        var random=new Random(313);
        var image=new Checkpoint(0,new byte[CampaignLink.Chunk*6+3],new byte[8191]);
        random.NextBytes(image.Save);
        random.NextBytes(image.Index);
        var build=RoomAdmission.Build(CampaignGame.BuildId(new byte[32]));
        foreach(string scenario in new[]{"partial","conflict","restore"})
        {
            using var timer=new CancellationTokenSource(TimeSpan.FromSeconds(15));
            var ct=timer.Token;
            using var server=new Server(new IPEndPoint(IPAddress.Loopback,0));
            var host=new Dictionary<int,SslStream>();
            var guests=new Dictionary<int,SslStream>();
            try
            {
                foreach(int i in new[]{1,2})
                {
                    var accept=server.Accept(build,ct);
                    guests[i]=await Server.Join(server.Invite,build,ct);
                    host[i]=await accept;
                    if (!(await Task.WhenAll(RoomAdmission.Accept(host[i],null,ct),
                        RoomAdmission.Join(guests[i],null,ct))).All(x=>x))
                        throw new InvalidDataException("Room refused recovery");
                }
                var enroll=await Task.WhenAll(RoomEnrollment.Host(host,"Recover",3,["A"],ct),
                    RoomEnrollment.Join(guests[1],["B"],ct),RoomEnrollment.Join(guests[2],["C"],ct));
                var games=new[]{new Game(true),new Game(false),new Game(false)};
                var links=enroll.Select((e,i)=>e.Start(games[i],true,[ControlRole.Verso])).ToArray();
                games[0].Source.SetResult(image);
                Task Pump()=>Task.WhenAll(links.Select(l=>l.Exchange(Environment.TickCount64,ct)));
                await Pump();
                await Pump();
                if (scenario=="partial")
                {
                    check(games[0].Captures==1 && games.Skip(1).All(g=>g.Begun==0) &&
                        links.All(l=>!l.Ready),"a partial checkpoint cannot open a guest world");
                    await guests[2].DisposeAsync();
                    bool aborted=false;
                    try { await Pump(); }
                    catch(Exception e) when (e is IOException or ObjectDisposedException or InvalidOperationException)
                        { aborted=true; }
                    check(aborted && links[0].Room!.Stopped && links.All(l=>!l.Ready) &&
                        games.Skip(1).All(g=>g.Image==null),"one dropped stream stops the room before partial install");
                    continue;
                }
                for(int i=0;i<24 && !links.All(l=>l.Ready);i++)
                {
                    foreach(var game in games) game.Completed=game.Begun;
                    await Pump();
                }
                check(links.All(l=>l.Ready) && games.All(g=>g.ConnectedCount==1 && g.Begun==1) &&
                    games[0].Captures==1 && games.Skip(1).All(g=>g.Image!.Encode().SequenceEqual(image.Encode())),
                    "fresh admission downloads both files from one preserved snapshot to every guest");
                if (scenario=="restore") continue;
                int applied=0;
                Task<RoomDecision> Decide(RoomConnection link,int i)
                {
                    string damage=i==2 ? "011" : "010";
                    var state=State.Parse($"Forest@1 V 30 verdict.1 !1:3:{damage}:1|1:p:30:verdict.Forest@1.1.3.1");
                    var adapter=new RoomScript(()=>state,command=>{ if(command!=null) Interlocked.Increment(ref applied); });
                    return link.DecideScript(adapter,ct);
                }
                var decisions=links.Select(Decide).ToArray();
                try { await Task.WhenAll(decisions); }
                catch(Exception e) when(e is IOException or InvalidDataException or ObjectDisposedException) {}
                check(decisions.All(d=>d.IsFaulted) && links.All(l=>!l.Ready) && applied==0 &&
                    links[0].Room!.Stopped,"one contradictory guest with the same victory key prevents every native commit");
            }
            finally
            {
                foreach(var channel in host.Values.Concat(guests.Values)) await channel.DisposeAsync();
            }
        }
    }

    internal static async Task Run(Action<bool,string> check)
    {
        await Recovery(check);
        foreach (int size in new[]{2,3,6})
        {
            using var timer=new CancellationTokenSource(TimeSpan.FromSeconds(25));
            var ct=timer.Token;
            using var server=new Server(new IPEndPoint(IPAddress.Loopback,0));
            var games=Enumerable.Range(0,size).Select(p=>new Game(p==0)).ToArray();
            var clients=Enumerable.Range(1,size-1).ToArray();
            var links=new Dictionary<int,RoomConnection>();
            var host=new Dictionary<int,SslStream>();
            var guest=new Dictionary<int,SslStream>();
            var pair=CampaignGame.BuildId(new byte[32]);
            var build=RoomAdmission.Build(pair);
            string? password=size==2 ? null : "lumière";
            check(!build.SequenceEqual(pair),"multi-PC rooms use a separate protocol from pair campaigns");
            try
            {
                if (password!=null)
                {
                    var accepted=server.Accept(build,ct);
                    await using var wrong=await Server.Join(server.Invite,build,ct);
                    await using var pending=await accepted;
                    var result=await Task.WhenAll(RoomAdmission.Accept(pending,password,ct),
                        RoomAdmission.Join(wrong,"invalid",ct));
                    check(!result.Any(ok=>ok) && host.Count==0 && games[0].Captures==0,
                        "bad password gets no membership or save");
                }
                foreach (int i in clients)
                {
                    var accepted=server.Accept(build,ct);
                    guest[i]=await Server.Join(server.Invite,build,ct);
                    host[i]=await accepted;
                    var admit=await Task.WhenAll(RoomAdmission.Accept(host[i],password,ct),
                        RoomAdmission.Join(guest[i],password,ct));
                    if (!admit.All(ok=>ok)) throw new InvalidDataException("Connection refused");
                }
                // Exercise the isolated admission codec over the test
                // streams before handing them to the room coordinator.
                async Task<bool> Refused(int pc,bool otherRoster)
                {
                    try
                    {
                        await CampaignAdmission.Confirm(games[pc],pc==0 ? host.Values : [guest[pc]],
                            otherRoster && pc==size-1 ? "changed" : "expected",ct);
                        return false;
                    }
                    catch (InvalidDataException) { return true; }
                }
                foreach(bool changed in new[]{false,true})
                {
                    games[^1].Isolated=changed;
                    var refusal=await Task.WhenAll(Enumerable.Range(0,size).Select(pc=>Refused(pc,changed)));
                    check(refusal.All(x=>x) && games.All(g=>g.ConnectedCount==0 && g.Captures==0),
                        $"{size} endpoints reject one guest's {(changed ? "different roster" : "missing private profile")} before capture");
                }
                var enrollment=RoomEnrollment.Host(host,"Test",size+1,["Alex"],ct);
                var joins=clients.SkipLast(1).ToDictionary(pc=>pc,Join);
                Task<RoomEnrollment> Join(int pc) => RoomEnrollment.Join(guest[pc],
                    pc==1 ? ["Alex","Alex"] : [$"Player {pc+1}"],ct);
                check(!enrollment.IsCompleted && joins.Values.All(t=>!t.IsCompleted) &&
                    games[0].Captures==0,"one silent guest prevents admission and automatic sharing");
                joins.Add(size-1,Join(size-1));
                var enrolled=await enrollment;
                ControlRole[] unlocked=[ControlRole.Verso,ControlRole.Lune];
                var endpoint=enrolled.Start(games[0],true,unlocked);
                var roster=endpoint.Roster;
                bool duplicateStart=false;
                try { enrolled.Start(games[0],true,unlocked); }
                catch (InvalidOperationException) { duplicateStart=true; }
                check(duplicateStart && games[0].ConnectedCount==0 && !games[0].Requested,
                    "consuming the enrollment once still waits for each private profile");
                foreach(int pc in clients)
                {
                    var member=await joins[pc];
                    links.Add(pc,member.Start(games[pc],true,unlocked));
                    var mirror=links[pc].Roster;
                    check(member.Pc==pc && member.Count==size && mirror.Revision==roster.Revision &&
                        roster.Clients.All(i=>member.Names(i).SequenceEqual(enrolled.Names(i))),
                        $"PC{pc+1} confirms every ordered controller in the {size}-PC room before sharing");
                }
                check(!roster.PressY(0,1) && roster.Playing && games.All(game=>game.ConnectedCount==0) &&
                    roster.SeatCount==size+1,$"{size} TLS peers, separate controller capacity");
                var room=endpoint.Room!;
                async Task Pump(int[] active)
                {
                    long now=Environment.TickCount64;
                    await Task.WhenAll(active.Select(i=>links[i].Exchange(now,ct)).Append(endpoint.Exchange(now,ct)));
                    if (links.Values.Any(link=>link.Ready!=endpoint.Ready))
                        throw new InvalidDataException("Endpoints switched away from checkpoint framing separately");
                }
                for(int load=1;load<=2;load++)
                {
                    if (load>1) games[0].Requested=true;
                    games[0].Source=new(TaskCreationOptions.RunContinuationsAsynchronously);
                    await Pump(clients);
                    check(!room.Ready && games[0].Captures==load && games.All(g=>g.Begun==load-1 && g.ConnectedCount==1),
                        $"{size} peers wait for a single stable capture of load {load}");
                    var random=new Random(100+load);
                    var image=new Checkpoint(0,new byte[CampaignLink.Chunk*3+7],new byte[8191]);
                    random.NextBytes(image.Save);
                    random.NextBytes(image.Index);
                    games[0].Source.SetResult(image);
                    var order=clients.Reverse().ToArray();
                    for(int k=0;k<6;k++) await Pump(order);
                    foreach (var game in games.SkipLast(1)) game.Completed=load;
                    for(int k=0;k<3;k++) await Pump(clients);
                    check(!room.Ready && links.Values.All(l=>!l.Ready) && games.All(g=>g.Begun==load) &&
                        games.Skip(1).All(g=>g.Captures==0 && g.Image!.Encode().SequenceEqual(image.Encode())),
                        $"{size} peers install matching slot and index, final loading peer keeps input closed");
                    games[^1].Completed=load;
                    for(int k=0;k<5;k++) await Pump(order);
                    check(room.Ready && links.Values.All(l=>l.Ready && l.Epoch==load) && games[0].Captures==load,
                        $"{size} peers unanimously acknowledge load {load}, no duplicate transfers");
                }
                roster.Assign(0,roster.Revision,ControlRole.Verso,new ControllerId(1,1));
                check(!room.Ready,$"{size} peers invalidate earlier control permissions on roster edit");
                var barrier=room.Decisions;
                var channels=host.ToDictionary(p=>p.Key,p=>new RoomChannel(p.Key,p.Value));
                var ticket=barrier.Offer(2,roster.Snapshot());
                foreach (RoomPhase phase in Enum.GetValues<RoomPhase>())
                {
                    check(!barrier.Accept(0,ticket with {Load=1},phase) &&
                        !barrier.Accept(6,ticket,phase) && barrier.Accept(0,ticket,phase) &&
                        !barrier.Accept(0,ticket,phase) && !barrier.Verified(ticket),
                        $"{size} peers reject stale, absent and duplicate {phase} evidence");
                    foreach (int pc in clients.Reverse())
                    {
                        await channels[pc].Send(ticket,phase,ct);
                        var report=await RoomChannel.Read(guest[pc],ct);
                        var link=links[pc];
                        if (link.Observe(ticket with {Session=Guid.NewGuid()},phase) ||
                            link.Observe(ticket with {Load=1},phase) || link.Observe(ticket with {Serial=2},phase) ||
                            !link.Observe(report.Id,report.Phase) || link.Observe(report.Id,report.Phase) ||
                            link.Ready || link.Roster.Revision==ticket.Revision ||
                            link.Publish(ticket with {Load=1}) ||
                            (phase!=RoomPhase.Verified && link.Publish(ticket)))
                            throw new InvalidDataException("Guest accepted stale or incomplete control evidence");
                        await RoomChannel.Write(guest[pc],report.Id,report.Phase,ct);
                        if (!await channels[pc].Receive(barrier,ct)) throw new InvalidDataException("Valid receipt refused");
                    }
                }
                room.Rebind(ticket);
                check(room.Ready && barrier.Verified(ticket) && links.Values.All(link=>
                    link.Publish(ticket) && !link.Publish(ticket) && link.Ready && link.Roster.Revision==ticket.Revision),
                    $"{size} peers agree the new revision once");
                async Task Agree(RoomDecision decision)
                {
                    var reached=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    var resume=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    int final=0;
                    Task<RoomDecision> Decide(int pc,RoomConnection link)
                    {
                        int next=0;
                        return link.Decide(async (id,phase,token)=>
                        {
                            if (id!=decision || (int)phase!=next++ || link.Ready) return false;
                            if (phase==RoomPhase.Verified)
                            {
                                if (Interlocked.Increment(ref final)==size) reached.TrySetResult();
                                if (pc==size-1) await resume.Task.WaitAsync(token);
                            }
                            return true;
                        },ct);
                    }
                    var pending=clients.Select(pc=>Decide(pc,links[pc])).Append(Decide(0,endpoint)).ToArray();
                    await reached.Task.WaitAsync(ct);
                    if (barrier.Verified(decision) || links.Values.Any(link=>link.Ready) ||
                        pending.Any(t=>t.IsCompleted) || decision.Key.StartsWith("roster/") &&
                        links.Values.Any(link=>link.Roster.Revision==decision.Revision))
                        throw new InvalidDataException("Published before the final receipt");
                    resume.SetResult();
                    var confirmed=await Task.WhenAll(pending);
                    bool opening=decision.Key.StartsWith("defend/") || decision.Key.StartsWith("attack/");
                    if (!barrier.Verified(decision) || confirmed.Any(actual=>actual!=decision) ||
                        links.Values.Any(link=>link.Ready==opening || link.PendingReaction!=(opening ? decision : null)))
                        throw new InvalidDataException("Endpoints disagree on the released event");
                }
                await RoomScriptTests.Run(check,[endpoint,..clients.Select(pc=>links[pc])],ct);
                var party=ControlRole.Party;
                var verso=ControlRole.Verso;
                var lune=ControlRole.Lune;
                ControllerId h0=new(0,0), g0=new(1,0), g1=new(1,1);
                async Task Rebind()
                {
                    var change=barrier.Offer(room.Epoch,roster.Snapshot());
                    await Agree(change);
                    check(links.Values.All(link=>link.Ready && link.Roster.Revision==roster.Revision &&
                        link.Roster.Party.SequenceEqual(roster.Party) && link.Roster.Individual==roster.Individual &&
                        Enum.GetValues<ControlRole>().All(r=>link.Roster.Hud(r)==roster.Hud(r))),
                        $"{size} endpoints publish identical control and latency labels at the verified revision");
                }
                roster.SetParty(0,roster.Revision,verso,lune);
                roster.Assign(0,roster.Revision,lune,h0);
                foreach (int pc in clients) roster.ObserveLatency(pc,pc*21);
                await Rebind();
                var both=new[]{verso,lune};
                var team=room.BeginDefense(1,1,1,both,both,200,450);
                var jump=new BeatResponse(team.Opening,h0,party,210,DefenseInput.Jump);
                check(team.Multi && team.Roles.SequenceEqual([party]) && !team.Submit(0,jump),
                    $"{size} peers bind a single host Party defender before the window");
                await Agree(team.Opening);
                check(team.Submit(0,jump) && !team.Submit(0,jump) && !room.Ready && team.Commit(0)==null,
                    "a single Party jump cannot spend an unconfirmed beat");
                await Agree(team.Outcome!.Value);
                check(team.Commit(1)==null && team.Commit(0)!.SequenceEqual([jump]) && team.Commit(0)==null &&
                    room.Ready,"only the host releases the Party outcome once");
                async Task PlayParty(DefenseBeat beat,int owner,bool earned)
                {
                    var id=beat.Outcome!.Value;
                    PlaybackPlan ForViewer(int pc)
                    {
                        var timing=new ReactionTrack();
                        timing.Observe(780);
                        var track=new Presentation(pc,pc==owner,timing);
                        int when=pc==owner ? 250 : 640;
                        track.Record(new(1,1,verso,Feedback.Jump,owner,250,when));
                        track.Record(new(2,1,lune,Feedback.Jump,owner,250,when));
                        return track.Finish(2,500,125,pc==0 ? null : 250,false)!;
                    }
                    var plans=roster.Clients.ToDictionary(pc=>pc,ForViewer);
                    var missing=plans.ToDictionary();
                    missing[1]=plans[1] with {Cues=[plans[1].Cues[0]]};
                    bool refused=false;
                    try { _=new CounterGate(roster,barrier,beat,missing); }
                    catch (InvalidDataException) { refused=true; }
                    check(refused,"a viewer missing a jump cannot claim the native counter");
                    var release=new CounterGate(roster,barrier,beat,plans);
                    var reached=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    var resume=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    int count=0;
                    Task<bool> Play(int pc,RoomConnection link) => link.PresentCounter(id,plans[pc],async (cursor,token)=>{
                        int end=plans[pc].CounterMs;
                        var cues=cursor.Due(end);
                        if (link.Ready || cues.Length!=2 || cues[0].AtMs!=cues[1].AtMs ||
                            !cursor.Confirm(1,PresentationPart.Both,end) ||
                            !cursor.Confirm(2,PresentationPart.Picture,end) || cursor.Finished(end))
                            throw new InvalidDataException("Missing synchronized jump cue");
                        if (Interlocked.Increment(ref count)==size) reached.TrySetResult();
                        if (pc==size-1) await resume.Task.WaitAsync(token);
                        if (!cursor.Confirm(2,PresentationPart.Sound,end+100)) throw new InvalidDataException("Missing sound");
                        return end+100;
                    },pc==0 ? release : null,pc==0 && earned,ct);
                    var playing=clients.Select(pc=>Play(pc,links[pc])).Append(Play(0,endpoint)).ToArray();
                    await reached.Task.WaitAsync(ct);
                    check(!endpoint.Ready && links.Values.All(link=>!link.Ready) && playing.All(t=>!t.IsCompleted),
                        $"{size} peers wait beyond recovery for one remaining native sound");
                    resume.SetResult();
                    var fire=await Task.WhenAll(playing);
                    bool repeated=false;
                    try { await Play(1,links[1]); }
                    catch (InvalidOperationException) { repeated=true; }
                    check(fire.All(go=>go==earned) && repeated && !release.Release(0,true,2000) &&
                        endpoint.Ready && links.Values.All(link=>link.Ready),
                        $"{size} authenticated viewers receive the host counter verdict {earned} only once");
                }
                await PlayParty(team,0,true);
                roster.Assign(0,roster.Revision,party,g1,g0);
                await Rebind();
                int n=0;
                foreach(var input in Enum.GetValues<DefenseInput>())
                {
                    var window=room.BeginDefense(1,2,++n,both,[lune],200,450);
                    await Agree(window.Opening);
                    var first=new BeatResponse(window.Opening,g0,party,450,DefenseInput.Expired);
                    var reply=new BeatResponse(window.Opening,g1,party,input==DefenseInput.Expired ? 500 : 449,input);
                    check(!window.Submit(0,first) && !window.Submit(1,first with {LocalMs=449}) &&
                        window.Submit(1,first) && window.Outcome==null && !window.Submit(1,reply with {Opening=team.Opening}) &&
                        !room.Ready && window.Commit(0)==null,"explicit expiry on one controller cannot close another window");
                    await RoomChannel.Answer(guest[1],reply,ct);
                    check(await channels[1].ReceiveAnswer(window,ct) && window.Hud.Single().Latencies.Split(" / ").Length==size &&
                        window.Hud[0].Owner.Contains("PC2/P2"),
                        $"{size} peers see guest Party {input} from the final valid millisecond or an explicit miss");
                    await Agree(window.Outcome!.Value);
                    check(window.Commit(0)!.SequenceEqual([reply]) && room.Ready,"one accepted guest outcome in host order");
                    if (input==DefenseInput.Jump) await PlayParty(window,1,false);
                }
                roster.SetDefense(0,true,roster.Revision);
                await Rebind();
                var individual=room.BeginDefense(1,3,1,both,both,200,450);
                await Agree(individual.Opening);
                var nested=new JumpWindowTests(individual.Opening,true);
                var manual=new JumpWindowTests(individual.Opening,false);
                if (size==2) JumpWindowTests.Negative(check,individual.Opening);
                manual.Manual();
                check(nested.Waiting && manual.Waiting && !nested.Release(team.Opening),
                    "nested automatic and repeated manual jump attempts stay held for this exact beat");
                var hostJump=new BeatResponse(individual.Opening,h0,lune,210,DefenseInput.Jump);
                var lateJump=new BeatResponse(individual.Opening,g1,verso,449,DefenseInput.Jump);
                check(individual.Submit(0,hostJump) && individual.Outcome==null && !room.Ready &&
                    !individual.Submit(1,lateJump with {LocalMs=450}) && individual.Commit(0)==null &&
                    individual.Submit(1,lateJump),"one character's early jump leaves the other's entire window available");
                await Agree(individual.Outcome!.Value);
                check(individual.Commit(0)!.SequenceEqual([lateJump,hostJump]),
                    "individual jump results commit in declared role order regardless of arrival");
                var tracks=roster.Clients.ToDictionary(pc=>pc,pc=>new PlaybackPlan(0,100,500+pc*10,[]));
                var counter=new CounterGate(roster,barrier,individual,tracks);
                bool duplicate=false;
                try { _=new CounterGate(roster,barrier,individual,tracks); }
                catch (InvalidOperationException) {duplicate=true;}
                check(duplicate,"constructing a second playback cannot create another counter for the same beat");
                var token=individual.Outcome!.Value;
                check(!counter.Finish(0,token,499) && !counter.Finish(0,ticket,700) &&
                    counter.Finish(0,token,500) && !counter.Finish(0,token,501) && !counter.Release(0,true,800),
                    "one viewer cannot stand in for the other viewers or release while effects are playing");
                foreach (int pc in clients) counter.Finish(pc,token,700);
                bool allowed=nested.Waiting && manual.Waiting && !counter.Release(0,true,699) &&
                    !counter.Release(1,true,700) && !counter.Release(0,false,700) && counter.Release(0,true,700);
                check(allowed && nested.Release(individual.Opening) && manual.Release(individual.Opening) &&
                    !counter.Release(0,true,701),"only the verified release consumes each earned native jump intent once");
                var prior=room.BeginDefense(1,3,2,both,[lune],200,450);
                await Agree(prior.Opening);
                if (!prior.Submit(0,hostJump with {Opening=prior.Opening})) throw new InvalidDataException("Jump refused");
                await Agree(prior.Outcome!.Value);
                prior.Commit(0);
                var stale=new CounterGate(roster,barrier,prior,tracks);
                foreach (int pc in roster.Clients) stale.Finish(pc,prior.Outcome.Value,700);
                games[0].Requested=true;
                games[0].Source=new(TaskCreationOptions.RunContinuationsAsynchronously);
                await Pump(clients);
                check(!room.Ready && !barrier.Verified(prior.Outcome.Value) && !stale.Release(0,true,701),
                    "even a fully presented counter expires at the start of the next host capture");
                games[0].Source.SetResult(games[1].Image!);
                for(int k=0;k<6;k++) await Pump(clients);
                foreach(var game in games) game.Completed=3;
                for(int k=0;k<5;k++) await Pump(clients);
                check(room.Ready && room.Epoch==3 && !stale.Release(0,true,900),
                    "the old counter remains unavailable after joining the next load");
                int ordinal=0;
                foreach(var grade in Enum.GetValues<AttackGrade>())
                {
                    var prompt=room.BeginAttack(1,3,++ordinal,verso,"FollowUp",0,150,400);
                    var answer=new AttackResponse(prompt.Opening,g1,grade==AttackGrade.Expired ? 400 : 399,grade);
                    check(!prompt.Submit(1,answer) && !endpoint.Ready,"no QTE grade before the entire room agrees to open");
                    await Agree(prompt.Opening);
                    if (size>2)
                    {
                        await RoomChannel.Grade(guest[2],answer,ct);
                        check(!await channels[2].ReceiveGrade(prompt,ct),"a spectator cannot name the owner's controller");
                    }
                    check(!prompt.Submit(0,answer) && !prompt.Submit(1,answer with {Pad=g0}) &&
                        !prompt.Submit(1,answer with {LocalMs=grade==AttackGrade.Expired ? 399 : 400}) &&
                        !prompt.Submit(1,answer with {Opening=team.Opening}) &&
                        prompt.Commit(0)==null && !room.Ready,"no outside, stale or premature attack result");
                    await RoomChannel.Grade(guest[1],answer,ct);
                    check(await channels[1].ReceiveGrade(prompt,ct) && !prompt.Submit(1,answer) &&
                        prompt.Commit(0)==null && !room.Ready,"the assigned guest's grade is held through fan-out");
                    await Agree(prompt.Outcome!.Value);
                    check(prompt.Commit(1)==null && prompt.Commit(0)==answer && prompt.Commit(0)==null &&
                        room.Ready,$"{size} streams release the guest's {grade} once after the final receipt");
                }
                bool old=false;
                try { room.BeginAttack(1,3,ordinal,verso,"FollowUp",0,150,400); }
                catch(InvalidOperationException) {old=true;}
                check(old,"a consumed prompt cannot reopen on a later network frame");
                var previous=roster.Revision;
                roster.Assign(0,previous,verso,g0,g1);
                roster.SetParty(0,roster.Revision,lune,verso);
                await Rebind();
                check(links.Values.All(link=>link.Roster.Accept(1,roster.Revision,verso,g1) &&
                    link.Roster.Accept(1,roster.Revision,verso,g0) && !link.Roster.Accept(1,previous,verso,g1)),
                    "both local controllers retain Verso after a party reorder on every endpoint");
                var shared=room.BeginAttack(1,4,1,verso,"FollowUp",1,150,400);
                await Agree(shared.Opening);
                var earlyClose=new AttackResponse(shared.Opening,g0,400,AttackGrade.Expired);
                var latePerfect=new AttackResponse(shared.Opening,g1,399,AttackGrade.Perfect);
                check(shared.Submit(1,earlyClose) && !shared.Submit(1,earlyClose) && shared.Outcome==null &&
                    !room.Ready && shared.Submit(1,latePerfect),
                    "one co-controller's expiry leaves the other controller's valid QTE intact");
                await Agree(shared.Outcome!.Value);
                check(shared.Commit(0)==latePerfect && room.Ready,"the last valid controller keeps its Perfect after delivery");
                roster.Drop(1,0);
                await Rebind();
                check(links.Values.All(link=>!link.Roster.Accept(1,roster.Revision,verso,g0) &&
                    link.Roster.Accept(1,roster.Revision,verso,g1)),
                    "a lost controller disappears from the roster and other local grants survive");
                var invalid=room.BeginDefense(1,5,1,[verso],[verso],200,450);
                await Agree(invalid.Opening);
                var conflict=lateJump with {Opening=invalid.Opening};
                check(invalid.Submit(1,conflict) && !invalid.Submit(1,conflict with {Input=DefenseInput.Parry}) &&
                    barrier.Failed && invalid.Commit(0)==null && !room.Ready,
                    "conflicting outcomes cannot release damage or a jump counter");
                barrier=new RoomAgreement(roster);
                var next=barrier.Offer(2,"defend");
                barrier.Accept(0,next,RoomPhase.Proposed);
                roster.Drop(1,1);
                check(!barrier.Accept(1,next,RoomPhase.Proposed) && barrier.Failed && !barrier.Verified(ticket),
                    $"{size} peers stop when a pending cue loses a controller");
                roster.Drop(size-1);
                bool rejected=false;
                try {room.Advance(Environment.TickCount64,ct);}
                catch (InvalidOperationException) {rejected=true;}
                check(rejected && room.Stopped && !room.Ready,
                    $"{size} peers cannot shrink the active load barrier by disconnecting");
            }
            finally
            {
                foreach(var s in host.Values.Concat(guest.Values)) await s.DisposeAsync();
            }
        }
    }
}
