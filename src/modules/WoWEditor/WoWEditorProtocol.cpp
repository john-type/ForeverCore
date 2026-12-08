#include "WoWEditorProtocol.h"
#include "CreatureSpawnName.h"
#include <algorithm>
#include <array>
#include <charconv>

namespace WoWEditor
{
namespace
{
constexpr std::string_view ProtocolVersion = "1";
constexpr std::string_view ModuleVersion = "0.2.10";
constexpr std::size_t MaxControlRequestLength = 64;
constexpr std::size_t MaxEditorRequestLength = 240;
constexpr std::array<std::string_view, 11> CatalogOperations =
{
    "NPC_SEARCH", "NPC_CATALOG", "NPC_CATALOG_SCROLL", "NPC_DETAIL", "NPC_DISPLAYS", "NPC_INSPECT", "SPAWN_INSPECT",
    "NPC_RESPAWN", "SPAWN_RESPAWN", "NPC_CORPSE", "NPC_COMBAT_DEFAULTS"
};
constexpr std::array<std::string_view, 11> PlacementOperations =
{
    "PREVIEW_START", "PREVIEW_ADJUST", "PREVIEW_SET", "PREVIEW_CANCEL", "PREVIEW_NAME", "SPAWN_SAVE",
    "DELETE_STAGE", "DELETE_CONFIRM", "NPC_STATS", "NPC_STATS_RANGE", "NPC_COMBAT_RANGE"
};

constexpr std::array<std::string_view, 7> ItemReads =
{
    "ITEM_DETAIL", "ITEM_DETAIL_TEXT", "ITEM_PREVIEW", "ITEM_PUBLISH_STATUS", "ITEM_DONORS", "ITEM_ICONS", "ITEM_APPEARANCES"
};
constexpr std::array<std::string_view, 4> ItemMutations =
{
    "ITEM_TEXT", "ITEM_PUBLISH", "ITEM_CANCEL", "ITEM_GRANT"
};

bool IsRequestId(std::string_view id)
{
    return id.size() == 8 && std::ranges::all_of(id, [](char c)
    {
        return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
    });
}

bool NeedsEscaping(unsigned char c)
{
    return c < 32 || c == 127 || c == '%' || c == '|' || c == ',';
}

void AppendEscapedByte(std::string& escaped, unsigned char c)
{
    constexpr std::string_view hex = "0123456789ABCDEF";
    if (NeedsEscaping(c))
    {
        escaped.push_back('%');
        escaped.push_back(hex[c >> 4]);
        escaped.push_back(hex[c & 15]);
    }
    else
        escaped.push_back(static_cast<char>(c));
}

std::size_t Utf8Width(std::string_view field)
{
    unsigned char const first = field.front();
    if (first < 0x80)
        return 1;
    if (first < 0xC2 || first > 0xF4)
        return 0;

    std::size_t width = 2;
    if (first >= 0xF0)
        width = 4;
    else if (first >= 0xE0)
        width = 3;

    if (field.size() < width)
        return 0;
    unsigned char const second = field[1];
    if ((first == 0xE0 && second < 0xA0) || (first == 0xED && second >= 0xA0) ||
        (first == 0xF0 && second < 0x90) || (first == 0xF4 && second >= 0x90))
        return 0;
    for (unsigned char c : field.substr(1, width - 1))
        if ((c & 0xC0) != 0x80)
            return 0;
    return width;
}

int ReadHex(char c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    return -1;
}

bool ParseOptionalNumber(std::string_view field, bool allowDash, std::optional<std::uint32_t>& result)
{
    if (field == "-")
        return allowDash;
    if (field.empty())
        return false;

    std::uint32_t value;
    auto const [end, error] = std::from_chars(field.data(), field.data() + field.size(), value);
    if (error != std::errc{} || end != field.data() + field.size())
        return false;
    result = value;
    return true;
}

struct StatSpec
{
    std::optional<std::uint32_t> Fixed;
    std::optional<std::uint32_t> Minimum;
    std::optional<std::uint32_t> Maximum;
};

std::optional<StatSpec> ParseStatSpec(std::string_view field, bool allowRanges)
{
    StatSpec spec;
    std::size_t const separator = field.find('~');
    if (separator == std::string_view::npos)
        return ParseOptionalNumber(field, true, spec.Fixed) ? std::optional{ spec } : std::nullopt;

    if (!allowRanges || !ParseOptionalNumber(field.substr(0, separator), true, spec.Minimum)
        || !ParseOptionalNumber(field.substr(separator + 1), true, spec.Maximum) || (!spec.Minimum && !spec.Maximum))
        return std::nullopt;

    // Legacy fixed values and full pairs of equal endpoints have identical save semantics.
    if (spec.Minimum == spec.Maximum)
        return StatSpec{ spec.Minimum, {}, {} };
    return spec;
}

std::optional<Stats::Overrides> ParseLevelSpec(std::string_view field, bool allowRanges)
{
    auto const spec = ParseStatSpec(field, allowRanges);
    if (!spec || spec->Minimum.has_value() != spec->Maximum.has_value())
        return std::nullopt;

    Stats::Overrides overrides;
    overrides.Level = spec->Fixed;
    overrides.LevelMin = spec->Minimum;
    overrides.LevelMax = spec->Maximum;
    return overrides;
}
}

Route GetRoute(std::string_view operation)
{
    if (operation == "ITEM_CATALOG")
        return Route::ItemCatalog;
    if (std::ranges::find(ItemReads, operation) != ItemReads.end())
        return Route::ItemRead;
    if (std::ranges::find(ItemMutations, operation) != ItemMutations.end())
        return Route::ItemMutation;
    if (std::ranges::find(CatalogOperations, operation) != CatalogOperations.end())
        return Route::Catalog;
    if (std::ranges::find(PlacementOperations, operation) != PlacementOperations.end())
        return Route::Placement;
    return Route::Control;
}

std::optional<Request> ParseRequest(std::string_view payload)
{
    constexpr std::string_view requestPrefix = "Q|";
    if (!payload.starts_with(requestPrefix))
        return std::nullopt;

    bool const tooLong = payload.size() > MaxEditorRequestLength;
    std::string_view fields = payload.substr(requestPrefix.size(), MaxEditorRequestLength - requestPrefix.size());
    std::size_t const versionEnd = fields.find('|');
    if (versionEnd == std::string_view::npos)
        return std::nullopt;

    std::string_view const version = fields.substr(0, versionEnd);
    fields.remove_prefix(versionEnd + 1);
    std::size_t const idEnd = fields.find('|');
    if (tooLong && idEnd == std::string_view::npos)
        return std::nullopt;

    std::string_view const id = fields.substr(0, idEnd);
    if (!IsRequestId(id))
        return std::nullopt;

    if (tooLong || idEnd == std::string_view::npos || version.empty() ||
        !std::ranges::all_of(version, [](char c) { return c >= '0' && c <= '9'; }))
        return Request{ id, {}, "BAD_REQUEST" };

    fields.remove_prefix(idEnd + 1);
    std::size_t const operationEnd = fields.find('|');
    std::string_view const operation = fields.substr(0, operationEnd);
    if (operation.empty() || !std::ranges::all_of(operation, [](char c) { return (c >= 'A' && c <= 'Z') || c == '_'; }))
        return Request{ id, {}, "BAD_REQUEST" };

    Route const route = GetRoute(operation);
    bool const hasArguments = operationEnd != std::string_view::npos;
    bool const needsArguments = route != Route::Control && operation != "DELETE_STAGE";
    if (hasArguments != needsArguments || (route == Route::Control && payload.size() > MaxControlRequestLength))
        return Request{ id, {}, "BAD_REQUEST" };

    if (version != ProtocolVersion)
        return Request{ id, {}, "VERSION_MISMATCH" };

    return Request{ id, operation, {}, hasArguments ? fields.substr(operationEnd + 1) : std::string_view{} };
}

Reply GetReply(Request const& request, bool enabled, bool authorized, bool spawnStatsAvailable, bool spawnNameAvailable,
    bool spawnStatRangesAvailable, bool itemMakerAvailable)
{
    if (!enabled)
        return { false, "DISABLED" };
    if (!authorized)
        return { false, "FORBIDDEN" };
    if (!request.Error.empty())
        return { false, request.Error };

    if (request.Operation == "HELLO")
        return { true, "HELLO" };
    if (request.Operation == "PING")
        return { true, "PONG" };
    if (request.Operation == "GET_CAPABILITIES")
        return { true, "HELLO,PING,GET_CAPABILITIES" };
    if (request.Operation == "GET_NAME_CAPABILITIES")
        return spawnNameAvailable ? Reply{ true, "SPAWN_NAME" } : Reply{ false, "NAME_UNAVAILABLE" };
    if (request.Operation == "GET_STAT_RANGE_CAPABILITIES")
        return spawnStatRangesAvailable ? Reply{ true, "NPC_STATS_RANGE,NPC_COMBAT_RANGE,STAT_RANGES" }
            : Reply{ false, "STAT_RANGES_UNAVAILABLE" };
    if (request.Operation == "GET_ITEM_MAKER_CAPABILITIES")
    {
        constexpr std::string_view itemCapabilities =
            "ITEM_CATALOG,ITEM_DETAIL,ITEM_DETAIL_TEXT,ITEM_PREVIEW,ITEM_TEXT,ITEM_PUBLISH,ITEM_PUBLISH_STATUS,ITEM_CANCEL,ITEM_GRANT,ITEM_DONORS,ITEM_ICONS,ITEM_APPEARANCES";
        static_assert(itemCapabilities.size() <= PayloadBudget);
        return itemMakerAvailable ? Reply{ true, itemCapabilities } : Reply{ false, "ITEM_MAKER_UNAVAILABLE" };
    }
    if (request.Operation == "GET_EDITOR_CAPABILITIES")
    {
        constexpr std::string_view capabilities =
            "NPC_SEARCH,NPC_CATALOG,NPC_DETAIL,NPC_DISPLAYS,PREVIEW_START,PREVIEW_ADJUST,PREVIEW_CANCEL,"
            "SPAWN_SAVE,DELETE_STAGE,DELETE_CONFIRM,NPC_INSPECT,SPAWN_INSPECT,NPC_CATALOG_SCROLL,PREVIEW_SET,RSP,NPC_STATS";
        static_assert(capabilities.size() <= PayloadBudget);
        return { true, spawnStatsAvailable ? capabilities : capabilities.substr(0, capabilities.rfind(',')) };
    }

    return { false, "UNKNOWN_OPERATION" };
}

std::optional<Stats::Overrides> ParseLevelOverride(std::string_view field)
{
    return ParseLevelSpec(field, true);
}

std::optional<Stats::Overrides> ParseStatOverrides(std::string_view arguments, bool allowRanges)
{
    std::size_t const levelSeparator = arguments.find('|');
    if (levelSeparator == std::string_view::npos)
        return std::nullopt;
    auto overrides = ParseLevelSpec(arguments.substr(0, levelSeparator), allowRanges);
    if (!overrides)
        return std::nullopt;
    arguments.remove_prefix(levelSeparator + 1);

    std::array fields{ &overrides->Health, &overrides->Mana, &overrides->Armor };
    std::array endpoints{ &overrides->HealthEndpoints, &overrides->ManaEndpoints, &overrides->ArmorEndpoints };
    for (std::size_t index = 0; index < fields.size(); ++index)
    {
        std::size_t const delimiter = arguments.find('|');
        if ((delimiter == std::string_view::npos) != (index == fields.size() - 1))
            return std::nullopt;
        auto const spec = ParseStatSpec(arguments.substr(0, delimiter), allowRanges);
        if (!spec)
            return std::nullopt;
        *fields[index] = spec->Fixed;
        endpoints[index]->AtMinLevel = spec->Minimum;
        endpoints[index]->AtMaxLevel = spec->Maximum;
        if (delimiter != std::string_view::npos)
            arguments.remove_prefix(delimiter + 1);
    }
    return overrides;
}

std::optional<SpawnSaveOptions> ParseSpawnSaveOptions(std::string_view arguments)
{
    std::size_t respawnSeparator = arguments.find('|');
    for (unsigned field = 1; field < 4 && respawnSeparator != std::string_view::npos; ++field)
        respawnSeparator = arguments.find('|', respawnSeparator + 1);

    auto const overrides = ParseStatOverrides(arguments.substr(0, respawnSeparator), true);
    if (!overrides)
        return std::nullopt;

    SpawnSaveOptions options{ *overrides, {}, {}, {} };
    if (respawnSeparator == std::string_view::npos)
        return options;

    std::string_view suffix = arguments.substr(respawnSeparator + 1);
    std::array fields{ &options.RespawnSeconds, &options.CorpseDecaySeconds,
        &options.Overrides.MeleeDamageMinHundredths, &options.Overrides.MeleeDamageMaxHundredths,
        &options.Overrides.MeleeAttackTimeMs };
    std::size_t const count = 1 + std::ranges::count(suffix, '|');
    bool const hasName = count == fields.size() + 1;
    bool const hasCombatFields = hasName || count == fields.size();
    if (count != 1 && count != 2 && !hasCombatFields)
        return std::nullopt;

    for (std::size_t index = 0; index < (hasName ? fields.size() : count); ++index)
    {
        std::size_t const delimiter = suffix.find('|');
        // The legacy corpse form already allows preserving the native respawn delay.
        bool const allowDash = hasCombatFields || (index == 0 && count == 2);
        if (!ParseOptionalNumber(suffix.substr(0, delimiter), allowDash, *fields[index]))
            return std::nullopt;
        if (delimiter != std::string_view::npos)
            suffix.remove_prefix(delimiter + 1);
    }
    if (hasName && suffix != "-")
    {
        options.Name = ParseCreatureName(suffix);
        if (!options.Name)
            return std::nullopt;
    }
    return options;
}

std::optional<std::string> ParseCreatureName(std::string_view encoded)
{
    if (encoded.size() > CreatureSpawnName::MaxLength * 3)
        return std::nullopt;
    auto name = UnescapeField(encoded);
    if (!name || !CreatureSpawnName::IsValid(*name))
        return std::nullopt;
    return name;
}

std::string FormatReply(Request const& request, Reply const& reply)
{
    Reply const bounded = reply.Value.size() <= PayloadBudget ? reply : Reply{ false, "RESPONSE_TOO_LARGE" };
    std::string text = "R|";
    text.append(ProtocolVersion).append("|").append(request.Id);
    text.append(bounded.Ok ? "|OK|" : "|ERR|").append(ModuleVersion).append("|").append(bounded.Value);
    return text;
}

std::string EscapeField(std::string_view field)
{
    std::string escaped;
    escaped.reserve(field.size());
    for (unsigned char c : field)
        AppendEscapedByte(escaped, c);
    return escaped;
}

std::optional<std::string> UnescapeField(std::string_view field)
{
    std::string decoded;
    decoded.reserve(field.size());
    while (!field.empty())
    {
        if (field.front() != '%')
        {
            if (NeedsEscaping(field.front()))
                return std::nullopt;
            decoded.push_back(field.front());
            field.remove_prefix(1);
            continue;
        }

        if (field.size() < 3)
            return std::nullopt;
        int const high = ReadHex(field[1]);
        int const low = ReadHex(field[2]);
        if (high < 0 || low < 0)
            return std::nullopt;
        decoded.push_back(static_cast<char>(high * 16 + low));
        field.remove_prefix(3);
    }
    return decoded;
}

std::string ClipField(std::string_view field, std::size_t encodedLimit)
{
    constexpr std::string_view ellipsis = "...";
    std::string escaped;
    escaped.reserve(std::min(encodedLimit, field.size()));
    std::size_t safeEnd = 0;
    while (!field.empty())
    {
        std::size_t const width = Utf8Width(field);
        std::string_view const character = width ? field.substr(0, width) : "?";
        std::size_t const encodedWidth = NeedsEscaping(character.front()) ? 3 : character.size();
        if (encodedWidth > encodedLimit - escaped.size())
        {
            if (encodedLimit < ellipsis.size())
                return {};
            escaped.resize(safeEnd);
            escaped.append(ellipsis);
            return escaped;
        }

        for (unsigned char c : character)
            AppendEscapedByte(escaped, c);
        if (encodedLimit - escaped.size() >= ellipsis.size())
            safeEnd = escaped.size();
        field.remove_prefix(std::max<std::size_t>(1, width));
    }
    return escaped;
}
}
