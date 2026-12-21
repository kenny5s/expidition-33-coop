"""Exercise the same file reader used for live recordings with a Lua fixture."""
from pathlib import Path
import subprocess
import sys


def test(filename, text, code, message):
    filename.write_text(text, encoding="ascii", newline="\n")
    result = subprocess.run(["lake", "env", "lean", "--run", "CheckTrace.lean", str(filename)],
                            capture_output=True, text=True, encoding="utf-8")
    if result.returncode != code or message not in result.stdout + result.stderr:
        raise RuntimeError(f"{message}: exit {result.returncode}, {result.stdout} {result.stderr}")


good = Path(sys.argv[1]).read_text(encoding="ascii")
dest = Path(sys.argv[1]).with_suffix(".invalid.e33trace")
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
print("Combat trace mutations rejected, including reversal inside a nested hit.")
