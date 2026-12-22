using MoonSharp.Interpreter;
using NativeCoop;

// A deterministic stop at an encounter. Both versions receive identical
// host transforms and local movement. Only the extrapolation policy differs.
// Simulated actors run the real Lua correction and encounter gate.
internal static class ExplorationRoute
{
    sealed record Metrics(double PeakDrift,double Pull,double Camera,int Settled,int Crossings);

    static Metrics Replay(Script vm,int profile,bool prior)
    {
        vm.DoString("""
            forest()
            assert(step(1,w,{}))
            w.pawn="Verso"
            w.sample=1
            w.actor={}
            w.pc={}
            w.pos={X=0,Y=0,Z=0}
            w.rot={Pitch=0,Yaw=170,Roll=0}
            w.aim=w.rot
            function w.actor:K2_SetActorLocationAndRotation(pos,rot) w.pos=pos w.rot=rot end
            function w.pc:SetControlRotation(aim) w.aim=aim end
            function movement(delta,target)
                w.pos.X=w.pos.X+delta
                local x,yaw=w.pos.X,w.aim.Yaw
                if target~="" then assert(sync.correct(w,target)) end
                distance=math.abs(1500-w.pos.X)
                -- A correction can put the actor right inside the trigger.
                assert(not enemy:CanStartBattleWithCharacter(pawn) and transitions==0 and opened==0)
                return w.pos.X,math.abs(w.pos.X-x),math.abs((w.aim.Yaw-yaw+180)%360-180)
            end
            """);
        static int Route(int tick) => 125*Math.Clamp(tick,0,12);
        int[] delay=profile==0 ? [0] : [2,1,2,3,1,3,2,3,2,1,3,1];
        int[] arrivals=new int[80];
        for (int i=0;i<arrivals.Length;i++)
        {
            int delivery=i+delay[i%delay.Length];
            if (profile==2 && i is >=6 and <=12) delivery=18;
            arrivals[i]=Math.Max(i==0 ? 0 : arrivals[i-1],delivery);
        }
        var timing=new MovementTiming();
        var ahead=new Prediction();
        long rtt=profile==0 ? 20 : 150;
        int index=0,lastUnsettled=11;
        double drift=0,pull=0,camera=0,position=0;
        var move=vm.Globals.Get("movement");
        for (int tick=0;tick<80;tick++)
        {
            long now=20000+tick*50;
            int padTick=profile==0 ? tick : tick-2;
            double delta=profile==2 && tick>=11 ? 0 : Route(padTick)-Route(padTick-1);
            var local=State.Parse(FormattableString.Invariant($"Forest@1 W Verso {position+delta:F2} 0 0 0 0 0 0 0"));
            string target="";
            while (index<arrivals.Length && arrivals[index]<=tick)
            {
                int i=index++;
                int heading=i>=12 ? -125 : 170;
                var sample=State.Parse($"Forest@1 W Verso {Route(i)} 0 0 0 {heading} 0 0 {heading} +{i+1}");
                long stamp=10000+50*i;
                timing.Record(now,new Packet(stamp,now-rtt,default,sample));
                var predicted=ahead.Ahead(sample,stamp,timing.BaselineRtt,prior ? null : local);
                if (!timing.Fresh(now,stamp)) continue;
                target=predicted.Text;
            }
            if (profile==2 && tick==17) ahead.Reset();
            var result=vm.Call(move,delta,target).Tuple;
            double x=result[0].Number;
            position=x;
            drift=Math.Max(drift,Math.Abs(x-Route(tick)));
            if (tick>=12) pull=Math.Max(pull,result[1].Number);
            camera=Math.Max(camera,result[2].Number);
            if (Math.Abs(x-1500)>12 || Math.Abs(vm.DoString("return (w.aim.Yaw+125+180)%360-180").Number)>0.5)
                lastUnsettled=tick;
        }
        var count=vm.DoString("""
            assert(step(82,w,request(101)) and step(83,w,request(102)) and step(84,w,request(103)))
            assert(step(85,b) and b.trial=="^E"..key)
            return transitions
            """).Number;
        return new(drift,pull,camera,(lastUnsettled+1-12)*50,(int)count);
    }

    public static void Run(Func<Script> start,Action<bool,string> check)
    {
        foreach(var (name,i) in new[]{("clean",0),("jitter",1),("interrupted",2)})
        {
            var old=Replay(start(),i,true);
            var next=Replay(start(),i,false);
            Console.WriteLine($"Route {name} old {old}, current {next}");
            check(old.Crossings==1 && next.Crossings==1 && next.Pull<=30.001 && next.Camera<=12.001 &&
                next.Settled<=old.Settled && next.Settled<3000 && next.PeakDrift<=old.PeakDrift &&
                (i!=1 || next.Pull<old.Pull),"one approved encounter and bounded correction after "+name+" delivery");
        }
        var p=new Prediction();
        static State Sample(int x,int y) => State.Parse($"Forest@1 W Verso {x} {y} 0 0 0 0 0 0");
        p.Ahead(Sample(0,0),100,200);
        var q=p.Ahead(Sample(90,120),150,200).Position!;
        check(Math.Abs(q[0]-225)<0.001 && Math.Abs(q[1]-300)<0.001,
            "fast prediction remains bounded to 75 ms along the whole vector");
        var stop=Sample(90,120);
        var front=Sample(210,280);
        var partial=p.Ahead(stop,250,200,front).Position!;
        check(Math.Abs(partial[0]-162)<0.001 && Math.Abs(partial[1]-216)<0.001 &&
            p.Ahead(stop,300,200,Sample(0,0))==stop && p.Ahead(stop,551,200,front)==stop,
            "soft stop only shortens the reverse vector for the first 400 ms");
        p.Reset();
        var after=Sample(120,150);
        check(p.Ahead(after,200,200)==after,"no carried velocity after a menu or stopped grant");
        var changed=State.Parse("Other@1 W Verso 130 160 0 0 0 0 0 0");
        check(p.Ahead(changed,250,200)==changed,"a new world clears direction even on the same load number");
        var screen=State.Parse("Other@1 V 1 inventory.2 -");
        p.Ahead(screen,260,200);
        var resumed=State.Parse("Other@1 W Verso 140 170 0 0 0 0 0 0");
        check(p.Ahead(resumed,300,200)==resumed,"the first position after a shared screen has no inherited lead");
    }
}
