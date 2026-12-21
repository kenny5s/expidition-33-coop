using CUE4Parse.FileProvider;
using CUE4Parse.UE4.Versions;
using CUE4Parse.Compression;
using CUE4Parse.MappingsProvider.Usmap;
using CUE4Parse.UE4.AssetRegistry;
using CUE4Parse.UE4.Objects.UObject;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using System.Security.Cryptography;

// Read installed, unencrypted content only. Never enumerate ~mods or saved profiles.
if (args.Length < 3) throw new ArgumentException("Expected Steam Paks folder, mappings, and private cache folder");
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
var keyTypes = provider.MappingsContainer.MappingsForGame!.Enums["BattleSequenceKeyframeType"];
if (keyTypes[2] != "ACTIONEFFECT" || keyTypes[1] != "ACTIONEFFECT_AUTOCOMBO")
    throw new InvalidDataException("Battle key types changed. Review the timing decoder.");
provider.ReadScriptData = true;
using var reader = provider.Files["Sandfall/AssetRegistry.bin"].CreateReader();
var registry = new FAssetRegistryState(reader);
string[] tableNames = ["DT_PassiveEffects", "DT_PictosDefinitions", "DT_jRPG_Enemies", "DT_jRPG_CharacterDefinitions",
    "DT_WeaponDefinitions", "ST_MainCharacters_Skills", "ST_Enemies_Skills", "ST_Enemies_Name", "ST_Characters_Name",
    "ST_PassiveEffects", "ST_Buffs_StatusEffects", "DT_Balancing_BattleDifficultySettings",
    "DT_Balancing_EnemySkills", "DT_Balancing_MainCharacterSkills", "DT_Balancing_Luminas"];
string? Select(string type, string path)
{
    string name = Path.GetFileName(path);
    if (!path.StartsWith("/Game/") || path.StartsWith("/Game/L10N/")) return null;
    if (type == "UserDefinedEnum" && path.StartsWith("/Game/Gameplay/Lumina/Passives/") &&
        name is "Enum_StatusToApplyOnDodge" or "Enum_Buff") return "gear";
    if (type == "UserDefinedEnum" && path is "/Game/Gameplay/Battle/EDamageReason" or
        "/Game/Gameplay/Battle/Stains/EHealReason") return "gear";
    if (name is "DT_UniqueMechanic_Transform_Masks" or "E_Transform_Masks_Mechanic" or
        "BP_UniqueMechanic_TransformMasks_Component") return "wheel";
    if (name is "DT_jRPG_Items" or "DT_jRPG_Items_Composite" or "DT_ShapeshiftCaptureLootItems" or
        "E_PassiveEffectCategory" or "E_jRPG_StatType" or "ESkillType" or "E_jRPG_TargetingType" or
        "EAttackType" or "EElementalAffinity" or "ESkillElementOverride" || type == "BP_DataAsset_Item_Pictos_C") return "gear";
    if (tableNames.Contains(name)) return "tables";
    if (type is "BP_DataAsset_Skill_C" or "BP_DataAsset_SkillGraph_C") return "skills";
    bool enemies = path.StartsWith("/Game/Characters/Enemies/") || path.StartsWith("/Game/Characters/Gestrals/");
    if (type == "LevelSequence" && (enemies || path.Contains("/EpicBattleSequence/") || path.Contains("/BattleTurn/"))) return "sequences";
    if (type == "AnimMontage" && enemies) return "montages";
    if (type == "AnimSequence" && enemies) return "animations";
    if (type != "Blueprint") return null;
    // Cross-check consumers of passives that have no distinct graph of their own.
    if (name is "BP_PerfectionMechanicComponent" or "BP_BattleDamages" or
        "BP_UniqueMechanic_Foretell_Component" or "FL_ForetellHelpers" or "BP_GearSetManager" or
        "BP_PassiveEffectsSetManager" or "BP_QTEManager" or "BP_SkillState" or
        "BP_ItemInstance_Gear_Pictos" or "BP_BattleDamageBuilder" or "BP_StainHolderComponent" or
        "AC_jRPG_InventoryManager" or "BP_GradientGaugeSystem" or "BP_BattleHeal" or
        "FL_BattleHelpers") return "support";
    if (path.StartsWith("/Game/Gameplay/Inventory/ItemsBP/") && name.StartsWith("BP_BS_Item_") &&
        (path.Contains("/HealingTintBP/") || path.Contains("/ReviveTintBP/") || path.Contains("/EnergyTintBP/")))
        return "tints";
    if (path.Contains("/Gameplay/Lumina/") || path.Contains("/Gameplay/Buffs/")) return "passives";
    if (path.Contains("/Gameplay/Battle/Skills/") || path.Contains("/SkillDataComponents/")) return "actions";
    if (name is "Action_AddBuff" or "BP_jRPG_Character_Battle_Base" or "AC_jRPG_CharacterBattleStats" or "AC_jRPG_BattleManager" or
        "BP_jRPG_Enemy_Battle_Base" or "BP_EpicBattleSequenceActor" or "AC_jRPG_TargetingManager") return "engine";
    if (enemies && !name.StartsWith("ABP_")) return "actors";
    return null;
}
var selected = registry.PreallocatedAssetDataBuffers
    .Select(a => (path:a.PackageName.Text, group:Select(a.AssetClass.Text, a.PackageName.Text)))
    .Where(x=>x.group != null).Distinct().OrderBy(x=>x.path, StringComparer.Ordinal).GroupBy(x=>x.group)
    .OrderBy(batch => batch.Key is "actors" or "actions" or "engine" or "passives" ? 0 : 1);
