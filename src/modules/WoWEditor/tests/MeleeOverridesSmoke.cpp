#include "CreatureMeleeMath.h"
#include "CreatureSpawnStatOverrides.h"
#include <cassert>
#include <cmath>

namespace
{
bool Near(float actual, float expected)
{
    return std::abs(actual - expected) < 0.001f;
}

void CheckOverrideValidation()
{
    CreatureSpawnStatOverrides overrides;
    assert(overrides.IsValid() && !overrides.HasAny() && !overrides.HasMeleeOverrides());

    overrides.MeleeDamageMinHundredths = 0;
    assert(overrides.HasAny() && overrides.HasMeleeOverrides() && !overrides.IsValid());
    overrides.MeleeDamageMaxHundredths = 0;
    assert(overrides.IsValid());
    overrides.MeleeDamageMinHundredths = 1;
    assert(!overrides.IsValidMeleeDamage());
    overrides.MeleeDamageMaxHundredths = 10'000'001;
    assert(!overrides.IsValidMeleeDamage());
    overrides.MeleeDamageMaxHundredths = 10'000'000;
    assert(overrides.IsValid());
    overrides.MeleeDamageMinHundredths.reset();
    assert(!overrides.IsValidMeleeDamage());
    overrides.MeleeDamageMaxHundredths.reset();

    overrides.MeleeAttackTimeMs = 99;
    assert(!overrides.IsValidMeleeAttackTime());
    overrides.MeleeAttackTimeMs = 100;
    assert(overrides.IsValid() && overrides.HasMeleeOverrides());
    overrides.MeleeAttackTimeMs = 60'000;
    assert(overrides.IsValid());
    overrides.MeleeAttackTimeMs = 60'001;
    assert(!overrides.IsValid());
    overrides.MeleeAttackTimeMs.reset();
    overrides.Armor = 0;
    assert(overrides.IsValid() && overrides.HasAny() && !overrides.HasMeleeOverrides());
}

void CheckStatRangeValidation()
{
    using Overrides = CreatureSpawnStatOverrides;
    Overrides overrides;
    overrides.Level = 14;
    overrides.Health = 300;
    overrides.Mana = 0;
    overrides.Armor = 0;
    assert(overrides.IsValid() && overrides.HasAny() && !overrides.HasRangeOverrides());
    assert(overrides.HasLevelOverride() && overrides.HasHealthOverride() && overrides.HasManaOverride() && overrides.HasArmorOverride());

    overrides.LevelMin = 14;
    assert(!overrides.IsValid());
    overrides.LevelMax = 16;
    assert(!overrides.IsValid());
    overrides.Level.reset();
    assert(overrides.IsValid() && overrides.HasRangeOverrides() && overrides.HasLevelOverride());
    overrides.LevelMax = 14;
    assert(!overrides.IsValid());
    overrides.LevelMax = 13;
    assert(!overrides.IsValid());
    overrides.LevelMax = Overrides::MaxLevel + 1;
    assert(!overrides.IsValid());
    overrides.LevelMax = Overrides::MaxLevel;
    overrides.LevelMin = 0;
    assert(!overrides.IsValid());
    overrides.LevelMin.reset();
    assert(!overrides.IsValid());

    overrides = {};
    overrides.HealthEndpoints.AtMinLevel = 500;
    assert(overrides.IsValid() && overrides.HasAny() && overrides.HasRangeOverrides());
    assert(overrides.HealthEndpoints.HasAny() && overrides.HasHealthOverride() && !overrides.HasLevelOverride());
    overrides.HealthEndpoints.AtMaxLevel = 300;
    overrides.ManaEndpoints.AtMaxLevel = 0;
    overrides.ArmorEndpoints.AtMinLevel = 0;
    assert(overrides.IsValid() && overrides.HasManaOverride() && overrides.HasArmorOverride());
    overrides.HealthEndpoints.AtMinLevel = 0;
    assert(!overrides.IsValid());
    overrides.HealthEndpoints.AtMinLevel = Overrides::MaxValue;
    assert(overrides.IsValid());
    overrides.ArmorEndpoints.AtMaxLevel = Overrides::MaxValue + 1;
    assert(!overrides.IsValid());
    overrides.ArmorEndpoints.AtMaxLevel.reset();
    overrides.Mana = 0;
    assert(!overrides.IsValid());
}

void CheckStatInterpolation()
{
    using Overrides = CreatureSpawnStatOverrides;
    static_assert(Overrides::Interpolate(300, 500, 14, 16, 14) == 300);
    static_assert(Overrides::Interpolate(300, 500, 14, 16, 15) == 400);
    static_assert(Overrides::Interpolate(300, 500, 14, 16, 16) == 500);
    static_assert(Overrides::Interpolate(300, 500, 14, 16, 13) == 300);
    static_assert(Overrides::Interpolate(300, 500, 14, 16, 17) == 500);
    static_assert(Overrides::Interpolate(500, 300, 14, 16, 15) == 400);
    static_assert(Overrides::Interpolate(10, 11, 14, 16, 15) == 11);
    static_assert(Overrides::Interpolate(11, 10, 14, 16, 15) == 11);
    static_assert(Overrides::Interpolate(0, 3, 14, 16, 15) == 2);
    static_assert(Overrides::Interpolate(Overrides::MaxValue, Overrides::MaxValue, 1, 255, 128) == Overrides::MaxValue);
}

void CheckDamageMath()
{
    auto const [classicMin, classicMax] = CreatureMeleeMath::ClassicWeaponRange(40.0f, 0.25f);
    assert(Near(classicMin, 30.0f) && Near(classicMax, 50.0f));

    auto const [dpsMin, dpsMax] = CreatureMeleeMath::ExpectedWeaponRange(50.0f);
    assert(Near(dpsMin, 43.0f) && Near(dpsMax, 57.0f));
    assert(Near(CreatureMeleeMath::ScaleExpectedHit(dpsMin, 1.4f, 1.25f), 75.25f));
    assert(Near(CreatureMeleeMath::ScaleExpectedHit(dpsMax, 1.4f, 2.5f), 199.5f));

    // An explicit per-hit value already includes difficulty and swing scaling. Bonuses still use the native factors.
    assert(Near(CreatureMeleeMath::ApplyOverride(18.25f, 0.0f, 1.4f, 2.5f, 1.0f, 0.0f, 1.0f), 18.25f));
    assert(Near(CreatureMeleeMath::ApplyOverride(0.0f, 0.0f, 1.4f, 1.25f, 1.0f, 0.0f, 1.0f), 0.0f));
    assert(Near(CreatureMeleeMath::ApplyOverride(18.25f, 2.5f, 1.4f, 1.25f, 1.2f, 3.0f, 0.5f), 15.075f));
}
}

int main()
{
    CheckOverrideValidation();
    CheckStatRangeValidation();
    CheckStatInterpolation();
    CheckDamageMath();
}
