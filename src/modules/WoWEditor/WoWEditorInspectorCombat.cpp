#include "WoWEditorInspector.h"
#include "Creature.h"
#include "DB2Stores.h"
#include "Map.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "SmartEnum.h"
#include "StringFormat.h"
#include "World.h"
#include <algorithm>
#include <cmath>
#include <limits>

namespace WoWEditor::Inspector
{
namespace
{
struct CreatureRates : private Creature
{
    using Creature::GetHealthMod;
};

struct LevelContext
{
    LevelRange Range;
    int32 ContentTuning;
    std::string_view Source;
};

std::optional<LevelContext> ResolveLevels(Map const* map, uint32 areaId, CreatureTemplate const& creature, CreatureDifficulty const& difficulty)
{
    auto clampLevel = [](int32 level) -> unsigned { return std::clamp<int32>(level, 1, STRONG_MAX_LEVEL); };
    if (auto const* levels = sObjectMgr->GetCreatureClassicLevel(creature.Entry))
        return LevelContext{ { clampLevel(levels->first), clampLevel(levels->second), true }, 0, "Classic template range" };

    int32 contentTuning = difficulty.ContentTuningID;
    std::string_view source = "Template difficulty ContentTuning";
    if (!contentTuning && creature.type != CREATURE_TYPE_CRITTER)
    {
        if (!map)
            return std::nullopt;
        if (MapDifficultyEntry const* mapDifficulty = map->GetMapDifficulty(); mapDifficulty && mapDifficulty->ContentTuningID)
        {
            contentTuning = mapDifficulty->ContentTuningID;
            source = "Map difficulty ContentTuning";
        }
        else
        {
            for (AreaTableEntry const* area = sAreaTableStore.LookupEntry(areaId); area; area = sAreaTableStore.LookupEntry(area->ParentAreaID))
            {
                if (!area->ContentTuningID)
                    continue;
                contentTuning = area->ContentTuningID;
                source = "Area ContentTuning";
                break;
            }
        }
    }

    if (!contentTuning)
        return LevelContext{ { 1, 1, false }, 0, "Fresh-spawn fallback (no ContentTuning)" };

    Optional<ContentTuningLevels> const tuning = sDB2Manager.GetContentTuningData(contentTuning, {});
    // SelectLevel uses ScalingLevelMax plus the rolled difficulty delta for an unscaled spawn.
    int32 const base = tuning ? tuning->MaxLevel : 0;
    auto const [minDelta, maxDelta] = std::minmax(difficulty.DeltaLevelMin, difficulty.DeltaLevelMax);
    if (!tuning)
        source = "Fresh-spawn fallback (missing ContentTuning)";
    return LevelContext{ { clampLevel(base + minDelta), clampLevel(base + maxDelta), false }, contentTuning, source };
}

struct Hit
{
    float Minimum;
    float Maximum;

    Hit Scale(float factor) const { return { Minimum * factor, Maximum * factor }; }
};

struct Range
{
    double Minimum = std::numeric_limits<double>::infinity();
    double Maximum = -std::numeric_limits<double>::infinity();

    void Add(double value)
    {
        if (std::isfinite(value))
        {
            Minimum = std::min(Minimum, value);
            Maximum = std::max(Maximum, value);
        }
    }

    void Add(Hit hit)
    {
        Add(hit.Minimum);
        Add(hit.Maximum);
    }

