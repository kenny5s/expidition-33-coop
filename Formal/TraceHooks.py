"""Write a local list of raw passive callbacks for the pinned combat model."""
import json
from pathlib import Path
import re
import sqlite3
import sys


def manifest(root):
    raw = root / ".local/atlas"
    if (raw / "complete.txt").read_text(encoding="utf-8-sig").split()[0] != "23765773":
        raise ValueError("Recheck the game build and run Mine.ps1")
    db = (root / "dist/combat-atlas/catalog.sqlite").resolve()
    with sqlite3.connect(db.as_uri() + "?mode=ro", uri=True) as con:
        assets = {r[0] for r in con.execute("select distinct asset from passives where asset != ''")}
    callbacks = {"ProcessDealtRawDamages": "D", "ProcessReceivedRawDamages": "R"}
    result = set()
    with (raw / "passives.jsonl").open(encoding="utf-8-sig") as f:
        for line in f:
            row = json.loads(line)
            path = row["path"]
            if path not in assets:
                continue
            for item in row["items"]:
                if item["type"] != "Function" or item["name"] not in callbacks:
                    continue
                if not re.fullmatch(r"/Game/Gameplay/Lumina/[A-Za-z0-9_+/-]+/(?:BP_[A-Za-z0-9_+-]+|Foretell_FreeAimShotsConsumeForDMG\+)", path):
                    raise ValueError("Unexpected passive class")
                result.add(callbacks[item["name"]] + " " + path)
    if len(result) != 244:
        raise ValueError(f"Review callback coverage ({len(result)} of 244)")
    return "".join(line + "\n" for line in sorted(result))


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    view = Path(sys.argv[1]).resolve(strict=True)
    info = json.loads((view / "NativeCoop.view.json").read_text(encoding="utf-8-sig"))
    if info.get("kind") != "NativeCoop-Steam-1" or Path(info["view"]) != view:
        raise ValueError("Use an existing private overlay view")
    steam = Path(info["game"]).parents[1] / "appmanifest_1903340.acf"
    if not re.search(r'"buildid"\s+"23765773"', steam.read_text(encoding="utf-8")):
        raise ValueError("Steam build differs from the trace model")
    folder = view / "Sandfall/Binaries/Win64/ue4ss/Mods/NativeCoop"
    if not (folder / "Scripts/combat_trace.lua").is_file() or not folder.resolve().is_relative_to(view):
        raise ValueError("Prepare a current private overlay first")
    path = folder / "combat-hooks.txt"
    data = manifest(root).encode("ascii")
    if path.is_symlink():
        raise ValueError("Unexpected manifest link")
    if path.exists():
        if path.read_bytes() != data:
            raise ValueError("An existing hook list differs. Use a fresh private overlay.")
    else:
        with path.open("xb") as out:
            out.write(data)
    print("Prepared 244 optional raw passive hooks for build 23765773.")
