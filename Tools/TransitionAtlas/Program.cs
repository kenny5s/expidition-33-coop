using CUE4Parse.FileProvider;
using CUE4Parse.UE4.Versions;
using CUE4Parse.Compression;
using CUE4Parse.MappingsProvider.Usmap;
using CUE4Parse.UE4.AssetRegistry;
using CUE4Parse.UE4.Objects.UObject;
using Newtonsoft.Json.Linq;
using System.Security.Cryptography;

// Read installed, unencrypted content only. Never enumerate ~mods or saved profiles.
bool focus = args.Length == 4 && args[3] == "--focus";
if (args.Length != 3 && !focus) throw new ArgumentException("Expected Steam Paks folder, mappings, and private cache folder, optionally --focus");
string output = Path.GetFullPath(args[2]);
Directory.CreateDirectory(output);
string decoder = Path.Combine(output, "oodle-data-shared.dll");
using (var stream = File.OpenRead(decoder))
    if (Convert.ToHexString(SHA256.HashData(stream)) != "CBA19529D0A3B5EC9C630E95652AF01E123AE29A34A8A5F7507F5BCF23D9E82B")
        throw new InvalidDataException("Use the pinned Windows OodleUE data library.");
OodleHelper.Initialize(decoder);
using var provider = new DefaultFileProvider(args[0], SearchOption.TopDirectoryOnly,
    new VersionContainer(EGame.GAME_UE5_4), StringComparer.OrdinalIgnoreCase);
provider.Initialize();
provider.Mount();
provider.MappingsContainer = new FileUsmapTypeMappingsProvider(args[1]);
provider.ReadScriptData = true;
using var reader = provider.Files["Sandfall/AssetRegistry.bin"].CreateReader();
var registry = new FAssetRegistryState(reader);
var list = registry.PreallocatedAssetDataBuffers
 .Where(a => a.AssetClass.Text.Contains("Blueprint") || a.AssetClass.Text == "World")
 .Select(a => a.PackageName.Text)
 .Where(p => p.StartsWith("/Game/") && !p.StartsWith("/Game/L10N/")).Distinct().OrderBy(n => n).ToArray();
// A focused rescan must never overwrite the whole-game evidence.
if (focus)
    list = list.Where(p => p.StartsWith("/Game/LevelTools/BP_jRPG_MapTeleportPoint",StringComparison.Ordinal)
        || p.StartsWith("/Game/UI/Widgets/InGame_Menu/Items/",StringComparison.Ordinal)
        || p.Split('/')[^1] is "BP_LevelExit" or "BP_FL_ManorDoorHelpers" or "BP_GPE_ManorPortal"
            or "BP_EventRoutingSystemComponent" or "BP_EnemyBattle_Luster"
            or "BP_jRPG_SavePointDialog" or "BP_CampManager" or "WBP_SavePointMenu" or "WBP_PauseMenu"
            or "WBP_GameMenu_v3" or "WBP_GM_MainMenuContainer" or "WBP_GM_TeamOverview3D_Page"
            or "BP_GameMenuScene" or "WBP_CommonActionBarContainer" or "FL_UIHelpers"
            or "BP_ItemInstance_Base" or "BP_ItemInstance_Inventory"
            or "BP_EnemyBattle_SireneHeart" or "BP_EnemyBattle_Eveque_AlphaParent"
            or "BP_LU_Stance_RandomDamageOnSwitch" or "BP_LU_Foretell_PropagationOnKill"
            or "BP_GameActionInstance_LoadLevel" or "BP_GameActionInstance_GoToCamp"
            or "BP_GameActionInstance_Cinematic" or "BP_CinematicSystem" or "FL_jRPG_CustomFunctionLibrary"
            or "BP_FunctionLibrary_ConditionCheckerHelpers" or "FL_GameActionHelpers").ToArray();