Console.WriteLine($"{provider.Files.Count} indexed files. {provider.MountedVfs.Count} mounted containers.");
foreach (var batch in selected)
{
    if (args.Length > 3 && !args.Skip(3).Contains(batch.Key)) continue;
    var group = batch.Key!;
    int count=0, errors=0;
    string file = Path.Combine(output, group + ".jsonl");
    using (var writer = new StreamWriter(file + ".tmp"))
    {
        foreach (var (path, _) in batch)
        {
            try
            {
                string filename = "Sandfall/Content/" + path[6..] + ".uasset";
                var pkg = provider.LoadPackage(provider.Files[filename]);
                var items = new List<object>();
                foreach (var obj in pkg.GetExports())
                {
                    if (obj is UFunction fn)
                    {
                        if (group != "montages")
                            items.Add(Summary(JObject.FromObject(fn),group));
                        continue;
                    }
                    if (group == "sequences" && obj.ExportType is not ("MovieSceneEventTriggerSection" or
                        "MovieScene" or "MovieSceneSkeletalAnimationSection" or "MovieSceneSlomoSection" or "MovieSceneEventTrack" or
                        "MovieSceneByteTrack" or "MovieSceneByteSection" or "MovieSceneEventRepeaterSection" or "LevelSequence")) continue;
                    if (group is "actors" or "engine" or "actions" or "passives" or "tints" or "support" &&
                        obj.ExportType != "BlueprintGeneratedClass" && !obj.Name.StartsWith("Default__")) continue;
                    if (group=="montages" && obj.ExportType!="AnimMontage") continue;
                    if (group=="animations" && obj.ExportType!="AnimSequence") continue;
                    var item = JObject.FromObject(obj);
                    if (group is "sequences" or "montages" or "animations")
                    {
                        var props = item["Properties"] as JObject ?? new JObject();
                        string[] keep = ["PlaybackRange","TickResolution","DisplayRate","EventChannel","bIsActive","Range","ByteCurve","PropertyBinding",
                            "Sections","bIsEvalDisabled","Notifies","SequenceLength","RateScale","CompositeSections","SectionRange","FloatCurve","Params","TargetFrameRate"];
                        if (props["Params"] is JObject anim) anim.Remove("Weight");
                        items.Add(new {type=obj.ExportType,name=obj.Name,outer=item["Outer"]?["ObjectName"]?.ToString().TrimEnd('\'').Split('.').Last(),
                            fields=props.Properties().Where(p=>keep.Contains(p.Name)).ToDictionary(p=>p.Name,p=>p.Value)});
                    }
                    else if (group is "tables" or "skills" or "gear" ||
                             (group == "wheel" && obj.ExportType is "DataTable" or "UserDefinedEnum")) items.Add(item);
                    else
                    {
                        var props = item["Properties"] as JObject ?? new JObject();
                        items.Add(new {type=obj.ExportType,name=obj.Name,parent=item["Super"]?["ObjectPath"],
                            refs=Paths(props),fields=props.Properties().Where(p=>(group=="wheel" && p.Name=="MaskList") ||
                                (group=="passives" && p.Name is "Buff" or "StatusToInflict" or "Valid Reasons"
                                    or "NewCardMap" or "PercentHPx5ToPerfectionRank") ||
                                p.Value.Type is JTokenType.Integer or
                                JTokenType.Float or JTokenType.Boolean).ToDictionary(p=>p.Name,p=>p.Value)});
                    }
                }
                if (items.Count == 0) throw new InvalidDataException("No readable exports");
                writer.WriteLine(JsonConvert.SerializeObject(new {path,items}));
                count++;
            }
            catch(Exception ex)
            {
                errors++;
                writer.WriteLine(JsonConvert.SerializeObject(new {path,error=ex.Message[..Math.Min(240,ex.Message.Length)]}));
            }
        }
    }
    File.Move(file+".tmp",file,true);
    Console.WriteLine($"{group} • {count} packages, {errors} errors");
}

