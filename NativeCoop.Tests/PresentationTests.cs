using NativeCoop;

internal static class PresentationTests
{
    internal static void Run(Action<bool,string> check,Action<Action,string> bad)
    {
        var timing=new ReactionTrack();
        for (int i=0;i<32;i++) timing.Observe(i<25 ? 50 : 90);
        var slow=new ReactionTrack();
        slow.Observe(780);
        var fast=new Presentation(0,true,timing);
        check(timing.P90==90 && timing.Jitter==40,"capture recent RTT and jitter before the sequence");
        for(int i=0;i<32;i++) timing.Observe(800);
        var first=new Reaction(1,1,ControlRole.Verso,Feedback.Parry,1,100,95);
        var late=new Reaction(2,2,ControlRole.Verso,Feedback.Dodge,1,200,790);
        var after=new Reaction(3,3,ControlRole.Verso,Feedback.Jump,1,300,290);
        var local=new Reaction(4,3,ControlRole.Lune,Feedback.Parry,0,300,300);
        check(fast.Record(first) && fast.Record(late) && fast.Record(after) && fast.Record(local) &&
            !fast.Record(local) && fast.Finish(4,400,100,null,true)==null && fast.Finish(5,400,100,null,false)==null,
            "keep recovery disabled during play and while a required result is absent");
        var spike=fast.Finish(4,400,100,null,false)!;
        check(spike.LeadMs==0 && spike.RecoveryMs==100 && spike.CounterMs==1190 &&
            spike.Cues.Select(c=>c.AtMs).SequenceEqual([100,300,990,1090]) &&
            spike.Cues.Select(c=>c.Event.Serial).SequenceEqual([1,4,2,3]),"latency spike defers only the remote suffix, never an owner's rhythm");
        bad(()=>fast.Record(local with {Kind=Feedback.Hit}),"contradiction cannot replace a scheduled reaction");
        var modest=new ReactionTrack();
        modest.Observe(150);
        foreach(int? cap in new int?[]{null,200})
        {
            var mixed=new Presentation(0,true,modest);
            mixed.Record(new(1,1,ControlRole.Verso,Feedback.Parry,1,50,40));
            mixed.Record(new(2,2,ControlRole.Verso,Feedback.Hit,1,100,95));
            mixed.Record(new(3,2,ControlRole.Lune,Feedback.Parry,2,100,640));
            mixed.Record(new(4,2,ControlRole.Sciel,Feedback.Jump,0,100,100));
            mixed.Record(new(5,3,ControlRole.Verso,Feedback.Dodge,1,200,190));
            var p=mixed.Finish(5,400,50,cap,false)!;
            int step=cap.HasValue ? 50 : 100;
            check(p.Cues.Select(c=>c.Event.Serial).SequenceEqual([1,4,2,3,5]) &&
                p.Cues.Select(c=>c.AtMs).SequenceEqual([50,100,640+step,640+step,640+2*step]) &&
                p.Cues.Skip(2).All(c=>c.Deferred) && p.CounterMs==640+4*step,
                "a late parry keeps all remote heroes on the same beat without delaying the local jumper");
            check(p.RecoveryRate(399,false)==1 && p.RecoveryRate(400,true)==1 &&
                p.RecoveryRate(400,false)==2d/3 && p.RecoveryRate(474,false)==2d/3 &&
                p.RecoveryRate(475,false)==1 && p.RecoveryRate(640,false)==1,
                "stretch only the closed recovery interval, restoring full rate before playback");
        }
        foreach(var (viewer,owner) in new[]{(0,1),(1,0),(2,1)})
        {
            var heroes=Enum.GetValues<ControlRole>().Skip(1).ToArray();
            var fit=new Presentation(viewer,false,slow);
            var normal=new Presentation(viewer,false,slow);
            Feedback[] events=[Feedback.Jump,Feedback.Shield,Feedback.Hit,Feedback.Dodge];
            for(int i=0;i<24;i++)
            {
                int beat=i/6;
                var kind=i==12 ? Feedback.Death : i==18 ? Feedback.Revive : events[beat];
                var cue=new Reaction(i+1,beat+1,heroes[i%6],kind,owner,beat*150,beat*150+390);
                fit.Record(cue); normal.Record(cue);
            }
            var compact=fit.Finish(24,600,150,300,false)!;
            var original=normal.Finish(24,600,150,null,false)!;
            var cursor=new PlaybackCursor(compact);
            var start=cursor.Due(1019);
            var firstBeat=cursor.Due(1020);
            check(start.Length==0 && firstBeat.Length==6 && cursor.Due(1020).Length==0 &&
                !cursor.Confirm(7,PresentationPart.Both,1020) && !cursor.Confirm(1,(PresentationPart)8,1020) &&
                cursor.Confirm(1,PresentationPart.Picture,1020) && !cursor.Confirm(1,PresentationPart.Picture,1020) &&
                !cursor.Confirm(1,PresentationPart.Sound,1019) && cursor.Due(1319).Length==18 && !cursor.Finished(1319) &&
                cursor.Due(1400).Length==0,"issued cues cannot play twice or accept unissued, duplicate or backdated completions");
            check(Enumerable.Range(2,23).All(i=>cursor.Confirm(i,PresentationPart.Both,1400)) &&
                !cursor.Finished(1400) && cursor.Confirm(1,PresentationPart.Sound,1440) && !cursor.Finished(1439) &&
                cursor.Finished(1440) && !cursor.Confirm(1,PresentationPart.Sound,1441),
                "a single late sound blocks the counter past the nominal deadline until actual completion");
            check(compact.RecoveryRate(719,false)==1 && compact.RecoveryRate(720,false)==0.5 &&
                compact.RecoveryRate(721,true)==1 && compact.RecoveryRate(1020,false)==1 &&
                compact.LeadMs==120 && compact.RecoveryMs==300 && compact.CounterMs==1320 &&
                original.CounterMs==1620 && compact.Cues.All(c=>c.Deferred) &&
                compact.Cues.Select(c=>c.AtMs).Distinct().SequenceEqual([1020,1095,1170,1245]) &&
                original.Cues.Select(c=>c.AtMs).Distinct().SequenceEqual([1020,1170,1320,1470]) &&
                compact.Cues.Select(c=>c.Event).SequenceEqual(original.Cues.Select(c=>c.Event)) &&
                compact.Cues.Count(c=>c.Event.Kind==Feedback.Death)==1 && compact.Cues.Count(c=>c.Event.Kind==Feedback.Revive)==1,
                $"PC{viewer+1} sees PC{owner+1} effects once, 24 cues in four beats at original and fitted speed");
        }
    }
}
