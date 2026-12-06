#ifndef CreatureMeleeMath_h__
#define CreatureMeleeMath_h__

#include <utility>

namespace CreatureMeleeMath
{
constexpr std::pair<float, float> ClassicWeaponRange(float average, float spread)
{
    float const variance = average * spread;
    return { average - variance, average + variance };
}

constexpr std::pair<float, float> ExpectedWeaponRange(float damagePerSecond)
{
    return { damagePerSecond * 0.86f, damagePerSecond * 1.14f };
}

constexpr float ScaleExpectedHit(float damage, float difficultyMultiplier, float swingSeconds)
{
    return damage * difficultyMultiplier * swingSeconds;
}

constexpr float ApplyOverride(float hit, float baseBonus, float difficultyMultiplier, float swingSeconds,
    float basePct, float totalBonus, float totalPct)
{
    return ((hit + ScaleExpectedHit(baseBonus, difficultyMultiplier, swingSeconds)) * basePct + totalBonus) * totalPct;
}
}

#endif