static string[] Paths(JObject root) => root.Descendants().OfType<JProperty>()
    .Where(p=>p.Name is "ObjectPath" or "AssetPathName" && p.Value.Type==JTokenType.String)
    .Select(p=>p.Value.ToString().Split('.')[0]).Where(v=>v.StartsWith("/Game/")).Distinct().ToArray();

// Keep data-flow metadata without exporting executable scripts. Unknown
// expressions keep a typed hole, never a default numeric or boolean value.
static object[] Operand(JToken? x, int depth = 0)
{
    if (x is not JObject o || depth >= 24) return ["unknown"];
    string kind = (string?)o["Token"] ?? "";
    object[] Child(string field) => Operand(o[field], depth + 1);
    string Property(string key) =>
        (string?)((o[key] as JObject)?["Property"] as JObject)?["Name"] ?? "";
    switch (kind)
    {
        case "EX_LocalVariable": return ["local", Property("Variable")];
        case "EX_LocalOutVariable": return ["out", Property("Variable")];
        case "EX_InstanceVariable": return ["field", Property("Variable")];
        case "EX_Self": return ["self"];
        case "EX_True": return ["bool", true];
        case "EX_False": return ["bool", false];
        case "EX_IntZero": return ["int", 0];
        case "EX_IntOne": return ["int", 1];
        case "EX_IntConst": case "EX_IntConstByte": case "EX_ByteConst":
            if (o["Value"]?.Type == JTokenType.Integer) return ["int", (long)o["Value"]!];
            break;
        case "EX_FloatConst": case "EX_DoubleConst":
            if (o["Value"]?.Type is JTokenType.Integer or JTokenType.Float)
                return ["decimal", o["Value"]!.ToString(Formatting.None)];
            break;
        case "EX_NameConst": return ["name", (string?)o["Value"] ?? ""];
        case "EX_ObjectConst":
            if ((string?)(o["Value"] as JObject)?["ObjectName"] is string obj && obj.StartsWith("DataTable'"))
                return ["table", obj[10..].TrimEnd('\'')];
            break;
        case "EX_Context": case "EX_Context_FailSilent":
            return ["context", Child("ObjectExpression"), Child("ContextExpression")];
        case "EX_StructMemberContext":
            return ["member", Property("Property"), Child("StructExpression")];
        case "EX_Let": case "EX_LetBool": case "EX_LetObj":
            return ["assign", Child("Variable"), Child("Expression")];
        case "EX_LetValueOnPersistentFrame":
            return ["persistent", Property("DestinationProperty"), Child("AssignmentExpression")];
        case "EX_JumpIfNot": case "EX_PopExecutionFlowIfNot":
            return ["guard", Child("BooleanExpression")];
        case "EX_CallMath": case "EX_FinalFunction": case "EX_LocalFinalFunction":
        case "EX_VirtualFunction": case "EX_LocalVirtualFunction":
            if (o["Function"] is JToken f && o["Parameters"] is JArray args)
            {
                string name = (f as JObject)?["ObjectName"]?.ToString().TrimEnd('\'').Split(':').Last() ?? f.ToString();
                return ["call", name, args.Select(p => Operand(p, depth + 1)).ToArray()];
            }
            break;
    }
    return ["unknown", kind];
}

