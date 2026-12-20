"""Synthetic checks for the timeline decoder. No game installation is required."""
from pathlib import Path
import runpy
import unittest

timing = runpy.run_path(str(Path(__file__).with_name("dependencies.py")))


def key(tick, signals):
    return dict(tick=tick, signals=signals, time_ms=tick, evidence="event", handler="example")


def collect(*points):
    seq = dict(sequence="test", asset="stub", ticks_per_second=1000, all_hero_handlers="")
    return list(timing["dependencies"](seq, points))


class TimingTests(unittest.TestCase):
    def test_branch_requires_matching_parameter_and_condition(self):
        def graph(operand, test):
            return timing["Graph"]([dict(type="Function", name="cb", steps=[
                [0,"LetValueOnPersistentFrame",None,None,[],[],[]],
                [1,"LetBool",None,None,["NotEqual_IntInt"],[],[]],
                [2,"JumpIfNot",5,None,[],[],[]],
                [3,"Call",None,None,["PerformStandardHit"],[],[]],
                [4,"Return",None,None,[],[],[]],
                [5,"Call",None,None,["AcquireSpecificTarget"],[],[]]],
                facts={"0":{"index":"idx"},"1":{"operand":operand,"result":"r","literal":1,"equal":False},
                       "2":{"test":test}})])
        direct = graph("idx", "r")
        classify = timing["kinds"]
        self.assertEqual(classify(direct.walk("cb", 0)[0]), {"hit"})
        self.assertEqual(classify(direct.walk("cb", 1)[0]), {"target"})
        for g in (graph("other", "r"), graph("idx", "other")):
            self.assertEqual(classify(g.walk("cb", 1)[0]), {"hit", "target"})
        self.assertEqual(classify(direct.walk("cb")[0]), {"hit", "target"})

    def test_binding_ambiguity_and_lanes(self):
        seq = dict(sequence="example", start_tick=0, ticks_per_second=1000, asset="stub")
        keys = [(t, "BattleKeyframes", "s", 2, "active") for t in (10,20)]
        graph = timing["Graph"]([dict(type="Function", name="cb",
                  steps=[[0,"Call",None,None,["PerformStandardHit"],[],[]]], facts={})])
        def rows(data, bindings):
            return list(timing["action_points"](seq, data, bindings, False, {"x":graph,"y":graph}))
        single = {("x","cb","setup")}
        self.assertEqual(rows(keys, set())[0]["signals"], "unknown")
        self.assertEqual(rows(keys, single)[0]["evidence"], "bound")
        self.assertIn("unknown", rows(keys, single | {("y","cb","setup")})[0]["signals"])
        secondary = [(30,"BattleKeyframes_Track2","s",2,"active")]
        self.assertIsNone(rows(keys+secondary,single)[0]["action_index"])

    def test_coincident_callbacks_have_zero_slack(self):
        self.assertEqual(collect(key(1,"hit | target"))[0]["consumer"], "boundary")
        same = collect(key(1,"hit"), key(1,"target"))
        self.assertEqual(same[0]["gap_ms"], 0)
        self.assertEqual(timing["forecast"](same, (0,0,0,0,100)), "hold")
        self.assertEqual(collect(key(1,"hit"), key(1,"hit"))[0]["gap_ms"], 0)

    def test_first_use_and_next_hit_horizon(self):
        edges = collect(key(5,"hit"),key(75,"target"),key(100,"target"),key(600,"hit"),key(800,"life"))
        first = {e["consumer"]:e["gap_ms"] for e in edges if e["from_tick"]==5}
        self.assertEqual(first, {"target":70,"hit":595})
        plan = next(timing["plans"](edges))
        self.assertEqual((plan["baseline"],plan["hit_only"]),("hold","fits"))

    def test_ties_lead_and_speed(self):
        edge = collect(key(0,"hit"),key(300,"hit"))[:1]
        verdict = timing["forecast"]
        self.assertEqual(verdict(edge,(100,80,20,100,100)), "hold")
        self.assertEqual(verdict(edge,(99,80,20,100,100)), "fits")
        self.assertEqual(verdict(edge,(99,80,20,100,125)), "hold")
        self.assertEqual(verdict(collect(key(0,"hit")), (0,0,0,0,100)), "review")
        self.assertEqual(verdict(collect(key(0,"hit | unknown"),key(500,"hit")), (0,0,0,0,100)), "review")

    def test_disabled_track_and_bounds(self):
        track = dict(type="MovieSceneByteTrack",name="t",fields={
            "PropertyBinding":{"PropertyName":"BattleKeyframes"},
            "Sections":[{"ObjectName":"MovieSceneByteSection'example.s'"}]})
        section = dict(type="MovieSceneByteSection",name="s",outer="t",fields={
            "ByteCurve":{"Enum":{"ObjectName":"Class'BattleSequenceKeyframeType'"},
                         "Times":[{"Value":i} for i in range(5)],"Values":[2,2,3,2,2]},
            "SectionRange":{"Value":{"LowerBound":{"Type":1,"Value":{"Value":1}},
                                     "UpperBound":{"Type":0,"Value":{"Value":4}}}}})
        def states():
            return [r[-1] for r in timing["action_keys"]([track,section], 0, 10)]
        self.assertEqual(states(),["outside","active","active","outside"])
        track["fields"]["bIsEvalDisabled"]=True
        self.assertEqual(states(),["disabled"]*4)


if __name__ == "__main__":
    unittest.main()
