#include "WoWEditorInspector.h"
#include "WoWEditorStats.h"
#include "Creature.h"
#include "DB2Stores.h"
#include "Map.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "SmartEnum.h"
#include "StringFormat.h"
#include <algorithm>
#include <charconv>
#include <cmath>
#include <limits>

namespace WoWEditor
{
namespace
{
using Inspector::LevelRange;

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

std::optional<LevelContext> ResolveLevels(Map const* map, uint32 areaId, CreatureTemplate const& creature, CreatureDifficulty const& difficulty,
    Stats::Overrides const& overrides = {})
{
    auto const levels = Creature::ResolveSpawnLevelRange(map, areaId, creature, difficulty, overrides);
    if (!levels)
        return std::nullopt;
    return LevelContext{ { levels->Minimum, levels->Maximum, levels->IsFixedPerSpawn }, levels->ContentTuningID, levels->Source };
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

struct StatContext
{
    Map const* Location;
    CreatureTemplate const& Template;
    CreatureDifficulty const& Difficulty;
    int32 ContentTuning;
    ClassicCreatureStats const* Classic;
    PowerContext Power;

    float Expected(ExpectedStatType stat, uint8 level) const
    {
        return sDB2Manager.EvaluateExpectedStat(stat, level, Difficulty.GetHealthScalingExpansion(), ContentTuning, Classes(Template.unit_class), 0);
    }
};

struct BaseValues
{
    CreatureBaseStats const* ClassStats;
    ClassicCreatureClassLevelStats const* ClassicClass;
    float ClassicBoost = 1.0f;
    bool ForeverHealth = false;
    std::optional<uint32> Health;
    std::optional<uint32> Armor;
    std::optional<uint32> Power;
};

std::optional<uint32> CheckedStat(double value, uint32 maximum)
{
    if (!std::isfinite(value) || value < 0.0 || value > maximum)
        return std::nullopt;
    return static_cast<uint32>(value);
}

BaseValues CalculateBaseValues(uint8 level, StatContext const& context)
{
    uint8 const unitClass = static_cast<uint8>(context.Template.unit_class);
    BaseValues values{};
    values.ClassStats = CreatureBaseStats::GetBaseStats(level, unitClass);
    values.ClassicClass = context.Classic ? sObjectMgr->GetCreatureClassicClassLevelStats(level, unitClass) : nullptr;

    Creature::NaturalSpawnStats const natural = Creature::GetNaturalSpawnStats(context.Template, context.Difficulty, level,
        context.ContentTuning, context.Location);
    values.ForeverHealth = natural.UsedForeverHealth;
    values.ClassicBoost = natural.ClassicHealthBoost;

    constexpr uint32 MaxHealth = std::numeric_limits<uint32>::max();
    constexpr uint32 MaxSignedStat = std::numeric_limits<int32>::max();
    values.Health = CheckedStat(natural.Health, MaxHealth);
    if (values.Health && !*values.Health)
        values.Health = 1; // Unit::SetMaxHealth clamps an otherwise empty maximum.
    values.Armor = CheckedStat(std::trunc(natural.Armor), MaxSignedStat);

    Powers const power = context.Power.Displayed;
    PowerTypeEntry const* powerData = sDB2Manager.GetPowerTypeEntry(power);
    double basePower = 0;
    if (!powerData || powerData->GetFlags().HasFlag(PowerTypeFlags::IsUsedByNPCs))
    {
        if (power == POWER_MANA)
        {
            if (!CheckedStat(natural.Mana, MaxHealth))
                return values;
            basePower = natural.Mana;
        }
        else if (powerData && power != POWER_HAPPINESS)
            basePower = powerData->MaxBasePower;
    }

    float const powerScale = context.Power.Initial == power ? natural.ManaModifier : 1.0f;
    values.Power = CheckedStat(std::round(float(basePower) * powerScale), MaxSignedStat);
    return values;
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

void AddLevelStats(CombatRanges& ranges, uint8 level, StatContext const& context,
    ObjectMgr::CreatureClassicMelee const* classicMelee, uint32 meleeMs, uint32 rangedMs)
{
    BaseValues const values = CalculateBaseValues(level, context);
    ranges.AttackPower.Add(values.ClassStats->AttackPower);
    ranges.RangedAttackPower.Add(values.ClassStats->RangedAttackPower);
    if (values.Health)
        ranges.Health.Add(*values.Health);
    if (values.Armor)
        ranges.Armor.Add(*values.Armor);
    if (values.Power)
        ranges.Power.Add(*values.Power);

    auto const* classic = context.Classic;
    auto const [meleeMin, meleeMax] = Creature::GetUnbuffedMeleeDamage(context.Template, context.Difficulty, level,
        context.ContentTuning, true, meleeMs);
    Hit const melee{ meleeMin, meleeMax };
    bool const tableHit = classicMelee && classicMelee->DamageMax > 0.0f;
    Hit const offHand = melee.Scale(values.ClassicClass && !tableHit ? 0.25f : 0.5f);
    Hit ranged;

    if (auto const* classicClass = values.ClassicClass)
    {
        ranges.UsedClassic = true;
        ranges.UsedForeverHealth |= values.ForeverHealth;
        ranges.UsedVanillaHealth |= !values.ForeverHealth;
        ranges.ClassicHealthScale.Add(values.ClassicBoost);
        float const damageRate = Creature::GetDamageMod(context.Template.Classification);
        ranged = RandomHit(classicClass->RangedDamage * classic->DamageMultiplier * damageRate, classic->DamageVariance);
    }
    else
    {
        ranges.UsedExpected = true;
        float const baseDamage = context.Expected(ExpectedStatType::CreatureAutoAttackDps, level);
        Hit const baseHit = { baseDamage * 0.86f, baseDamage * 1.14f };
        // A missing class-level row uses ExpectedStats, but a Classic template still uses per-hit rules.
        ranged = classic ? baseHit : baseHit.Scale(context.Difficulty.DamageModifier).Scale(float(rangedMs) / 1000.0f);
    }
    ranges.Melee.Add(melee);
    ranges.OffHand.Add(offHand);
    ranges.Ranged.Add(ranged);
}

struct StatBounds
{
    void Add(std::optional<uint32> value)
    {
        if (!value)
        {
            Complete = false;
            return;
        }
        Values.Minimum = std::min(Values.Minimum, *value);
        Values.Maximum = std::max(Values.Maximum, *value);
    }

    std::optional<Stats::Range> Get() const
    {
        if (!Complete || Values.Minimum > Values.Maximum)
            return std::nullopt;
        return Values;
    }

    Stats::Range Values{ std::numeric_limits<uint32>::max(), 0 };
    bool Complete = true;
};

std::optional<uint32> ParseUInt(std::string_view text)
{
    if (text.empty())
        return std::nullopt;
    uint32 value;
    auto const [end, error] = std::from_chars(text.data(), text.data() + text.size(), value);
    if (error != std::errc{} || end != text.data() + text.size())
        return std::nullopt;
    return value;
}

std::optional<uint32> HitHundredths(float damage)
{
    if (!std::isfinite(damage))
        return std::nullopt;
    // The swing roll clamps negative damage to zero. Keep fractional endpoints for editing.
    return CheckedStat(std::round(100.0 * std::max(0.0, double(damage))), std::numeric_limits<uint32>::max());
}
}

namespace Inspector
{
CatalogReply ReadCombatDefaults(Player const& player, std::string_view arguments, bool editablePermission)
{
    std::size_t const entryEnd = arguments.find('|');
    if (entryEnd == std::string_view::npos)
        return { false, "BAD_REQUEST" };
    std::optional<uint32> const entry = ParseUInt(arguments.substr(0, entryEnd));
    arguments.remove_prefix(entryEnd + 1);
    std::size_t const levelEnd = arguments.find('|');
    if (!entry || !*entry || levelEnd == std::string_view::npos)
        return { false, "BAD_REQUEST" };

    std::string_view const levelText = arguments.substr(0, levelEnd);
    std::string_view const attackTimeText = arguments.substr(levelEnd + 1);
    std::optional<uint32> const level = ParseUInt(levelText);
    std::optional<uint32> const attackTime = ParseUInt(attackTimeText);
    if ((!level && levelText != "-") || (!attackTime && attackTimeText != "-"))
        return { false, "BAD_REQUEST" };
    if (level && (!*level || *level > Stats::Overrides::MaxLevel))
        return { false, "INVALID_LEVEL" };
    Stats::Overrides speedOverride;
    speedOverride.MeleeAttackTimeMs = attackTime;
    if (!speedOverride.IsValidMeleeAttackTime())
        return { false, "INVALID_ATTACK_SPEED" };

    CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(*entry);
    if (!creature)
        return { false, "NOT_FOUND" };

    Map const* map = player.FindMap();
    auto const& difficulty = *creature->GetDifficulty(map ? map->GetDifficultyID() : DIFFICULTY_NONE);
    Stats::Overrides levelOverride;
    levelOverride.Level = level;
    auto const levels = ResolveLevels(map, player.GetAreaId(), *creature, difficulty, levelOverride);
    uint32 const naturalAttackTime = Creature::GetDefaultMeleeAttackTime(*creature);
    uint32 const effectiveAttackTime = attackTime.value_or(naturalAttackTime);
    StatBounds hits;
    if (levels)
        for (unsigned current = levels->Range.Minimum; current <= levels->Range.Maximum; ++current)
        {
            auto const [minimum, maximum] = Creature::GetUnbuffedMeleeDamage(*creature, difficulty, static_cast<uint8>(current),
                levels->ContentTuning, !level, effectiveAttackTime);
            hits.Add(HitHundredths(minimum));
            hits.Add(HitHundredths(maximum));
        }
    auto const damage = hits.Get();
    bool const editable = editablePermission && map && sObjectMgr->HasCreatureSpawnMeleeOverrideColumns();
    return { true, Trinity::StringFormat("{}|{}|{}|{}|{}", *entry,
        damage ? std::to_string(damage->Minimum) : "-", damage ? std::to_string(damage->Maximum) : "-",
        naturalAttackTime, editable ? 1 : 0) };
}

CatalogReply ReadCombatRange(Player const& player, uint32 entry, Stats::Overrides const& levelAndAttackTime,
    std::optional<uint32> sample, uint32 areaId, bool editablePermission)
{
    if (std::string_view const error = Stats::Validate(levelAndAttackTime); !error.empty())
        return { false, std::string(error) };

    CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(entry);
    if (!creature)
        return { false, "NOT_FOUND" };

    Map const* map = player.FindMap();
    auto const& difficulty = *creature->GetDifficulty(map ? map->GetDifficultyID() : DIFFICULTY_NONE);
    auto const levels = ResolveLevels(map, areaId, *creature, difficulty, levelAndAttackTime);
    if (!levels)
        return { false, "STATS_UNAVAILABLE" };

    uint32 const naturalAttackTime = Creature::GetDefaultMeleeAttackTime(*creature);
    uint32 const effectiveAttackTime = levelAndAttackTime.MeleeAttackTimeMs.value_or(naturalAttackTime);
    auto hitsAt = [&](uint32 level)
    {
        auto const [minimum, maximum] = Creature::GetUnbuffedMeleeDamage(*creature, difficulty, static_cast<uint8>(level),
            levels->ContentTuning, !levelAndAttackTime.HasLevelOverride(), effectiveAttackTime);
        return std::pair{ HitHundredths(minimum), HitHundredths(maximum) };
    };

    uint32 const low = levels->Range.Minimum;
    uint32 const high = levels->Range.Maximum;
    uint32 const selected = std::clamp(sample.value_or(low), low, high);
    auto const damage = hitsAt(selected);
    bool varies = false;
    for (uint32 level = low; level <= high && !varies; ++level)
        varies = level != selected && hitsAt(level) != damage;

    bool const editable = editablePermission && map && sObjectMgr->HasCreatureSpawnMeleeOverrideColumns();
    bool const hasDamage = damage.first && damage.second;
    return { true, Trinity::StringFormat("{}|{}|{}|{}|{}|{}|{}|{}|{}", entry, low, high, selected,
        hasDamage ? std::to_string(*damage.first) : "-", hasDamage ? std::to_string(*damage.second) : "-",
        naturalAttackTime, editable ? 1 : 0, varies ? 1 : 0) };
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
    uint32 const meleeMs = Creature::GetDefaultMeleeAttackTime(creature);
    uint32 const rangedMs = classicMelee && classicMelee->RangedAttackMs ? classicMelee->RangedAttackMs : creature.RangeAttackTime;
    auto const power = ResolvePower(creature);
    std::string const powerName = EnumUtils::ToString(power.Displayed).Title;
    rows.emplace_back("Power type", powerName);

    bool const tableHit = classicMelee && classicMelee->DamageMax > 0.0f;
    bool const dualWield = (creature.flags_extra & CREATURE_FLAG_EXTRA_USE_OFFHAND_ATTACK) != 0;
    if (levels)
    {
        CombatRanges ranges;
        StatContext const context{ map, creature, difficulty, levels->ContentTuning, classic, power };
        for (unsigned level = levels->Range.Minimum; level <= levels->Range.Maximum; ++level)
            AddLevelStats(ranges, uint8(level), context, classicMelee, meleeMs, rangedMs);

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

namespace Stats
{
Evaluation Evaluate(Player const& player, std::uint32_t entry, Overrides const& overrides)
{
    if (std::string_view const error = Validate(overrides); !error.empty())
        return { error, {}, {}, {}, {} };

    CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(entry);
    if (!creature)
        return { "NOT_FOUND", {}, {}, {}, {} };

    Map const* map = player.FindMap();
    auto const& difficulty = *creature->GetDifficulty(map ? map->GetDifficultyID() : DIFFICULTY_NONE);
    auto const levels = ResolveLevels(map, player.GetAreaId(), *creature, difficulty, overrides);
    if (!levels)
        return { "STATS_UNAVAILABLE", {}, {}, {}, {} };

    PowerContext const power = ResolvePower(*creature);
    bool const canUseMana = power.Displayed == POWER_MANA && GetNpcPower(POWER_MANA);
    if (overrides.Mana && !canUseMana)
        return { "MANA_UNAVAILABLE", {}, {}, {}, {} };

    StatContext const context{ map, *creature, difficulty, levels->ContentTuning, sObjectMgr->GetCreatureClassicStats(entry), power };
    StatBounds health, mana, armor;
    for (unsigned level = levels->Range.Minimum; level <= levels->Range.Maximum; ++level)
    {
        BaseValues const values = CalculateBaseValues(static_cast<uint8>(level), context);
        health.Add(overrides.Health ? overrides.Health : values.Health);
        if (canUseMana)
            mana.Add(overrides.Mana ? overrides.Mana : values.Power);
        armor.Add(overrides.Armor ? overrides.Armor : values.Armor);
    }
    return { {}, { levels->Range.Minimum, levels->Range.Maximum }, health.Get(), mana.Get(), armor.Get() };
}

Evaluation EvaluateEndpoints(Player const& player, uint32 entry, Overrides const& overrides, std::optional<uint32> areaId)
{
    if (std::string_view const error = Validate(overrides); !error.empty())
        return { error, {}, {}, {}, {} };

    CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(entry);
    if (!creature)
        return { "NOT_FOUND", {}, {}, {}, {} };

    Map const* map = player.FindMap();
    auto const& difficulty = *creature->GetDifficulty(map ? map->GetDifficultyID() : DIFFICULTY_NONE);
    auto const levels = ResolveLevels(map, areaId.value_or(player.GetAreaId()), *creature, difficulty, overrides);
    if (!levels)
        return { "STATS_UNAVAILABLE", {}, {}, {}, {} };

    PowerContext const power = ResolvePower(*creature);
    bool const canUseMana = power.Displayed == POWER_MANA && GetNpcPower(POWER_MANA);
    if (overrides.HasManaOverride() && !canUseMana)
        return { "MANA_UNAVAILABLE", {}, {}, {}, {} };

    uint32 const low = levels->Range.Minimum;
    uint32 const high = levels->Range.Maximum;
    auto conflicts = [](Overrides::Endpoints const& endpoints)
    {
        return endpoints.AtMinLevel && endpoints.AtMaxLevel && endpoints.AtMinLevel != endpoints.AtMaxLevel;
    };
    if (low == high && (conflicts(overrides.HealthEndpoints) || conflicts(overrides.ManaEndpoints) || conflicts(overrides.ArmorEndpoints)))
        return { "STAT_ENDPOINTS_CONFLICT", {}, {}, {}, {} };

    StatContext const context{ map, *creature, difficulty, levels->ContentTuning, sObjectMgr->GetCreatureClassicStats(entry), power };
    BaseValues const lowNatural = CalculateBaseValues(static_cast<uint8>(low), context);
    BaseValues const highNatural = low == high ? lowNatural : CalculateBaseValues(static_cast<uint8>(high), context);
    auto resolve = [singleLevel = low == high](std::optional<uint32> fixed, Overrides::Endpoints const& endpoints,
        std::optional<uint32> naturalLow, std::optional<uint32> naturalHigh) -> std::optional<Range>
    {
        if (singleLevel && !fixed)
            fixed = endpoints.AtMinLevel ? endpoints.AtMinLevel : endpoints.AtMaxLevel;
        if (fixed)
            return Range{ *fixed, *fixed };

        std::optional<uint32> const lower = endpoints.AtMinLevel ? endpoints.AtMinLevel : naturalLow;
        std::optional<uint32> const upper = endpoints.AtMaxLevel ? endpoints.AtMaxLevel : naturalHigh;
        if (lower && upper)
            return Range{ *lower, *upper };
        return std::nullopt;
    };

    auto const health = resolve(overrides.Health, overrides.HealthEndpoints, lowNatural.Health, highNatural.Health);
    auto const mana = canUseMana ? resolve(overrides.Mana, overrides.ManaEndpoints, lowNatural.Power, highNatural.Power) : std::nullopt;
    auto const armor = resolve(overrides.Armor, overrides.ArmorEndpoints, lowNatural.Armor, highNatural.Armor);
    if ((overrides.HasHealthOverride() && !health) || (overrides.HasManaOverride() && !mana) || (overrides.HasArmorOverride() && !armor))
        return { "STATS_UNAVAILABLE", {}, {}, {}, {} };
    return { {}, { low, high }, health, mana, armor };
}
}
}
