#ifndef WOW_EDITOR_STATS_H
#define WOW_EDITOR_STATS_H

#include "CreatureSpawnStatOverrides.h"
#include <cstdint>
#include <optional>
#include <string_view>

class Player;

namespace WoWEditor::Stats
{
using Overrides = CreatureSpawnStatOverrides;

struct Range
{
    std::uint32_t Minimum = 0;
    std::uint32_t Maximum = 0;
};

struct Evaluation
{
    std::string_view Error;
    Range Level;
    std::optional<Range> Health;
    std::optional<Range> Mana;
    std::optional<Range> Armor;
};

inline std::string_view Validate(Overrides const& overrides)
{
    if (!overrides.IsValidLevel())
        return "INVALID_LEVEL";
    if (!overrides.IsValidHealth())
        return "INVALID_HEALTH";
    if (!overrides.IsValidMana())
        return "INVALID_MANA";
    if (!overrides.IsValidArmor())
        return "INVALID_ARMOR";
    if (!overrides.IsValidMeleeDamage())
        return "INVALID_MELEE_DAMAGE";
    if (!overrides.IsValidMeleeAttackTime())
        return "INVALID_ATTACK_SPEED";
    return {};
}

Evaluation Evaluate(Player const& player, std::uint32_t entry, Overrides const& overrides);
Evaluation EvaluateEndpoints(Player const& player, std::uint32_t entry, Overrides const& overrides, std::optional<std::uint32_t> areaId = std::nullopt);
}

#endif
