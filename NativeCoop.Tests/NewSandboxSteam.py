"""Stage only Steam's inventoried client and Expedition 33 in a private Windows Sandbox.
The game's Content folder stays on its original drive. Never distribute the stage.
"""
import argparse
from hashlib import sha256
import json
from pathlib import Path, PureWindowsPath
import re
import stat
import sys
import uuid
from xml.etree import ElementTree as ET
from zipfile import ZIP_DEFLATED, ZipFile

GAME = "Expedition 33"
ACF = "appmanifest_1903340.acf"
CLIENT = "steam_client_win64"
ROOT = Path(__file__).absolute().parents[1]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def ordinary(path):
    require(path.is_absolute() and not path.drive.startswith("\\\\"), "Use a local drive")
    for part in (*reversed(path.parents), path):
        require(not part.lstat().st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT,
                "Unexpected link in staging or source tree")
    return path


def safe_relative(name):
    parts = name.replace("\\", "/").split("/")
    require(all(p and p not in (".", "..") and not p.endswith((" ", "."))
                and not re.search(r'[:<>|?*"\x00-\x1f]', p) for p in parts), "Invalid inventory path")
    return "/".join(parts)


def client_inventory(text):
    roots = {"bin", "clientui", "controller_base", "friends", "graphics", "public",
             "resource", "steam", "steamui", "tenfoot"}
    seen = set()
    for line in text.splitlines():
        if not line or re.fullmatch(r"(OSVER|VERSION|SHA1)=[0-9A-Fa-f]+", line):
            continue
        name, data = line.rsplit(",", 1)
        length, _, checksum = map(int, data.split(";"))
        if length == -1:
            continue
        name = safe_relative(name)
        key = name.casefold()
        if "/" in key:
            require(key.split("/")[0] in roots, "Unexpected Steam package directory")
        else:
            require(not key.startswith("ssfn") and PureWindowsPath(key).suffix in {
                ".exe", ".dll", ".json", ".html", ".css", ".doc", ".md5", ".crypt", ".signatures"
            }, "Unexpected Steam client file")
        require(key not in seen and length >= 0, "Duplicate or invalid Steam client file")
        seen.add(key)
        yield name, length, checksum
    require({"steam.exe", "steamclient64.dll", "steamui.dll"} <= seen, "Incomplete client inventory")


def manifest(text):
    # Keep only installation data. No owner, play time, host executable path
    # or account-specific metadata is required in a fresh guest.
    require(re.search(r'(?m)^\s*"appid"\s+"1903340"\s*$', text) and
            re.search(r'(?m)^\s*"installdir"\s+"Expedition 33"\s*$', text) and
            re.search(r'(?m)^\s*"StateFlags"\s+"4"\s*$', text), "Wait for the Steam install to finish")
    build = re.findall(r'(?m)^\s*"buildid"\s+"(\d+)"\s*$', text)
    require(len(build) == 1, "Missing Steam build ID")
    cleaned = []
    for line in text.splitlines():
        if re.match(r'^\s*"(LastOwner|LastPlayed|LauncherPath)"', line, re.I):
            continue
        require(not re.search(r'\d{17,19}', re.sub(r'^\s*"manifest"\s+"\d+"', '', line)),
                "Unexpected identifier in Steam manifest")
        cleaned.append(line)
    return "\n".join(cleaned)+"\n", build[0]


def content_inventory(root):
    # The whole directory is visible to the guest. Reject any unrelated files,
    # directory redirects, active overlays or extra mods before creating a WSB.
    ordinary(root)
    items = []
    def visit(folder):
        for path in folder.iterdir():
            ordinary(path)
            name = safe_relative(path.relative_to(root).as_posix())
            if path.is_dir():
                require(re.fullmatch(r"Movies(/LoadingScreen)?|Paks(/~mods(/[^/]+)?)?", name, re.I),
                        "Unexpected asset directory")
                visit(path)
                continue
            require(re.fullmatch(
                r"Movies/LoadingScreen/[^/]+\.mp4|Paks/global\.(ucas|utoc)|"
                r"Paks/pakchunk\d+-Windows\.(pak|ucas|utoc)|"
                r"Paks/~mods/(?:[^/]+/)?expedition33_coop(?:_rebinduibuttons)?_P\.(pak|ucas|utoc)",
                name, re.I), "Unexpected asset or mod in Content")
            size = path.stat().st_size
            require(size > 0, "Empty asset")
            with path.open("rb") as file:
                head = file.read(4096)
                file.seek(max(0, size-4096))
                tail = file.read(4096)
            items.append(dict(name=name, size=size, sample=sha256(head+tail).hexdigest()))
    visit(root)
    require({"Paks/global.utoc", "Paks/pakchunk0-Windows.ucas"} <= {x["name"] for x in items},
            "Missing core game archives")
    return sorted(items, key=lambda x:x["name"])


def game_files(game):
    names = {"Expedition33_Steam.exe", "Manifest_DebugFiles_Win64.txt",
             "Manifest_UFSFiles_Win64.txt", "Manifest_NonUFSFiles_Win64.txt",
             "Engine/Content/SlateDebug/Fonts/LastResort.tps", "Engine/Content/SlateDebug/Fonts/LastResort.ttf"}
    lines = ordinary(game / "Manifest_NonUFSFiles_Win64.txt").read_text("utf-8-sig").splitlines()
    for line in lines:
        name = safe_relative(line.split("\t", 1)[0])
        if name=="SandFall.exe" or name.startswith("Sandfall/Content/"):
            continue  # Steam's launcher replaces the generic UE launcher.
        require(re.fullmatch(
            r"(?:Engine|Sandfall/Plugins)/.+\.(dll|exe|bin|cur)|"
            r"Sandfall/Binaries/Win64/(?:D3D12/)?[^/]+\.(dll|exe)", name, re.I)
            and PureWindowsPath(name).name.lower() != "dwmapi.dll", "Unexpected game runtime file")
        names.add(name)
    require("Sandfall/Binaries/Win64/SandFall-Win64-Shipping.exe" in names, "Missing game executable")
    return sorted(names)