    std::string Format(int decimals = 0) const
    {
        if (Minimum > Maximum)
            return "Unavailable";
        std::string min = Trinity::StringFormat("{:.{}f}", Minimum, decimals);
        std::string const max = Trinity::StringFormat("{:.{}f}", Maximum, decimals);
        return min == max ? min : min + " – " + max;
    }
};

Hit RandomHit(float average, float spread)
{
    float const variance = average * spread;
    return { average - variance, average + variance };
}

struct PowerContext
{
    Powers Initial;
    Powers Displayed;
};

PowerTypeEntry const* GetNpcPower(int32 type)
{
    if (type < 0 || type >= MAX_POWERS)
        return nullptr;
    PowerTypeEntry const* power = sDB2Manager.GetPowerTypeEntry(Powers(type));
    return power && power->GetFlags().HasFlag(PowerTypeFlags::IsUsedByNPCs) ? power : nullptr;
}

PowerContext ResolvePower(CreatureTemplate const& creature)
{
    Powers initial = POWER_MANA;
    if (ChrClassesEntry const* unitClass = sChrClassesStore.LookupEntry(creature.unit_class))
        if (GetNpcPower(unitClass->DisplayPower))
            initial = Powers(unitClass->DisplayPower);

    Powers displayed = initial;
    if (VehicleEntry const* vehicle = sVehicleStore.LookupEntry(creature.VehicleId))
        if (PowerDisplayEntry const* display = sPowerDisplayStore.LookupEntry(vehicle->PowerDisplayID[0]))
            if (GetNpcPower(display->ActualType))
                displayed = Powers(display->ActualType);

    return { initial, displayed };
}

float ClassicHealthBoost(uint8 level, Map const* map)
{
    uint32 const from = sWorld->getIntConfig(CONFIG_CLASSIC_CREATURE_HEALTH_RAISE_FROM_LEVEL);
    uint32 const percent = sWorld->getIntConfig(CONFIG_CLASSIC_CREATURE_HEALTH_RAISE_AT_60_PCT);
    if (percent && level > from && from < 60 && (!map || !map->IsRaid() || sWorld->getBoolConfig(CONFIG_CLASSIC_CREATURE_HEALTH_RAIDS)))
        return 1.0f + float(percent) / 100.0f * float(std::min<uint32>(level, 60) - from) / float(60 - from);
    return 1.0f;
}

struct CombatRanges
{
    Range Health, Armor, Power, Melee, OffHand, Ranged, AttackPower, RangedAttackPower;
    Range ClassicHealthScale;
    bool UsedClassic = false;
    bool UsedExpected = false;
    bool UsedForeverHealth = false;
    bool UsedVanillaHealth = false;
};

void AddLevelStats(CombatRanges& ranges, uint8 level, Map const* map, CreatureTemplate const& creature, CreatureDifficulty const& difficulty,
    int32 contentTuning, ClassicCreatureStats const* classic, ObjectMgr::CreatureClassicMelee const* classicMelee,
    uint32 meleeMs, uint32 rangedMs, PowerContext power)
{
    auto const* classStats = CreatureBaseStats::GetBaseStats(level, creature.unit_class);
    ranges.AttackPower.Add(classStats->AttackPower);
    ranges.RangedAttackPower.Add(classStats->RangedAttackPower);

    auto const* classicClass = classic ? sObjectMgr->GetCreatureClassicClassLevelStats(level, creature.unit_class) : nullptr;
    float const healthRate = CreatureRates::GetHealthMod(creature.Classification);
    double mana = classStats->BaseMana;
    Hit melee;
    Hit offHand;
    Hit ranged;

    if (classicClass)
    {
        ranges.UsedClassic = true;
        bool const foreverHealth = sWorld->getBoolConfig(CONFIG_CLASSIC_FOREVER_CREATURE_HEALTH) && classicClass->HealthForever;
        ranges.UsedForeverHealth |= foreverHealth;
        ranges.UsedVanillaHealth |= !foreverHealth;
        uint32 const baseHealth = foreverHealth ? classicClass->HealthForever : classicClass->Health;
        float const boost = ClassicHealthBoost(level, map);
        ranges.ClassicHealthScale.Add(boost);
        ranges.Health.Add(std::max(1.0f, std::round(healthRate * baseHealth * classic->HealthMultiplier * boost)));
        ranges.Armor.Add(std::trunc(classicClass->Armor * classic->ArmorMultiplier));
        mana = std::round(classicClass->Mana * classic->ManaMultiplier);
        float const damageRate = Creature::GetDamageMod(creature.Classification);
        melee = RandomHit(classicClass->MeleeDamage * classic->DamageMultiplier * damageRate, classic->DamageVariance);
        offHand = melee.Scale(0.5f);
        ranged = RandomHit(classicClass->RangedDamage * classic->DamageMultiplier * damageRate, classic->DamageVariance);
    }
    else
    {
        ranges.UsedExpected = true;
        auto expected = [&](ExpectedStatType stat)
        {
            return sDB2Manager.EvaluateExpectedStat(stat, level, difficulty.GetHealthScalingExpansion(), contentTuning, Classes(creature.unit_class), 0);
        };
        double const baseHealth = std::ceil(double(expected(ExpectedStatType::CreatureHealth)) * difficulty.HealthModifier);
        ranges.Health.Add(std::trunc(float(baseHealth) * healthRate));
        ranges.Armor.Add(std::trunc(expected(ExpectedStatType::CreatureArmor) * difficulty.ArmorModifier));

        float const baseDamage = expected(ExpectedStatType::CreatureAutoAttackDps);
        Hit const baseHit = { baseDamage * 0.86f, baseDamage * 1.14f };
        // A missing class-level row uses ExpectedStats, but a Classic template still uses per-hit rules.
        melee = classic ? baseHit : baseHit.Scale(difficulty.DamageModifier).Scale(float(meleeMs) / 1000.0f);
        offHand = melee;
        ranged = classic ? baseHit : baseHit.Scale(difficulty.DamageModifier).Scale(float(rangedMs) / 1000.0f);
    }

    if (classicMelee && classicMelee->DamageMax > 0.0f)
    {
        melee = { classicMelee->DamageMin, classicMelee->DamageMax };
        offHand = melee;
    }
    ranges.Melee.Add(melee);
    ranges.OffHand.Add(offHand.Scale(0.5f));
    ranges.Ranged.Add(ranged);

    PowerTypeEntry const* powerData = GetNpcPower(power.Displayed);
    double const basePower = power.Displayed == POWER_MANA ? mana
        : powerData && power.Displayed != POWER_HAPPINESS ? powerData->MaxBasePower : 0;
    float const powerScale = !classicClass && power.Initial == power.Displayed ? difficulty.ManaModifier : 1.0f;
    ranges.Power.Add(std::round(float(basePower) * powerScale));
}
}

std::optional<LevelRange> GetTemplateLevelRange(Player const& player, CreatureTemplate const& creature)
{
    Map const* map = player.FindMap();
    auto const context = ResolveLevels(map, player.GetAreaId(), creature, *creature.GetDifficulty(map ? map->GetDifficultyID() : DIFFICULTY_NONE));
    if (context)
        return context->Range;
    return std::nullopt;
}

void AddCombatRows(Rows& rows, Player const& player, CreatureTemplate const& creature)
{
    rows.emplace_back("Context", "Unbuffed ordinary spawn in your current map and area.");
    Map const* map = player.FindMap();
    Difficulty const mapDifficulty = map ? map->GetDifficultyID() : DIFFICULTY_NONE;
    auto const& difficulty = *creature.GetDifficulty(mapDifficulty);
    auto const levels = ResolveLevels(map, player.GetAreaId(), creature, difficulty);
    if (levels)
    {
        LevelRange const& range = levels->Range;
        rows.emplace_back("Spawn level", range.Minimum == range.Maximum ? std::to_string(range.Minimum)
            : Trinity::StringFormat("{} – {}", range.Minimum, range.Maximum));
        rows.emplace_back("Level source", levels->Source);
        if (levels->ContentTuning)
            rows.emplace_back("ContentTuning ID", std::to_string(levels->ContentTuning));
    }
    else
        rows.emplace_back("Spawn level", "Unavailable without map context");

    auto const* classic = sObjectMgr->GetCreatureClassicStats(creature.Entry);
    auto const* classicMelee = sObjectMgr->GetCreatureClassicMelee(creature.Entry);
    uint32 const meleeMs = classicMelee && classicMelee->AttackMs ? classicMelee->AttackMs : creature.BaseAttackTime;
    uint32 const rangedMs = classicMelee && classicMelee->RangedAttackMs ? classicMelee->RangedAttackMs : creature.RangeAttackTime;
    auto const power = ResolvePower(creature);
    std::string const powerName = EnumUtils::ToString(power.Displayed).Title;
    rows.emplace_back("Power type", powerName);

    bool const tableHit = classicMelee && classicMelee->DamageMax > 0.0f;
    bool const dualWield = (creature.flags_extra & CREATURE_FLAG_EXTRA_USE_OFFHAND_ATTACK) != 0;
    if (levels)
    {
        CombatRanges ranges;
        for (unsigned level = levels->Range.Minimum; level <= levels->Range.Maximum; ++level)
            AddLevelStats(ranges, uint8(level), map, creature, difficulty, levels->ContentTuning, classic, classicMelee, meleeMs, rangedMs, power);

        rows.emplace_back("Health", ranges.Health.Format());
        rows.emplace_back("Armor", ranges.Armor.Format());
        rows.emplace_back(power.Displayed == POWER_MANA ? "Max mana" : "Max power (raw)", ranges.Power.Format());
        rows.emplace_back("Melee per hit", ranges.Melee.Format(2));
        if (dualWield)
            rows.emplace_back("Off-hand per hit", ranges.OffHand.Format(2));
        rows.emplace_back("Ranged per hit", ranges.Ranged.Format(2));
        rows.emplace_back("Melee attack power", ranges.AttackPower.Format());
        rows.emplace_back("Ranged attack power", ranges.RangedAttackPower.Format());
        rows.emplace_back("Stat source", ranges.UsedClassic && ranges.UsedExpected ? "Classic and DB2 fallback (varies by level)"
            : ranges.UsedClassic ? "Classic class/level and template stats" : "DB2 ExpectedStats and class/level stats");
        if (ranges.UsedClassic)
        {
            rows.emplace_back("Classic health curve", ranges.UsedForeverHealth && ranges.UsedVanillaHealth ? "Forever and original fallback"
                : ranges.UsedForeverHealth ? "Forever" : "Original Classic");
            rows.emplace_back("Classic health boost", ranges.ClassicHealthScale.Format(2) + "x");
            rows.emplace_back("Classic multipliers", Trinity::StringFormat("Health {:.2f}x, mana {:.2f}x, armor {:.2f}x, damage {:.2f}x",
                classic->HealthMultiplier, classic->ManaMultiplier, classic->ArmorMultiplier, classic->DamageMultiplier));
            rows.emplace_back("Classic hit spread", Trinity::StringFormat("±{:.1f}% (formula)", classic->DamageVariance * 100.0f));
        }
        if (ranges.UsedExpected)
        {
            rows.emplace_back("Difficulty values", Trinity::StringFormat("Health {:.2f}x, power {:.2f}x, armor {:.2f}x, damage {:.2f}x",
                difficulty.HealthModifier, difficulty.ManaModifier, difficulty.ArmorModifier, difficulty.DamageModifier));
            rows.emplace_back("DB2 hit spread", classic ? "±14% per hit on Classic stat fallback" : "±14% before swing time and difficulty scaling");
        }
        rows.emplace_back("Health rate", Trinity::StringFormat("{:.2f}x", CreatureRates::GetHealthMod(creature.Classification)));
        if (ranges.UsedClassic)
            rows.emplace_back("Classic damage rate", Trinity::StringFormat("{:.2f}x (formula)", Creature::GetDamageMod(creature.Classification)));
    }

    rows.emplace_back("Melee swing", Trinity::StringFormat("{:.2f} sec{}", meleeMs / 1000.0f, classicMelee && classicMelee->AttackMs ? " (Classic)" : ""));
    rows.emplace_back("Ranged swing", Trinity::StringFormat("{:.2f} sec{}", rangedMs / 1000.0f, classicMelee && classicMelee->RangedAttackMs ? " (Classic)" : ""));
    rows.emplace_back("Melee school", creature.dmgschool < MAX_SPELL_SCHOOL ? EnumUtils::ToString(SpellSchools(creature.dmgschool)).Title : "Unknown");
    rows.emplace_back("Melee source", tableHit ? "Classic hit table (spawn-specific level overrides use formulas)" : "Level-based formula");
    rows.emplace_back("In actual combat", "Spawn overrides, target scaling, auras, scripts and mitigation can change these values.");
}
}
