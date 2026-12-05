#include "WoWEditorCatalog.h"
#include "CreatureData.h"
#include "DB2Stores.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "Util.h"
#include "WorldSession.h"
#include <algorithm>
#include <charconv>
#include <limits>
#include <unordered_set>
#include <vector>

namespace WoWEditor::Catalog
{
namespace
{
std::vector<uint32> Entries;

constexpr std::size_t MaxQueryBytes = 48;
constexpr std::size_t MaxSearchRows = 12;
constexpr std::size_t MaxDisplayRows = 16;
constexpr std::size_t MaxEntryFieldBytes = std::numeric_limits<uint32>::digits10 + 1;

std::optional<uint32> ParseNumber(std::string_view text)
{
    if (text.empty())
        return std::nullopt;

    uint32 value = 0;
    auto const [end, error] = std::from_chars(text.data(), text.data() + text.size(), value);
    if (error != std::errc{} || end != text.data() + text.size())
        return std::nullopt;

    return value;
}

std::string_view LocalName(CreatureTemplate const& creature, CreatureLocale const* locale, LocaleConstant localeIndex)
{
    if (locale)
        if (std::string_view const name = ObjectMgr::GetLocaleString(locale->Name, localeIndex); !name.empty())
            return name;

    return creature.Name;
}

std::vector<uint32> ValidDisplays(CreatureTemplate const& creature)
{
    std::vector<uint32> displays;
    std::unordered_set<uint32> seen;
    for (CreatureModel const& model : creature.Models)
    {
        uint32 const display = model.CreatureDisplayID;
        if (display && sCreatureDisplayInfoStore.LookupEntry(display) && seen.insert(display).second)
            displays.push_back(display);
    }

    return displays;
}

std::string SearchRow(uint32 entry, std::string_view name)
{
    return "|" + std::to_string(entry) + "," + ClipField(name, 80);
}

CatalogReply Search(std::string_view args, LocaleConstant localeIndex)
{
    std::size_t const separator = args.find('|');
    if (separator == std::string_view::npos)
        return { false, "BAD_REQUEST" };

    std::optional<uint32> const after = ParseNumber(args.substr(0, separator));
    std::optional<std::string> const decoded = UnescapeField(args.substr(separator + 1));
    if (!after || !decoded || decoded->size() > MaxQueryBytes ||
        std::ranges::any_of(*decoded, [](unsigned char c) { return c < 0x20 || c == 0x7F; }))
        return { false, "BAD_REQUEST" };

    std::string_view query = *decoded;
    if (std::size_t const first = query.find_first_not_of(' '); first != std::string_view::npos)
        query = query.substr(first, query.find_last_not_of(' ') - first + 1);
    else
        query = {};

    if (!query.empty() && std::ranges::all_of(query, [](char c) { return c >= '0' && c <= '9'; }))
    {
        std::optional<uint32> const entry = ParseNumber(query);
        if (!entry || !*entry)
            return { false, "BAD_REQUEST" };

        if (*entry > *after)
            if (CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(*entry))
                return { true, "0" + SearchRow(*entry, LocalName(*creature, sObjectMgr->GetCreatureLocale(*entry), localeIndex)) };

        return { true, "0" };
    }

    std::wstring folded;
    if (!query.empty())
    {
        if (!Utf8toWStr(query, folded))
            return { false, "BAD_REQUEST" };
        wstrToLower(folded);
    }

    std::string rows;
    std::size_t count = 0;
    uint32 last = 0;
    uint32 next = 0;
    for (auto it = std::upper_bound(Entries.begin(), Entries.end(), *after); it != Entries.end(); ++it)
    {
        uint32 const entry = *it;
        CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(entry);
        if (!creature)
            continue;

        std::string_view const name = LocalName(*creature, sObjectMgr->GetCreatureLocale(entry), localeIndex);
        if (!folded.empty() && !Utf8FitTo(name, folded) && (name == creature->Name || !Utf8FitTo(creature->Name, folded)))
            continue;

        std::string const row = SearchRow(entry, name);
        if (count == MaxSearchRows || MaxEntryFieldBytes + rows.size() + row.size() > PayloadBudget)
        {
            // A matching row that did not fit proves another page exists.
            next = last;
            break;
        }

        rows.append(row);
        last = entry;
        ++count;
    }

    return { true, std::to_string(next) + rows };
}

CatalogReply Detail(std::string_view args, LocaleConstant localeIndex)
{
    std::optional<uint32> const entry = ParseNumber(args);
    if (!entry || !*entry)
        return { false, "BAD_REQUEST" };

    CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(*entry);
    if (!creature)
        return { false, "NOT_FOUND" };

    CreatureLocale const* locale = sObjectMgr->GetCreatureLocale(*entry);
    std::string_view title = creature->SubName;
    if (locale)
        ObjectMgr::GetLocaleString(locale->Title, localeIndex, title);

    return { true, std::to_string(*entry) + "|" + ClipField(LocalName(*creature, locale, localeIndex), 72) + "|" +
        ClipField(title, 55) + "|" + std::to_string(creature->type) + "|" + std::to_string(static_cast<uint32>(creature->Classification)) +
        "|" + std::to_string(creature->faction) + "|" + std::to_string(ValidDisplays(*creature).size()) };
}

CatalogReply Displays(std::string_view args)
{
    std::size_t const separator = args.find('|');
    if (separator == std::string_view::npos)
        return { false, "BAD_REQUEST" };

    std::optional<uint32> const entry = ParseNumber(args.substr(0, separator));
    std::optional<uint32> const index = ParseNumber(args.substr(separator + 1));
    if (!entry || !*entry || !index)
        return { false, "BAD_REQUEST" };

    CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(*entry);
    if (!creature)
        return { false, "NOT_FOUND" };

    std::vector<uint32> const displays = ValidDisplays(*creature);
    if (*index > displays.size())
        return { false, "BAD_REQUEST" };

    std::string rows;
    std::size_t end = *index;
    for (; end < displays.size() && end - *index < MaxDisplayRows; ++end)
    {
        std::string const row = "|" + std::to_string(displays[end]);
        if (MaxEntryFieldBytes + rows.size() + row.size() > PayloadBudget)
            break;

        rows.append(row);
    }

    return { true, std::to_string(end < displays.size() ? end : 0) + rows };
}
}

void Initialize()
{
    CreatureTemplateContainer const& creatures = sObjectMgr->GetCreatureTemplates();
    Entries.clear();
    Entries.reserve(creatures.size());
    for (auto const& [entry, creature] : creatures)
        if (entry)
            Entries.push_back(entry);

    std::sort(Entries.begin(), Entries.end());
}

CatalogReply Handle(Player& player, std::string_view operation, std::string_view args)
{
    if (operation == "NPC_SEARCH")
        return Search(args, player.GetSession()->GetSessionDbLocaleIndex());
    if (operation == "NPC_DETAIL")
        return Detail(args, player.GetSession()->GetSessionDbLocaleIndex());
    if (operation == "NPC_DISPLAYS")
        return Displays(args);

    return { false, "UNKNOWN_OPERATION" };
}
}
