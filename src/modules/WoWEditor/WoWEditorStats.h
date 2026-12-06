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
    if (overrides.IsValid())
        return {};
    if (!Overrides{ overrides.Level, {}, {}, {} }.IsValid())
        return "INVALID_LEVEL";
    if (!Overrides{ {}, overrides.Health, {}, {} }.IsValid())
        return "INVALID_HEALTH";
    if (!Overrides{ {}, {}, overrides.Mana, {} }.IsValid())
        return "INVALID_MANA";
    if (!Overrides{ {}, {}, {}, overrides.Armor }.IsValid())
        return "INVALID_ARMOR";
    return !overrides.IsValidMeleeDamage() ? "INVALID_MELEE_DAMAGE" : "INVALID_ATTACK_SPEED";
}

Evaluation Evaluate(Player const& player, std::uint32_t entry, Overrides const& overrides);
}

#endif
