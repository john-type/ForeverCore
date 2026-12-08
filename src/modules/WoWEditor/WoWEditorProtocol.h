#ifndef WOW_EDITOR_PROTOCOL_H
#define WOW_EDITOR_PROTOCOL_H

#include "WoWEditorStats.h"
#include <cstddef>
#include <cstdint>
#include <limits>
#include <optional>
#include <string>
#include <string_view>

namespace WoWEditor
{
inline constexpr std::string_view Prefix = "WoWEditor";
inline constexpr std::size_t PayloadBudget = 200;
// Classic respawn configuration allows the core to scale this delay up to 1000%.
inline constexpr std::uint32_t MaxRespawnSeconds = std::numeric_limits<std::uint32_t>::max() / 10;
inline constexpr bool IsValidRespawnSeconds(std::uint32_t seconds) { return seconds > 0 && seconds <= MaxRespawnSeconds; }

enum class Route
{
    Control,
    Catalog,
    ItemCatalog,
    ItemRead,
    ItemMutation,
    Placement
};

struct Request
{
    std::string_view Id;
    std::string_view Operation;
    std::string_view Error;
    std::string_view Arguments = {};
};

struct Reply
{
    bool Ok;
    std::string_view Value;
};

struct CatalogReply
{
    bool Ok;
    std::string Value;
};

struct SpawnSaveOptions
{
    Stats::Overrides Overrides;
    std::optional<std::uint32_t> RespawnSeconds;
    std::optional<std::uint32_t> CorpseDecaySeconds;
    std::optional<std::string> Name;
};

// Returned views refer to the caller's payload or to fixed protocol strings.
std::optional<Request> ParseRequest(std::string_view payload);
Route GetRoute(std::string_view operation);
Reply GetReply(Request const& request, bool enabled, bool authorized, bool spawnStatsAvailable = false, bool spawnNameAvailable = false,
    bool spawnStatRangesAvailable = false, bool itemMakerAvailable = false);
std::string FormatReply(Request const& request, Reply const& reply);
std::optional<Stats::Overrides> ParseLevelOverride(std::string_view field);
std::optional<Stats::Overrides> ParseStatOverrides(std::string_view arguments, bool allowRanges = false);
std::optional<SpawnSaveOptions> ParseSpawnSaveOptions(std::string_view arguments);
std::optional<std::string> ParseCreatureName(std::string_view encoded);
std::string EscapeField(std::string_view field);
std::optional<std::string> UnescapeField(std::string_view field);
std::string ClipField(std::string_view field, std::size_t encodedLimit);
}

#endif
