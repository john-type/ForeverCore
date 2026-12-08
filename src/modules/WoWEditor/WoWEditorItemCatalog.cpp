#include "WoWEditorItemCatalog.h"
#include "WoWEditorArmor.h"
#include "DB2Stores.h"
#include "DatabaseEnv.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "TransmogMgr.h"
#include "Util.h"
#include "WorldSession.h"
#include <algorithm>
#include <charconv>
#include <limits>
#include <map>
#include <span>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace WoWEditor::ItemCatalog
{
namespace
{
struct NamedItem
{
    uint32 Id;
    std::wstring Name;
    std::wstring BaseName;
    std::string WireRow;
};

struct LocaleIndex
{
    std::vector<NamedItem> Items;
    std::wstring LastQuery;
    std::vector<std::size_t> Matches;
};

struct Library
{
    std::vector<uint32> ItemIds;
    std::unordered_map<LocaleConstant, LocaleIndex> Locales;
    uint32 Revision = 0;
};

struct DonorEntry
{
    uint32 ItemId;
    uint32 Icon;
};

struct AppearanceAlias
{
    uint32 AppearanceId;
    uint32 Icon;
};

struct AppearanceSearch
{
    std::wstring Query;
    std::vector<DonorEntry> Matches;
};

struct DonorIndex
{
    std::vector<DonorEntry> Entries;
    std::unordered_map<uint32, uint32> ItemsByAppearance;
    std::map<uint32, AppearanceAlias> AliasesByItem;
    std::unordered_map<LocaleConstant, AppearanceSearch> LocaleSearches;
    uint32 Revision = 0;
    uint32 SearchRevision = 0;
};

struct IconSource
{
    uint32 FileDataId;
    uint32 ItemId;
};

struct NamedIconSource
{
    IconSource Source;
    std::wstring Name;
    std::wstring BaseName;
};

struct IconLocaleIndex
{
    std::vector<NamedIconSource> Sources;
    std::wstring LastQuery;
    std::vector<IconSource> Matches;
};

Library Original;
Library Custom;
// Loaded templates and published custom items are immutable on the world thread.
std::map<std::pair<uint8, uint8>, DonorIndex> Donors;
std::map<uint32, std::vector<uint32>> ItemIdsByIcon;
std::vector<IconSource> AllIcons;
std::unordered_map<LocaleConstant, IconLocaleIndex> IconLocales;
uint32 IconRevision = 0;
bool CatalogLoaded = false;
bool ManagedItemsLoaded = false;
uint32 LatestRevision = 0;

constexpr std::size_t MaxQueryBytes = 48;
constexpr std::size_t MaxRows = 12;
constexpr std::size_t MaxNameBytes = 80;
constexpr std::size_t MaxHeaderBytes = 3 * (std::numeric_limits<uint32>::digits10 + 1) + 2;
constexpr std::size_t MaxDonorNameBytes = 64;
constexpr std::size_t MaxDonorHeaderBytes = 2 * (std::numeric_limits<uint32>::digits10 + 1) + 2;
constexpr std::size_t MaxDonorRowBytes = 2 * (std::numeric_limits<uint32>::digits10 + 1) + 2 + MaxDonorNameBytes;
static_assert(MaxHeaderBytes + std::numeric_limits<uint32>::digits10 + 3 + MaxNameBytes <= PayloadBudget);
static_assert(MaxHeaderBytes + 2 * (std::numeric_limits<uint32>::digits10 + 1) + 3 + MaxNameBytes <= PayloadBudget);
static_assert(MaxDonorHeaderBytes + 2 * MaxDonorRowBytes + 1 <= PayloadBudget);

uint32 NextRevision()
{
    if (!++LatestRevision)
        ++LatestRevision;
    return LatestRevision;
}

void Invalidate(Library& library)
{
    library.Revision = NextRevision();
    library.Locales.clear();
}

void IndexDonor(uint32 itemId)
{
    auto const donor = ItemMaker::FindArmorDonor(itemId);
    if (!donor)
        return;

    DonorIndex& index = Donors[{ donor->Basic->SubclassID, uint8(donor->Basic->InventoryType) }];
    uint32 const appearanceId = uint32(donor->ModifiedAppearance->ItemAppearanceID);
    uint32 const icon = uint32(donor->Basic->IconFileDataID);
    if (!index.AliasesByItem.try_emplace(itemId, AppearanceAlias{ appearanceId, icon }).second)
        return;

    index.SearchRevision = NextRevision();
    index.LocaleSearches.clear();
    auto const [appearance, inserted] = index.ItemsByAppearance.try_emplace(appearanceId, itemId);
    if (!inserted)
    {
        if (itemId >= appearance->second)
            return;
        auto const old = std::ranges::lower_bound(index.Entries, appearance->second, {}, &DonorEntry::ItemId);
        index.Entries.erase(old);
        appearance->second = itemId;
    }

    auto const position = std::ranges::lower_bound(index.Entries, itemId, {}, &DonorEntry::ItemId);
    index.Entries.insert(position, { itemId, icon });
    index.Revision = NextRevision();
}

void InvalidateIcons()
{
    IconRevision = NextRevision();
    AllIcons.clear();
    IconLocales.clear();
}

void IndexIcon(ItemTemplate const& item)
{
    if (item.BasicData->IconFileDataID <= 0)
        return;

    auto& ids = ItemIdsByIcon[uint32(item.BasicData->IconFileDataID)];
    auto const position = std::ranges::lower_bound(ids, item.GetId());
    if (position == ids.end() || *position != item.GetId())
    {
        ids.insert(position, item.GetId());
        InvalidateIcons();
    }
}

bool IsPublishedItem(uint32 itemId, uint32 appearanceId)
{
    if (!itemId || !appearanceId || !sObjectMgr->GetItemTemplate(itemId))
        return false;
    ItemModifiedAppearanceEntry const* modified = TransmogMgr::GetDefaultItemModifiedAppearance(itemId);
    if (!modified || modified->ID != appearanceId || modified->ItemID != itemId || modified->ItemAppearanceModifierID
        || sItemModifiedAppearanceStore.LookupEntry(appearanceId) != modified)
        return false;
    ItemAppearanceEntry const* appearance = sItemAppearanceStore.LookupEntry(modified->ItemAppearanceID);
    return appearance && appearance->ItemDisplayInfoID > 0;
}

bool LoadManagedItems(std::unordered_set<uint32>& managed)
{
    QueryResult const schema = HotfixDatabase.Query("SELECT "
        "EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'woweditor_item'), "
        "(SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'woweditor_item' "
        "AND column_name IN ('itemId', 'appearanceId')) = 2");
    if (!schema)
        return false;
    Field const* fields = schema->Fetch();
    if (!fields[0].GetUInt64())
        return true;
    if (!fields[1].GetUInt64())
        return false;

    // A query failure must not make managed items appear in the Original library.
    // The sentinel row distinguishes an empty table from a failed query.
    QueryResult const rows = HotfixDatabase.Query("SELECT i.itemId, i.appearanceId FROM (SELECT 1) AS catalog_seed "
        "LEFT JOIN woweditor_item AS i ON TRUE");
    if (!rows)
        return false;

    do
    {
        fields = rows->Fetch();
        if (fields[0].IsNull())
            continue;

        uint32 const itemId = fields[0].GetUInt32();
        uint32 const appearanceId = fields[1].GetUInt32();
        managed.insert(itemId);
        if (IsPublishedItem(itemId, appearanceId))
            Custom.ItemIds.push_back(itemId);
        else
            TC_LOG_WARN("scripts.woweditor", "WoWEditor item {} is unavailable in the Custom library because its native item or appearance is missing", itemId);
    } while (rows->NextRow());

    std::ranges::sort(Custom.ItemIds);
    Custom.ItemIds.erase(std::unique(Custom.ItemIds.begin(), Custom.ItemIds.end()), Custom.ItemIds.end());
    ManagedItemsLoaded = true;
    return true;
}

std::optional<uint32> ParseUnsigned(std::string_view text)
{
    if (text.empty())
        return std::nullopt;
    uint32 value = 0;
    auto const [end, error] = std::from_chars(text.data(), text.data() + text.size(), value);
    if (error != std::errc{} || end != text.data() + text.size())
        return std::nullopt;
    return value;
}

std::wstring FoldName(std::string_view name)
{
    std::wstring folded;
    if (Utf8toWStr(name, folded))
        wstrToLower(folded);
    return folded;
}

struct SearchQuery
{
    std::optional<uint32> ExactId;
    std::wstring FoldedName;
};

std::optional<SearchQuery> ParseSearchQuery(std::string_view encoded)
{
    auto const decoded = UnescapeField(encoded);
    if (!decoded || decoded->size() > MaxQueryBytes
        || std::ranges::any_of(*decoded, [](unsigned char c) { return c < 0x20 || c == 0x7F; }))
        return std::nullopt;

    std::string_view query = *decoded;
    std::size_t const first = query.find_first_not_of(' ');
    if (first == std::string_view::npos)
        return SearchQuery{};
    query = query.substr(first, query.find_last_not_of(' ') - first + 1);

    if (std::ranges::all_of(query, [](char c) { return c >= '0' && c <= '9'; }))
    {
        auto const id = ParseUnsigned(query);
        if (!id || !*id)
            return std::nullopt;
        return SearchQuery{ id, {} };
    }

    SearchQuery search;
    if (!Utf8toWStr(query, search.FoldedName))
        return std::nullopt;
    wstrToLower(search.FoldedName);
    return search;
}

std::string SearchRow(uint32 itemId, std::string_view name)
{
    std::string const id = std::to_string(itemId);
    return "|" + id + "," + ClipField(name.empty() ? std::string_view(id) : name, MaxNameBytes);
}

std::string DonorRow(DonorEntry const& donor, LocaleConstant locale)
{
    ItemTemplate const* item = sObjectMgr->GetItemTemplate(donor.ItemId);
    std::string const id = std::to_string(donor.ItemId);
    std::string_view const name = item ? item->GetName(locale) : "";
    return id + "," + std::to_string(donor.Icon) + "," + ClipField(name.empty() ? std::string_view(id) : name, MaxDonorNameBytes);
}

std::string IconRow(IconSource const& source, LocaleConstant locale)
{
    ItemTemplate const* item = sObjectMgr->GetItemTemplate(source.ItemId);
    return "|" + std::to_string(source.FileDataId) + "," + std::to_string(source.ItemId) + ","
        + ClipField(item ? item->GetName(locale) : "", MaxNameBytes);
}

template <typename EncodeRow>
CatalogReply Page(std::size_t total, uint32 offset, uint32 revision, EncodeRow encodeRow)
{
    std::size_t end = std::min<std::size_t>(offset, total);
    std::string rows;
    for (std::size_t count = 0; end < total && count < MaxRows; ++count, ++end)
    {
        auto const& row = encodeRow(end);
        if (MaxHeaderBytes + rows.size() + row.size() > PayloadBudget)
            break;
        rows.append(row);
    }

    return { true, std::to_string(end < total ? end : 0) + "|" + std::to_string(total) + "|" + std::to_string(revision) + rows };
}

LocaleIndex& GetLocaleIndex(Library& library, LocaleConstant locale)
{
    auto const [itr, inserted] = library.Locales.try_emplace(locale);
    LocaleIndex& index = itr->second;
    if (!inserted)
        return index;

    index.Items.reserve(library.ItemIds.size());
    for (uint32 itemId : library.ItemIds)
    {
        ItemTemplate const* item = sObjectMgr->GetItemTemplate(itemId);
        if (!item)
            continue;
        std::string_view const name = item->GetName(locale);
        std::string_view const baseName = item->GetDefaultLocaleName();
        index.Items.push_back({ itemId, FoldName(name), name != baseName ? FoldName(baseName) : std::wstring{}, SearchRow(itemId, name) });
    }
    std::ranges::sort(index.Items, [](NamedItem const& left, NamedItem const& right)
    {
        return std::tie(left.Name, left.Id) < std::tie(right.Name, right.Id);
    });
    return index;
}

CatalogReply ReadExact(Library const& library, LocaleConstant locale, uint32 offset, uint32 id)
{
    ItemTemplate const* item = std::ranges::binary_search(library.ItemIds, id) ? sObjectMgr->GetItemTemplate(id) : nullptr;
    std::string const header = (item ? "0|1|" : "0|0|") + std::to_string(library.Revision);
    return { true, item && !offset ? header + SearchRow(id, item->GetName(locale)) : header };
}

CatalogReply ReadPage(Library& library, LocaleConstant locale, uint32 offset, std::wstring const& query)
{
    LocaleIndex& index = GetLocaleIndex(library, locale);
    bool const filtered = !query.empty();
    if (filtered && index.LastQuery != query)
    {
        index.LastQuery = query;
        index.Matches.clear();
        for (std::size_t i = 0; i < index.Items.size(); ++i)
        {
            NamedItem const& item = index.Items[i];
            if (item.Name.find(query) != std::wstring::npos || item.BaseName.find(query) != std::wstring::npos)
                index.Matches.push_back(i);
        }
    }

    std::size_t const total = filtered ? index.Matches.size() : index.Items.size();
    return Page(total, offset, library.Revision, [&](std::size_t indexInPage) -> std::string const&
    {
        return index.Items[filtered ? index.Matches[indexInPage] : indexInPage].WireRow;
    });
}

IconLocaleIndex& GetIconLocaleIndex(LocaleConstant locale)
{
    auto const [itr, inserted] = IconLocales.try_emplace(locale);
    IconLocaleIndex& index = itr->second;
    if (!inserted)
        return index;

    for (auto const& [fileDataId, itemIds] : ItemIdsByIcon)
    {
        for (uint32 itemId : itemIds)
        {
            ItemTemplate const* item = sObjectMgr->GetItemTemplate(itemId);
            if (!item)
                continue;
            std::string_view const name = item->GetName(locale);
            std::string_view const baseName = item->GetDefaultLocaleName();
            index.Sources.push_back({ { fileDataId, itemId }, FoldName(name), name != baseName ? FoldName(baseName) : std::wstring{} });
        }
    }
    return index;
}

std::span<IconSource const> GetMatchingIcons(LocaleConstant locale, std::wstring const& query)
{
    if (query.empty())
    {
        if (AllIcons.empty())
            for (auto const& [fileDataId, itemIds] : ItemIdsByIcon)
                AllIcons.push_back({ fileDataId, itemIds.front() });
        return AllIcons;
    }

    IconLocaleIndex& index = GetIconLocaleIndex(locale);
    if (index.LastQuery != query)
    {
        index.LastQuery = query;
        index.Matches.clear();
        // Sources are ordered by icon and then item ID. Keep the first matching name for each icon.
        for (NamedIconSource const& named : index.Sources)
        {
            if (!index.Matches.empty() && index.Matches.back().FileDataId == named.Source.FileDataId)
                continue;
            if (named.Name.find(query) != std::wstring::npos || named.BaseName.find(query) != std::wstring::npos)
                index.Matches.push_back(named.Source);
        }
    }
    return index.Matches;
}

CatalogReply IconPage(LocaleConstant locale, uint32 offset, std::span<IconSource const> sources)
{
    return Page(sources.size(), offset, IconRevision, [&](std::size_t index) { return IconRow(sources[index], locale); });
}

std::span<DonorEntry const> FindAppearances(DonorIndex& index, LocaleConstant locale, std::wstring const& query)
{
    if (query.empty())
        return index.Entries;

    AppearanceSearch& search = index.LocaleSearches[locale];
    if (search.Query == query)
        return search.Matches;

    search.Query = query;
    search.Matches.clear();
    std::unordered_set<uint32> appearances;
    for (auto const& [itemId, alias] : index.AliasesByItem)
    {
        if (appearances.contains(alias.AppearanceId))
            continue;
        ItemTemplate const* item = sObjectMgr->GetItemTemplate(itemId);
        if (!item)
            continue;
        std::string_view const name = item->GetName(locale);
        std::string_view const baseName = item->GetDefaultLocaleName();
        if (Utf8FitTo(name, query) || (name != baseName && Utf8FitTo(baseName, query)))
        {
            appearances.insert(alias.AppearanceId);
            search.Matches.push_back({ itemId, alias.Icon });
        }
    }
    return search.Matches;
}

CatalogReply AppearancePage(LocaleConstant locale, uint32 offset, uint32 revision, std::span<DonorEntry const> entries)
{
    return Page(entries.size(), offset, revision, [&](std::size_t index) { return "|" + DonorRow(entries[index], locale); });
}
}

void Initialize()
{
    CatalogLoaded = false;
    ManagedItemsLoaded = false;
    Original.ItemIds.clear();
    Custom.ItemIds.clear();
    Donors.clear();
    ItemIdsByIcon.clear();
    Invalidate(Original);
    Invalidate(Custom);
    InvalidateIcons();

    std::unordered_set<uint32> managed;
    if (!LoadManagedItems(managed))
    {
        TC_LOG_WARN("scripts.woweditor", "WoWEditor item libraries are unavailable because the ownership data could not be loaded");
        return;
    }

    for (ItemSparseEntry const* sparse : sItemSparseStore)
    {
        ItemTemplate const* item = sObjectMgr->GetItemTemplate(sparse->ID);
        if (!item)
            continue;
        IndexIcon(*item);
        if (!managed.contains(sparse->ID))
            Original.ItemIds.push_back(sparse->ID);
    }
    std::ranges::sort(Original.ItemIds);
    for (uint32 itemId : Original.ItemIds)
        IndexDonor(itemId);
    for (uint32 itemId : Custom.ItemIds)
    {
        IndexDonor(itemId);
        if (ItemTemplate const* item = sObjectMgr->GetItemTemplate(itemId))
            IndexIcon(*item);
    }
    CatalogLoaded = true;
}

bool Ready()
{
    return CatalogLoaded && ManagedItemsLoaded;
}

bool ContainsCustom(uint32 itemId)
{
    return std::ranges::binary_search(Custom.ItemIds, itemId);
}

bool ContainsIcon(uint32 fileDataId)
{
    return ItemIdsByIcon.contains(fileDataId);
}

void Published(uint32 itemId)
{
    if (!Ready())
        return;

    ItemModifiedAppearanceEntry const* modified = TransmogMgr::GetDefaultItemModifiedAppearance(itemId);
    if (!modified || !IsPublishedItem(itemId, modified->ID))
        return;

    auto position = std::ranges::lower_bound(Custom.ItemIds, itemId);
    if (position != Custom.ItemIds.end() && *position == itemId)
        return;

    Custom.ItemIds.insert(position, itemId);
    Invalidate(Custom);
    IndexDonor(itemId);
    if (ItemTemplate const* item = sObjectMgr->GetItemTemplate(itemId))
        IndexIcon(*item);
    position = std::ranges::lower_bound(Original.ItemIds, itemId);
    if (position != Original.ItemIds.end() && *position == itemId)
    {
        Original.ItemIds.erase(position);
        Invalidate(Original);
    }
}

CatalogReply Read(Player const& player, std::string_view arguments)
{
    if (arguments.size() > PayloadBudget)
        return { false, "BAD_REQUEST" };
    std::vector<std::string_view> const fields = Trinity::Tokenize(arguments, '|', true);
    if (fields.size() != 4 || (fields[0] != "ORIGINAL" && fields[0] != "CUSTOM"))
        return { false, "BAD_REQUEST" };

    std::optional<uint32> const offset = ParseUnsigned(fields[1]);
    std::optional<uint32> const revision = ParseUnsigned(fields[2]);
    auto const search = ParseSearchQuery(fields[3]);
    if (!offset || !revision || (*offset && !*revision) || !search)
        return { false, "BAD_REQUEST" };

    bool const custom = fields[0] == "CUSTOM";
    if (!CatalogLoaded || (custom && !ManagedItemsLoaded))
        return { false, "ITEM_CATALOG_UNAVAILABLE" };

    Library& library = custom ? Custom : Original;
    if (*revision && *revision != library.Revision)
        return { false, "CATALOG_CHANGED" };

    LocaleConstant const locale = player.GetSession()->GetSessionDbcLocale();
    return search->ExactId ? ReadExact(library, locale, *offset, *search->ExactId)
        : ReadPage(library, locale, *offset, search->FoldedName);
}

CatalogReply ReadDonors(Player const& player, std::string_view arguments)
{
    if (arguments.size() > PayloadBudget)
        return { false, "BAD_REQUEST" };
    std::vector<std::string_view> const fields = Trinity::Tokenize(arguments, '|', true);
    if (fields.size() != 5)
        return { false, "BAD_REQUEST" };

    auto const subclass = ParseUnsigned(fields[0]);
    auto const slot = ParseUnsigned(fields[1]);
    auto const offset = ParseUnsigned(fields[2]);
    auto const revision = ParseUnsigned(fields[3]);
    auto const candidate = ParseUnsigned(fields[4]);
    if (!subclass || !slot || !offset || !revision || !candidate || (*offset && !*revision)
        || !ItemMaker::IsSupportedArmorType(*subclass, *slot))
        return { false, "BAD_REQUEST" };
    if (!CatalogLoaded)
        return { false, "ITEM_CATALOG_UNAVAILABLE" };

    DonorIndex& index = Donors[{ uint8(*subclass), uint8(*slot) }];
    if (!index.Revision)
        index.Revision = NextRevision();
    if (*revision && *revision != index.Revision)
        return { false, "CATALOG_CHANGED" };
    if (*offset && *offset >= index.Entries.size())
        return { false, "BAD_REQUEST" };

    LocaleConstant const locale = player.GetSession()->GetSessionDbcLocale();
    std::string selected = "-";
    if (*candidate)
        if (auto const donor = ItemMaker::FindArmorDonor(*candidate); donor && donor->Matches(*subclass, *slot)
            && sObjectMgr->GetItemTemplate(*candidate))
            selected = DonorRow({ *candidate, uint32(donor->Basic->IconFileDataID) }, locale);

    std::size_t end = *offset;
    std::string rows;
    for (std::size_t count = 0; end < index.Entries.size() && count < MaxRows; ++count, ++end)
    {
        std::string const row = DonorRow(index.Entries[end], locale);
        if (MaxDonorHeaderBytes + selected.size() + rows.size() + 1 + row.size() > PayloadBudget)
            break;
        rows.append("|").append(row);
    }

    return { true, std::to_string(end < index.Entries.size() ? end : 0) + "|" + std::to_string(index.Revision) + "|" + selected + rows };
}

CatalogReply ReadAppearances(Player const& player, std::string_view arguments)
{
    if (arguments.size() > PayloadBudget)
        return { false, "BAD_REQUEST" };
    std::vector<std::string_view> const fields = Trinity::Tokenize(arguments, '|', true);
    if (fields.size() != 5)
        return { false, "BAD_REQUEST" };

    auto const subclass = ParseUnsigned(fields[0]);
    auto const slot = ParseUnsigned(fields[1]);
    auto const offset = ParseUnsigned(fields[2]);
    auto const revision = ParseUnsigned(fields[3]);
    auto const search = ParseSearchQuery(fields[4]);
    if (!subclass || !slot || !offset || !revision || !search || (*offset && !*revision)
        || !ItemMaker::IsSupportedArmorType(*subclass, *slot))
        return { false, "BAD_REQUEST" };
    if (!CatalogLoaded)
        return { false, "ITEM_CATALOG_UNAVAILABLE" };

    DonorIndex& index = Donors[{ uint8(*subclass), uint8(*slot) }];
    if (!index.SearchRevision)
        index.SearchRevision = NextRevision();
    if (*revision && *revision != index.SearchRevision)
        return { false, "CATALOG_CHANGED" };

    LocaleConstant const locale = player.GetSession()->GetSessionDbcLocale();
    if (search->ExactId)
    {
        auto const alias = index.AliasesByItem.find(*search->ExactId);
        if (alias == index.AliasesByItem.end())
            return AppearancePage(locale, *offset, index.SearchRevision, {});
        DonorEntry const entry{ alias->first, alias->second.Icon };
        return AppearancePage(locale, *offset, index.SearchRevision, { &entry, 1 });
    }

    return AppearancePage(locale, *offset, index.SearchRevision, FindAppearances(index, locale, search->FoldedName));
}

CatalogReply ReadIcons(Player const& player, std::string_view arguments)
{
    if (arguments.size() > PayloadBudget)
        return { false, "BAD_REQUEST" };
    std::vector<std::string_view> const fields = Trinity::Tokenize(arguments, '|', true);
    if (fields.size() != 3)
        return { false, "BAD_REQUEST" };

    auto const offset = ParseUnsigned(fields[0]);
    auto const revision = ParseUnsigned(fields[1]);
    auto const search = ParseSearchQuery(fields[2]);
    if (!offset || !revision || (*offset && !*revision) || !search)
        return { false, "BAD_REQUEST" };
    if (!CatalogLoaded)
        return { false, "ITEM_CATALOG_UNAVAILABLE" };
    if (*revision && *revision != IconRevision)
        return { false, "CATALOG_CHANGED" };

    LocaleConstant const locale = player.GetSession()->GetSessionDbcLocale();
    if (search->ExactId)
    {
        auto const icon = ItemIdsByIcon.find(*search->ExactId);
        if (icon == ItemIdsByIcon.end())
            return IconPage(locale, *offset, {});
        IconSource const source{ icon->first, icon->second.front() };
        return IconPage(locale, *offset, { &source, 1 });
    }

    return IconPage(locale, *offset, GetMatchingIcons(locale, search->FoldedName));
}
}
