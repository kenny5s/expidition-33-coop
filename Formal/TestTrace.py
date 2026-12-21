"""Exercise the same file reader used for live recordings with a Lua fixture."""
from pathlib import Path
import subprocess
import sys


def test(filename, text, code, message, *flags):
    filename.write_text(text, encoding="ascii", newline="\n")
    result = subprocess.run(["lake", "env", "lean", "--run", "CheckTrace.lean", str(filename), *flags],
                            capture_output=True, text=True, encoding="utf-8")
    if result.returncode != code or message not in result.stdout + result.stderr:
        raise RuntimeError(f"{message}: exit {result.returncode}, {result.stdout} {result.stderr}")


good = Path(sys.argv[1]).read_text(encoding="ascii")
dest = Path(sys.argv[1]).with_suffix(".invalid.e33trace")
session = Path(sys.argv[1]).with_suffix(".session.e33trace").read_text(encoding="ascii")


def compare(other, code, message, original=None, strict=False):
    dest.write_text(other, encoding="ascii", newline="\n")
    original = original or Path(sys.argv[1]).with_suffix(".session.e33trace")
    flags = ["--require-shared-rolls"] if strict else []
    result = subprocess.run(["lake", "env", "lean", "--run", "CheckTrace.lean", "--compare",
                             str(original), str(dest), *flags], capture_output=True, text=True, encoding="utf-8")
    if result.returncode != code or message not in result.stdout + result.stderr:
        raise RuntimeError(f"{message}: exit {result.returncode}, {result.stdout} {result.stderr}")


compare(session.replace(" 3 2 4 1 0 0", " 8 2 4 1 0 0").replace("26 22 battle.stop", "26 23 battle.stop"),
        0, "Same ordered callback names")
compare(session.replace(" 3 2 4 1 0 0", " 3 2 4 1 1 0"), 1, "First differing event #9.")
compare(session.replace("37125000 37125000 1", "90125000 37125000 0"), 1, "First differing event #7.")
compare(session.replace("37125000 37125000 1", "10125000 37125000 1"), 0, "First differing critical inputs")
compare(session.replace("37125000 37125000 1", "10125000 37125000 0"), 2, "inconsistent critical sample")
compare(session.replace("scope 0 auto", "scope 0 manual"), 2, "Different recording scopes")
compare(session.split("end 26")[0], 2, "Not finalized")
compare(session, 2, "No matching shared roll", strict=True)
shared_file = Path(sys.argv[1]).with_suffix(".session.shared.e33trace")
shared = shared_file.read_text(encoding="ascii")
compare(shared, 0, "Confirmed shared critical rolls 1", shared_file, True)
compare(shared.replace("2147483648", "2147483649"), 1, "First differing event", shared_file, True)
compare(shared.replace("50000000 40000000", "50000000 30000000"), 1, "First differing event", shared_file, True)
test(dest, shared.replace("50000000 40000000", "60000000 40000000"), 2, "wrong shared roll value")
test(dest, shared.replace("2147483648", "2147483649", 1), 2, "Shared roll did not match")
for phase in ("dealt", "active", "notify", "finish"):
    test(dest, shared.replace(f"{phase} 3 2 4 1 0", f"{phase} 3 2 4 1 1", 1), 2, "Shared critical changed after lock")
test(dest, shared.replace("finish 3 2 4 1 0", "finish 3 2 4 2 0"), 2, "Inconsistent shared damage completion")
orphan = shared.replace("Beat 0 0 3", "Beat 0 0 9").replace("RollCriticalHit 0 0 3", "RollCriticalHit 0 0 9")
compare(orphan, 2, "No matching shared roll linked", shared_file, True)
test(dest, session, 0, "turn.start 2", "--require-battle")
test(dest, session.replace("battle.stop 0", "battle.ending 0"), 2, "Partial battle coverage", "--require-battle")
test(dest, session.replace("turn.manager 0", "turn.skip 0", 1), 2, "Partial battle coverage", "--require-battle")
test(dest, session.replace("turn.end 0 0 2", "turn.end 0 0 4"), 2, "Partial battle coverage", "--require-battle")
test(dest, session.replace("probe.manager.RegisterPendingResurrect 0", "probe.stats.SetHP 0"),
     2, "Unregistered hook")
test(dest, session.replace("scope 0 ", "scope 1 "), 2, "Invalid hook scope")
test(dest, session.replace("turn.start 0 0 ", "turn.start 1 0 "), 1, "invalid boundary")
test(dest, good.replace("13 20 clamp", "13 20 public").replace("15 20 public", "15 20 clamp"),
     1, "damage 5 (finish)")
test(dest, good.replace("8 20 active", "8 20 modifier"), 1, "damage 5 (finish)")
test(dest, good.replace("9 20 init", "9 20 active"), 1, "duplicate phase active")
test(dest, good.replace("2 20 modifier", "2 20 active"),
     1, "missing preceding AddDamageModifier")
test(dest, good.replace("4 20 dealt", "3 20 dealt"), 1, "gap")
test(dest, good.replace("hook deathcheck\n", ""), 2, "Missing core hook")
test(dest, good.split("end 35")[0], 2, "Not finalized")
test(dest, good.replace("30 21 cancel 6 2 3 0", "30 21 cancel 6 2 3 3"), 0, "0 followed Cancel(0)")
test(dest, good.replace("31 21 finish", "31 21 cancel"), 1, "duplicate cancellation")
test(dest, good.replace("32 21 ResurrectInternal 0 0 3", "32 21 ResurrectInternal 0 0 0"),
     1, "invalid actor observation")
test(dest, good.split("18 20 R.")[0] + "end 17 ok\n", 2, "Unfinished damage 1")
strict = "--require-queued-revival"
missing = "No same-actor request"
queued = good.split("30 21 cancel")[0] + """30 21 Resurrect 0 0 3 0 0 0
31 21 OnDeathPublic 0 0 3 0 0 0
32 22 cancel 6 2 3 0 0 0
33 22 finish 6 2 3 1 0 0
34 24 ResurrectInternal 0 0 3 0 0 0
end 34 ok
"""
test(dest, queued, 0, "Request #30, death #31, Cancel(0) count 1, internal completion #34", strict)
test(dest, good, 2, missing, strict)
test(dest, queued.replace("ResurrectInternal 0 0 3", "ResurrectInternal 0 0 2"), 2, missing, strict)
test(dest, queued.replace("cancel 6 2 3", "cancel 6 2 2").replace("finish 6 2 3", "finish 6 2 2"),
     2, missing, strict)
test(dest, queued.replace("30 21 Resurrect ", "30 21 OnDeathPublic ").replace(
     "31 21 OnDeathPublic ", "31 21 Resurrect "), 2, missing, strict)
test(dest, queued.replace("cancel 6 2 3 0", "cancel 6 2 3 2"), 2, missing, strict)
test(dest, queued.replace("34 24 ResurrectInternal", "34 23 Resurrect 0 0 3 0 0 0\n35 24 ResurrectInternal")
     .replace("end 34", "end 35"), 2, missing, strict)
print("Combat trace mutations rejected, including reversal inside a nested hit.")