def digest(path):
    result = sha256()
    with path.open("rb") as stream:
        for block in iter(lambda:stream.read(1048576), b""):
            result.update(block)
    return result.hexdigest()


def make_config(stage, assets, verify):
    xml = ET.Element("Configuration")
    for key, val in {"VGpu":"Enable", "MemoryInMB":"16384", "Networking":"Disable",
                     "AudioInput":"Disable", "VideoInput":"Disable",
                     "ClipboardRedirection":"Disable", "PrinterRedirection":"Disable"}.items():
        ET.SubElement(xml,key).text=val
    folders = ET.SubElement(xml,"MappedFolders")
    def share(source, target, read_only=True):
        mapping=ET.SubElement(folders,"MappedFolder")
        for key,val in (("HostFolder", str(source)), ("SandboxFolder",target), ("ReadOnly",str(read_only).lower())):
            ET.SubElement(mapping,key).text=val
    share(stage/"source",r"C:\E33Source")
    share(assets,r"C:\Steam\steamapps\common\Expedition 33\Sandfall\Content")
    if verify:
        share(stage/"result",r"C:\E33Result",False)
    command = ET.SubElement(xml,"LogonCommand")
    ET.SubElement(command,"Command").text=(
        r"powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File C:\E33Source\Prepare.ps1"
        + (" -Verify" if verify else ""))
    ET.indent(xml)
    ET.ElementTree(xml).write(stage/("Check.wsb" if verify else "Library.wsb"),encoding="utf-8")


def prepare(steam, game, launcher_hash):
    steam=ordinary(steam)
    game=ordinary(game)
    require(game.name==GAME and game.parent.name=="common" and game.parent.parent.name=="steamapps",
            "Expected the installed Expedition 33 Steam folder")
    require(digest(ordinary(steam/"steam.exe"))==launcher_hash.lower(), "Steam launcher changed")
    acf=ordinary(game.parent.parent/ACF)
    original=acf.read_text("utf-8-sig")
    cleaned,build=manifest(original)
    installed=ordinary(steam/"package"/(CLIENT+".installed"))
    inventory=installed.read_text("utf-8-sig")
    client=list(client_inventory(inventory))
    files=game_files(game)
    assets=game/"Sandfall/Content"
    content=content_inventory(assets)
    local = ordinary(ROOT) / ".local"
    local.mkdir(exist_ok=True)
    stage = ordinary(local) / ("sandbox-library-" + uuid.uuid4().hex[:10])
    stage.mkdir()
    source=stage/"source"
    source.mkdir()
    (stage/"result").mkdir()
    print("Private stage",stage,flush=True)
    archive=source/"Steam.zip"
    with ZipFile(archive,"x",compression=ZIP_DEFLATED,compresslevel=1) as seed:
        for name,size,crc in client:
            path=ordinary(steam/name)
            require(path.stat().st_size==size,"Changed client file "+name)
            seed.write(path,name)
            require(seed.getinfo(name).CRC==crc, "Changed Steam client bytes "+name)
        for ext in ("installed","manifest"):
            name="package/"+CLIENT+"."+ext
            seed.write(ordinary(steam/name),name)
        seed.writestr("steamapps/"+ACF,cleaned)
        for name in files:
            seed.write(ordinary(game/name),"steamapps/common/"+GAME+"/"+name)
        count=len(seed.namelist())
    require(inventory==installed.read_text("utf-8-sig") and original==acf.read_text("utf-8-sig")
            and content==content_inventory(assets), "Steam updated during staging")
    index=dict(clientFiles=len(client), gameFiles=len(files), build=build, entries=count,
               launcher=launcher_hash, sha256=digest(archive), assets=content)
    (source/"index.json").write_text(json.dumps(index), encoding="ascii")
    (source/"Prepare.ps1").write_bytes(Path(__file__).with_name("SandboxSteamGuest.ps1").read_bytes())
    for verify in (False,True):
        make_config(stage,assets,verify)
    print(f"Steam files {len(client)} / game runtime files {len(files)} / assets {len(content)} / build {build}")
    print(f"Local seed {archive.stat().st_size/2**20:.1f} MiB, read-only content {sum(r['size'] for r in content)/2**30:.2f} GiB")
    print("Private sandbox only. Never share the seed or its configurations.")
    print(stage)


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("game",type=Path)
    args=parser.parse_args()
    if sys.platform!="win32":
        parser.error("Requires Windows Sandbox")
    import winreg
    import subprocess
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam") as key:
        steam=Path(winreg.QueryValueEx(key,"SteamPath")[0])
    launcher=ordinary(steam/"steam.exe")
    verify=r"""
$ErrorActionPreference='Stop'
$env:PSModulePath=Join-Path $PSHOME 'Modules'
$exe=Join-Path (Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath).SteamPath 'steam.exe'
$s=Get-AuthenticodeSignature -LiteralPath $exe
if ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch '(^|, )O=Valve Corp\.,') { throw 'Expected a signed Valve client.' }
(Get-FileHash -LiteralPath $exe).Hash
"""
    digest_line=subprocess.check_output(["powershell.exe","-NoProfile","-NonInteractive","-Command",verify],
                                        text=True).strip()
    prepare(steam,args.game,digest_line)
