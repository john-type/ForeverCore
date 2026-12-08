#ifndef CreatureSpawnStatOverrides_h__
#define CreatureSpawnStatOverrides_h__

#include <algorithm>
#include <cstdint>
#include <optional>

struct CreatureSpawnStatOverrides
{
    struct Endpoints
    {
        std::optional<std::uint32_t> AtMinLevel;
        std::optional<std::uint32_t> AtMaxLevel;

        constexpr bool HasAny() const { return AtMinLevel || AtMaxLevel; }
        bool operator==(Endpoints const&) const = default;
    };

    static constexpr std::uint32_t MaxLevel = 255;
    // Base unit modifiers are floats. Every integer through 2^24 is exactly representable.
    static constexpr std::uint32_t MaxValue = 1u << 24;
    // The looted corpse duration uses a floating-point realm multiplier.
    static constexpr std::uint32_t MaxCorpseDecaySeconds = 1u << 24;
    // Keep hundredth-point inputs distinct when converted to the engine's float damage values.
    static constexpr std::uint32_t MaxMeleeDamageHundredths = 10'000'000;
    static constexpr std::uint32_t MinMeleeAttackTimeMs = 100;
    static constexpr std::uint32_t MaxMeleeAttackTimeMs = 60'000;

    static constexpr bool IsValidCorpseDecaySeconds(std::uint32_t seconds)
    {
        return seconds > 0 && seconds <= MaxCorpseDecaySeconds;
    }

    std::optional<std::uint32_t> Level;
    std::optional<std::uint32_t> Health;
    std::optional<std::uint32_t> Mana;
    std::optional<std::uint32_t> Armor;
    std::optional<std::uint32_t> MeleeDamageMinHundredths = std::nullopt;
    std::optional<std::uint32_t> MeleeDamageMaxHundredths = std::nullopt;
    std::optional<std::uint32_t> MeleeAttackTimeMs = std::nullopt;
    std::optional<std::uint32_t> LevelMin = std::nullopt;
    std::optional<std::uint32_t> LevelMax = std::nullopt;
    Endpoints HealthEndpoints = {};
    Endpoints ManaEndpoints = {};
    Endpoints ArmorEndpoints = {};

    bool HasMeleeOverrides() const { return MeleeDamageMinHundredths || MeleeDamageMaxHundredths || MeleeAttackTimeMs; }
    bool HasLevelOverride() const { return Level || LevelMin || LevelMax; }
    bool HasHealthOverride() const { return Health || HealthEndpoints.HasAny(); }
    bool HasManaOverride() const { return Mana || ManaEndpoints.HasAny(); }
    bool HasArmorOverride() const { return Armor || ArmorEndpoints.HasAny(); }
    bool HasRangeOverrides() const { return LevelMin || LevelMax || HealthEndpoints.HasAny() || ManaEndpoints.HasAny() || ArmorEndpoints.HasAny(); }
    bool HasAny() const { return HasLevelOverride() || HasHealthOverride() || HasManaOverride() || HasArmorOverride() || HasMeleeOverrides(); }
    bool operator==(CreatureSpawnStatOverrides const&) const = default;

    static constexpr std::uint32_t Interpolate(std::uint32_t lowValue, std::uint32_t highValue,
        std::uint32_t lowLevel, std::uint32_t highLevel, std::uint32_t level)
    {
        if (lowLevel >= highLevel)
            return lowValue;

        std::uint32_t const span = highLevel - lowLevel;
        std::uint32_t const offset = std::clamp(level, lowLevel, highLevel) - lowLevel;
        return static_cast<std::uint32_t>((std::uint64_t(lowValue) * (span - offset) + std::uint64_t(highValue) * offset + span / 2) / span);
    }

    bool IsValidLevel() const
    {
        if (LevelMin || LevelMax)
            return !Level && LevelMin && LevelMax && *LevelMin >= 1 && *LevelMin < *LevelMax && *LevelMax <= MaxLevel;
        return !Level || (*Level >= 1 && *Level <= MaxLevel);
    }

    bool IsValidHealth() const { return IsValidValues(Health, HealthEndpoints, 1); }
    bool IsValidMana() const { return IsValidValues(Mana, ManaEndpoints, 0); }
    bool IsValidArmor() const { return IsValidValues(Armor, ArmorEndpoints, 0); }

    bool IsValidMeleeDamage() const
    {
        return MeleeDamageMinHundredths && MeleeDamageMaxHundredths
            ? *MeleeDamageMinHundredths <= *MeleeDamageMaxHundredths && *MeleeDamageMaxHundredths <= MaxMeleeDamageHundredths
            : !MeleeDamageMinHundredths && !MeleeDamageMaxHundredths;
    }

    bool IsValidMeleeAttackTime() const
    {
        return !MeleeAttackTimeMs || (*MeleeAttackTimeMs >= MinMeleeAttackTimeMs && *MeleeAttackTimeMs <= MaxMeleeAttackTimeMs);
    }

    bool IsValid() const
    {
        return IsValidLevel() && IsValidHealth() && IsValidMana() && IsValidArmor() && IsValidMeleeDamage() && IsValidMeleeAttackTime();
    }

private:
    static bool IsValidValues(std::optional<std::uint32_t> fixed, Endpoints const& endpoints, std::uint32_t minimum)
    {
        auto valid = [minimum](std::optional<std::uint32_t> value)
        {
            return !value || (*value >= minimum && *value <= MaxValue);
        };
        return (!fixed || !endpoints.HasAny()) && valid(fixed) && valid(endpoints.AtMinLevel) && valid(endpoints.AtMaxLevel);
    }
};

#endif
