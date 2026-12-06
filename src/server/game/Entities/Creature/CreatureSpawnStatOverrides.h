#ifndef CreatureSpawnStatOverrides_h__
#define CreatureSpawnStatOverrides_h__

#include <cstdint>
#include <optional>

struct CreatureSpawnStatOverrides
{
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

    bool HasMeleeOverrides() const { return MeleeDamageMinHundredths || MeleeDamageMaxHundredths || MeleeAttackTimeMs; }
    bool HasAny() const { return Level || Health || Mana || Armor || HasMeleeOverrides(); }
    bool operator==(CreatureSpawnStatOverrides const&) const = default;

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
        return (!Level || (*Level >= 1 && *Level <= MaxLevel))
            && (!Health || (*Health >= 1 && *Health <= MaxValue))
            && (!Mana || *Mana <= MaxValue)
            && (!Armor || *Armor <= MaxValue) && IsValidMeleeDamage() && IsValidMeleeAttackTime();
    }
};

#endif
