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

    static constexpr bool IsValidCorpseDecaySeconds(std::uint32_t seconds)
    {
        return seconds > 0 && seconds <= MaxCorpseDecaySeconds;
    }

    std::optional<std::uint32_t> Level;
    std::optional<std::uint32_t> Health;
    std::optional<std::uint32_t> Mana;
    std::optional<std::uint32_t> Armor;

    bool HasAny() const { return Level || Health || Mana || Armor; }
    bool operator==(CreatureSpawnStatOverrides const&) const = default;

    bool IsValid() const
    {
        return (!Level || (*Level >= 1 && *Level <= MaxLevel))
            && (!Health || (*Health >= 1 && *Health <= MaxValue))
            && (!Mana || *Mana <= MaxValue)
            && (!Armor || *Armor <= MaxValue);
    }
};

#endif