static object Summary(JObject fn, string group)
{
    var steps = new List<object>();
    var operands = new Dictionary<string,object[]>();
    var facts = new Dictionary<string,object>();
    foreach (var node in fn["ScriptBytecode"]?.OfType<JObject>() ?? [])
    {
        var calls=new List<string>();
        var keys=new List<string>();
        int? entry=null;
        foreach(var t in node.DescendantsAndSelf().OfType<JObject>())
        {
            if (t["Function"] is JToken f)
            {
                string called = (f as JObject)?["ObjectName"]?.ToString().TrimEnd('\'').Split(':').Last() ?? f.ToString();
                calls.Add(called);
                if (called.StartsWith("ExecuteUbergraph_") && t["Parameters"]?.First?["Value"]?.Type==JTokenType.Integer)
                    entry=(int?)t["Parameters"]?.First?["Value"];
            }
            // Latent nodes resume the event graph at an explicit continuation.
            if (t["Token"]?.ToString()=="EX_StructConst" &&
                t["Struct"]?["ObjectName"]?.ToString()=="Class'LatentActionInfo'" &&
                t["Properties"] is JArray latent && latent.Count>=3 &&
                latent[0]?["Token"]?.ToString()=="EX_SkipOffsetConst" &&
                latent[2]?["Value"]?.ToString() is string graph && graph.StartsWith("ExecuteUbergraph_"))
            {
                calls.Add(graph);
                entry=(int?)latent[0]?["Value"];
            }
            if (t["Token"]?.ToString() is "EX_NameConst" or "EX_StringConst" or "EX_UnicodeStringConst"
                && t["Value"]?.Type==JTokenType.String && t["Value"]!.ToString().Length<=180)
                keys.Add(t["Value"]!.ToString());
        }
        var refs=Paths(node).Where(p=>p!=fn["Outer"]?["ObjectPath"]?.ToString().Split('.')[0]).ToArray();
        string kind = node["Token"]!.ToString()[3..];
        if (group is "actors" or "actions" or "engine" or "passives" or "tints" or "wheel" or "support")
        {
            var expression = Operand(node);
            if ((string)expression[0] != "unknown")
                operands.Add(node["StatementIndex"]!.ToString(), expression);
        }
        if (group == "passives" && kind == "SetArray")
        {
            var values = (node["Elements"] as JArray)?.Select(v => Operand(v)).ToArray();
            facts[node["StatementIndex"]!.ToString()] = new { values };
        }
        if (group == "passives" && node.SelectTokens("$..Cases").OfType<JArray>().Any())
        {
            var switches = node.Descendants().OfType<JObject>()
                .Where(t => (string?)t["Token"] == "EX_SwitchValue")
                .Select(t => new { index = Operand(t["IndexTerm"]),
                    arms = ((JArray)t["Cases"]!).Select(c => new { test = Operand(c["CaseIndexValueTerm"]),
                        value = Operand(c["CaseTerm"]) }).ToArray(), fallback = Operand(t["DefaultTerm"]) }).ToArray();
            if (switches.Length != 0) facts[node["StatementIndex"]!.ToString()] = new { switches };
        }
        if (group is "passives" or "engine" or "support" &&
            kind is "BindDelegate" or "AddMulticastDelegate" or "CallMulticastDelegate" or "RemoveMulticastDelegate")
        {
            // Keep the callback and its binding target distinct from ordinary calls.
            var fields = node.DescendantsAndSelf().OfType<JObject>()
                .Where(t => t["Property"] is JObject)
                .Select(t => t["Property"]?["Name"]?.ToString()).OfType<string>().ToArray();
            string? callback = node["FunctionName"] is JObject reference
                ? reference["ObjectName"]?.ToString().TrimEnd('\'').Split(':').Last()
                : node["FunctionName"]?.ToString();
            facts[node["StatementIndex"]!.ToString()] = new { callback, fields };
        }
        if (group == "actors" && ActionFact(node,kind,calls) is { } fact)
            facts[node["StatementIndex"]!.ToString()]=fact;
        steps.Add(new object?[]{node["StatementIndex"],kind,node["CodeOffset"]??node["PushingAddress"],entry,calls,keys,refs});
    }
    return new {type="Function",name=fn["Name"],steps,facts,operands};
}

// Resolve an event index only when the parameter, comparison and conditional
// jump refer to the same variables. Leave other expressions for both branches.
static object? ActionFact(JObject node,string kind,List<string> calls)
{
    static string? Local(JToken? expr) => expr is JObject obj && (string?)obj["Token"]=="EX_LocalVariable"
        ? (string?)obj["Variable"]?["Property"]?["Name"] : null;
    if (kind=="LetValueOnPersistentFrame" && Local(node["AssignmentExpression"])=="ActionEffectIndex")
        return new {index=(string?)node["DestinationProperty"]?["Property"]?["Name"]};
    if (kind=="LetBool" && calls.Count==1 && calls[0] is "NotEqual_IntInt" or "EqualEqual_IntInt"
        && node["Expression"]?["Parameters"] is JArray { Count:2 } p && Local(p[0]) is string operand
        && Local(node["Variable"]) is string result && p[1]?["Token"]?.ToString() is "EX_IntConst" or "EX_IntConstByte"
        && p[1]?["Value"]?.Type==JTokenType.Integer)
        return new {operand,result,literal=(int)p[1]!["Value"]!,equal=calls[0]=="EqualEqual_IntInt"};
    if (kind=="JumpIfNot" && Local(node["BooleanExpression"]) is string test)
        return new {test};
    if (kind=="BindDelegate" && Local(node["Delegate"]) is string slot)
        return new {slot,handler=(string?)node["ObjectTerm"]?["Token"]=="EX_Self" ? (string?)node["FunctionName"] : null};
    if (calls.Contains("BindActionEffectEvent"))
    {
        var bind=node.DescendantsAndSelf().OfType<JObject>().FirstOrDefault(x=>
            x["Function"]?.ToString().Contains("BindActionEffectEvent")==true && x["Parameters"] is JArray);
        var arg=bind?["Parameters"]?.First;
        return new {use=Local(arg),direct=(string?)arg?["Token"]=="EX_InstanceDelegate" ? (string?)arg["FunctionName"] : null};
    }
    return null;
}
