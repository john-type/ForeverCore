#include "WoWEditorCatalog.h"
#include "CreatureData.h"
#include "DB2Stores.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "Util.h"
#include "WorldSession.h"
#include <algorithm>
#include <charconv>
#include <limits>
#include <span>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace WoWEditor::Catalog
{
bool IsVisibleDisplayID(std::uint32_t display)
{
    constexpr uint32 DefaultInvisibleDisplayID = 11686; // CreatureModel::DefaultInvisibleModel.
    constexpr uint32 InvisibleManFileDataID = 124639;
    if (!display || display == DefaultInvisibleDisplayID)
        return false;

    CreatureDisplayInfoEntry const* displayInfo = sCreatureDisplayInfoStore.LookupEntry(display);
    if (!displayInfo)
        return false;

    // Check the configured model directly. The template helpers may return fallback models.
    CreatureModelInfo const* modelInfo = sObjectMgr->GetCreatureModelInfo(display);
    if (!modelInfo || modelInfo->is_trigger)
        return false;

    CreatureModelDataEntry const* modelData = sCreatureModelDataStore.LookupEntry(displayInfo->ModelID);
    return !modelData || modelData->FileDataID != InvisibleManFileDataID;
}

namespace
{
std::vector<uint32> SearchableEntries;
uint32 CatalogRevision = 1;

struct NamedEntry
{
    uint32 Entry;
    std::wstring Name;
    std::wstring BaseName;
    std::string WireRow;
};

struct LocaleCatalog
{
    std::vector<NamedEntry> Entries;
    // Reuse one filter per locale so scrolling does not rescan the index.
    std::wstring LastQuery;
    std::vector<uint32> Matches;
};

std::unordered_map<LocaleConstant, LocaleCatalog> LocaleCatalogs;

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

std::vector<uint32> VisibleDisplays(CreatureTemplate const& creature)
{
    std::vector<uint32> displays;
    std::unordered_set<uint32> seen;
    for (CreatureModel const& model : creature.Models)
    {
        uint32 const display = model.CreatureDisplayID;
        if (IsVisibleDisplayID(display) && seen.insert(display).second)
            displays.push_back(display);
    }

    return displays;
}

std::string SearchRow(uint32 entry, std::string_view name)
{
    return "|" + std::to_string(entry) + "," + ClipField(name, 80);
}

struct SearchQuery
{
    uint32 Cursor;
    uint32 Revision;
    std::optional<uint32> Entry;
    std::wstring Name;
};

std::optional<SearchQuery> ParseSearch(std::string_view args, bool hasRevision = false)
{
    std::size_t const separator = args.find('|');
    if (separator == std::string_view::npos)
        return std::nullopt;

    std::optional<uint32> const cursor = ParseNumber(args.substr(0, separator));
    if (!cursor)
        return std::nullopt;
    args.remove_prefix(separator + 1);

    uint32 revision = 0;
    if (hasRevision)
    {
        std::size_t const revisionEnd = args.find('|');
        std::optional<uint32> const supplied = ParseNumber(args.substr(0, revisionEnd));
        if (revisionEnd == std::string_view::npos || !supplied)
            return std::nullopt;
        revision = *supplied;
        args.remove_prefix(revisionEnd + 1);
    }

    std::optional<std::string> const decoded = UnescapeField(args);
    if (!decoded || decoded->size() > MaxQueryBytes ||
        std::ranges::any_of(*decoded, [](unsigned char c) { return c < 0x20 || c == 0x7F; }))
        return std::nullopt;

    std::string_view query = *decoded;
    if (std::size_t const first = query.find_first_not_of(' '); first != std::string_view::npos)
        query = query.substr(first, query.find_last_not_of(' ') - first + 1);
    else
        query = {};

    if (!query.empty() && std::ranges::all_of(query, [](char c) { return c >= '0' && c <= '9'; }))
    {
        std::optional<uint32> const entry = ParseNumber(query);
        if (!entry || !*entry)
            return std::nullopt;
        return SearchQuery{ *cursor, revision, entry, {} };
    }

    std::wstring folded;
    if (!query.empty())
    {
        if (!Utf8toWStr(query, folded))
            return std::nullopt;
        wstrToLower(folded);
    }

    return SearchQuery{ *cursor, revision, std::nullopt, std::move(folded) };
}

std::string ExactSearchRow(uint32 entry, LocaleConstant localeIndex)
{
    if (!std::ranges::binary_search(SearchableEntries, entry))
        return {};

    if (CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(entry))
        return SearchRow(entry, LocalName(*creature, sObjectMgr->GetCreatureLocale(entry), localeIndex));

    return {};
}

CatalogReply Search(std::string_view args, LocaleConstant localeIndex)
{
    std::optional<SearchQuery> const search = ParseSearch(args);
    if (!search)
        return { false, "BAD_REQUEST" };

    if (search->Entry)
        return { true, *search->Entry > search->Cursor ? "0" + ExactSearchRow(*search->Entry, localeIndex) : "0" };

    std::string rows;
    std::size_t count = 0;
    uint32 last = 0;
    uint32 next = 0;
    for (auto it = std::ranges::upper_bound(SearchableEntries, search->Cursor); it != SearchableEntries.end(); ++it)
    {
        uint32 const entry = *it;
        CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(entry);
        if (!creature)
            continue;

        std::string_view const name = LocalName(*creature, sObjectMgr->GetCreatureLocale(entry), localeIndex);
        if (!search->Name.empty() && !Utf8FitTo(name, search->Name) &&
            (name == creature->Name || !Utf8FitTo(creature->Name, search->Name)))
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

std::wstring FoldName(std::string_view name)
{
    std::wstring folded;
    if (Utf8toWStr(name, folded))
        wstrToLower(folded);
    return folded;
}

LocaleCatalog& GetLocaleCatalog(LocaleConstant localeIndex)
{
    auto const [it, inserted] = LocaleCatalogs.try_emplace(localeIndex);
    LocaleCatalog& catalog = it->second;
    if (!inserted)
        return catalog;

    std::vector<NamedEntry>& entries = catalog.Entries;
    entries.reserve(SearchableEntries.size());
    for (uint32 entry : SearchableEntries)
    {
        CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(entry);
        if (!creature)
            continue;

        std::string_view const name = LocalName(*creature, sObjectMgr->GetCreatureLocale(entry), localeIndex);
        entries.push_back({ entry, FoldName(name), name == creature->Name ? std::wstring{} : FoldName(creature->Name),
            SearchRow(entry, name) });
    }

    std::ranges::sort(entries, [](NamedEntry const& left, NamedEntry const& right)
    {
        return std::tie(left.Name, left.Entry) < std::tie(right.Name, right.Entry);
    });
    return catalog;
}

std::span<uint32 const> GetMatches(LocaleCatalog& catalog, std::wstring_view query)
{
    if (catalog.LastQuery != query)
    {
        catalog.LastQuery = query;
        catalog.Matches.clear();
        for (std::size_t index = 0; index < catalog.Entries.size(); ++index)
        {
            NamedEntry const& entry = catalog.Entries[index];
            if (entry.Name.find(query) != std::wstring::npos || entry.BaseName.find(query) != std::wstring::npos)
                catalog.Matches.push_back(static_cast<uint32>(index));
        }
    }
    return catalog.Matches;
}

CatalogReply Browse(std::string_view args, LocaleConstant localeIndex, bool hasRevision)
{
    std::optional<SearchQuery> const search = ParseSearch(args, hasRevision);
    if (!search)
        return { false, "BAD_REQUEST" };

    if (search->Revision && search->Revision != CatalogRevision)
        return { false, "CATALOG_CHANGED" };

    std::string const revision = hasRevision ? "|" + std::to_string(CatalogRevision) : "";
    std::size_t total;
    std::size_t end;
    std::string rows;
    if (search->Entry)
    {
        rows = ExactSearchRow(*search->Entry, localeIndex);
        total = rows.empty() ? 0 : 1;
        end = total;
        if (search->Cursor > 0)
            rows.clear();
    }
    else
    {
        LocaleCatalog& catalog = GetLocaleCatalog(localeIndex);
        bool const all = search->Name.empty();
        std::span<uint32 const> const matches = all ? std::span<uint32 const>{} : GetMatches(catalog, search->Name);
        total = all ? catalog.Entries.size() : matches.size();
        end = std::min<std::size_t>(search->Cursor, total);

        std::size_t const headerBudget = 2 * MaxEntryFieldBytes + 1 + revision.size();
        for (std::size_t count = 0; end < total && count < MaxSearchRows; ++end, ++count)
        {
            std::string const& row = catalog.Entries[all ? end : matches[end]].WireRow;
            if (headerBudget + rows.size() + row.size() > PayloadBudget)
                break;

            rows.append(row);
        }
    }

    return { true, std::to_string(end < total ? end : 0) + "|" + std::to_string(total) + revision + rows };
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
        "|" + std::to_string(creature->faction) + "|" + std::to_string(VisibleDisplays(*creature).size()) };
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

    std::vector<uint32> const displays = VisibleDisplays(*creature);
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
    if (++CatalogRevision == 0)
        CatalogRevision = 1;
    LocaleCatalogs.clear();
    CreatureTemplateContainer const& creatures = sObjectMgr->GetCreatureTemplates();
    SearchableEntries.clear();
    SearchableEntries.reserve(creatures.size());
    for (auto const& [entry, creature] : creatures)
        if (entry && std::ranges::any_of(creature.Models, IsVisibleDisplayID, &CreatureModel::CreatureDisplayID))
            SearchableEntries.push_back(entry);

    std::ranges::sort(SearchableEntries);
    TC_LOG_INFO("server.loading", ">> WoWEditor creature catalog: {} original, {} excluded, {} remaining.",
        creatures.size(), creatures.size() - SearchableEntries.size(), SearchableEntries.size());
}

CatalogReply Handle(Player& player, std::string_view operation, std::string_view args)
{
    if (operation == "NPC_SEARCH")
        return Search(args, player.GetSession()->GetSessionDbLocaleIndex());
    if (operation == "NPC_CATALOG" || operation == "NPC_CATALOG_SCROLL")
        return Browse(args, player.GetSession()->GetSessionDbLocaleIndex(), operation == "NPC_CATALOG_SCROLL");
    if (operation == "NPC_DETAIL")
        return Detail(args, player.GetSession()->GetSessionDbLocaleIndex());
    if (operation == "NPC_DISPLAYS")
        return Displays(args);

    return { false, "UNKNOWN_OPERATION" };
}
}