string dir = Path.Combine(output, focus ? "paths-focus" : "paths");
Directory.CreateDirectory(dir);
using var log = new StreamWriter(Path.Combine(dir, "hits.tsv")) { AutoFlush = true };
using var stat = new StreamWriter(Path.Combine(dir, "totals.tsv")) { AutoFlush = true };
using var flows = new StreamWriter(Path.Combine(dir, "flows.jsonl"));
var reviewed = new HashSet<string>(StringComparer.Ordinal)
{
    "/Game/jRPGTemplate/Blueprints/Components/AC_jRPG_BattleManager",
    "/Game/jRPGTemplate/Blueprints/Components/AC_jRPG_TargetingManager",
    "/Game/jRPGTemplate/Blueprints/Basics/BP_jRPG_Character_Battle_Base",
    "/Game/Gameplay/Battle/SkillCombos/BP_BattleSequenceTimeline",
    "/Game/Gameplay/Exploration/BP_InteractionSystem",
    "/Game/LevelTools/MovementZone/BP_GameActionTriggerZone",
    "/Game/Narrative/Dialogs/LevelsDialogs/SideLevels/CleasTower/BP_Dialog_Frame_CleasTower"
};
var guards = new HashSet<string>(StringComparer.Ordinal)
{
    "CanPlayerProcessInteraction", "OnInteract", "OnInteractionRequested", "OnInteractEnd",
    "ValidateTargetCandidates", "ConfirmTarget", "RequestActionExecution", "Try Activate Skill Combo",
    "GetBattleTimelineExpiringSoonest", "TryActivate", "OnSkillComboAction",
    "PreStopBattleSystems", "RollBattleRewards", "ReceiveBattleRewards", "OnBattleEndVictory"
};
var names = new System.Text.RegularExpressions.Regex(@"Map|(?:^|_)(?:Open|Change|Load|Unload|TravelTo)Level|ClientTravel|ServerTravel|TeleportToManor|StartBattle|BattleBeginTransition|BattleEndFlow|BattleFinished|StartEncounter|TriggerCinematic|StartLevelSequence|ExecuteGameAction|TriggerBattle|OpenMainMenu|ProcessVictoryEndFlow|ChangeAreaName", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
int errors = 0, files = 0, funcs = 0, unreadable = 0;
foreach (var name in list)
{
    var f = "Sandfall/Content/" + name[6..];
    bool world = provider.Files.ContainsKey(f + ".umap");
    f += world ? ".umap" : ".uasset";
    int count = 0, bad = 0;
    try
    {
        if (provider.LoadPackage(provider.Files[f]) is not CUE4Parse.UE4.Assets.IoPackage pkg) throw new InvalidOperationException("metadata");
        for (int i = 0; i < pkg.ExportMap.Length; i++)
        {
            if (!pkg.ExportMap[i].ClassIndex.IsScriptImport || pkg.ResolveObjectIndex(pkg.ExportMap[i].ClassIndex)?.Name.Text != "Function") continue;
            try
            {
                if (pkg.ExportsLazy[i].Value is not UFunction fn) throw new Exception("missing function");
                count++; funcs++;
                if (fn.ScriptBytecode == null) { bad++; continue; }
                var data = JObject.FromObject(fn);
                if (focus || reviewed.Contains(name))
                    flows.WriteLine(Newtonsoft.Json.JsonConvert.SerializeObject(new { package=name, function=fn.Name.ToString(), code=data["ScriptBytecode"] }));
                foreach (var n in data["ScriptBytecode"]?.OfType<JObject>() ?? [])
                {
                    foreach (var t in n.DescendantsAndSelf().OfType<JObject>())
                    {
                        if (t["Function"] is not JToken target) continue;
                        var call = (target as JObject)?["ObjectName"]?.ToString().TrimEnd('\'').Split(':').Last() ?? target.ToString();
                        if ((!names.IsMatch(call) && !guards.Contains(call)) || call.StartsWith("ExecuteUbergraph_")) continue;
                        log.WriteLine($"{name}\t{fn.Name}\t{n["StatementIndex"]}\t{call}\t{(target as JObject)?["ObjectPath"]}\t{t["Token"]}");
                    }
                }
            }
            catch (Exception) { bad++; }
        }
        stat.WriteLine($"{name}\t{world}\t{count}\t{bad}\tok");
    }
    catch (Exception e) { errors++; stat.WriteLine($"{name}\t{world}\t{count}\t{bad}\t{e.GetType().Name}"); }
    unreadable += bad;
    if (++files % 2000 == 0) Console.WriteLine($"{files}/{list.Length} processed, {funcs} functions, {errors} failed packages");
}
Console.WriteLine($"Total {files}/{list.Length} packages, {funcs} functions, {errors} failed packages");
if (errors != 0 || unreadable != 0 || files == 0 || funcs == 0)
    throw new InvalidDataException($"Incomplete scan. {unreadable} unreadable functions.");
