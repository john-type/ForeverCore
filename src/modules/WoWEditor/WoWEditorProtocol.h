#ifndef WOW_EDITOR_PROTOCOL_H
#define WOW_EDITOR_PROTOCOL_H

#include "WoWEditorStats.h"
#include <cstddef>
#include <optional>
#include <string>
#include <string_view>

namespace WoWEditor
{
inline constexpr std::string_view Prefix = "WoWEditor";
inline constexpr std::size_t PayloadBudget = 200;

enum class Route
{
    Control,
    Catalog,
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

// Returned views refer to the caller's payload or to fixed protocol strings.
std::optional<Request> ParseRequest(std::string_view payload);
Route GetRoute(std::string_view operation);
Reply GetReply(Request const& request, bool enabled, bool authorized, bool spawnStatsAvailable = false);
std::string FormatReply(Request const& request, Reply const& reply);
std::optional<Stats::Overrides> ParseStatOverrides(std::string_view arguments);
std::string EscapeField(std::string_view field);
std::optional<std::string> UnescapeField(std::string_view field);
std::string ClipField(std::string_view field, std::size_t encodedLimit);
}

#endif
