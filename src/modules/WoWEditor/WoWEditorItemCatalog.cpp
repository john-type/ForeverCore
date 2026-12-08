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

struct DonorIndex
{
    std::vector<DonorEntry> Entries;
    uint32 Revision = 0;
};

Library Original;
Library Custom;
// Loaded templates and published custom items are immutable on the world thread.
std::map<std::pair<uint8, uint8>, DonorIndex> Donors;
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
    auto const position = std::ranges::lower_bound(index.Entries, itemId, {}, &DonorEntry::ItemId);
    if (position != index.Entries.end() && position->ItemId == itemId)
        return;

    index.Entries.insert(position, { itemId, uint32(donor->Basic->IconFileDataID) });
    index.Revision = NextRevision();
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
    std::size_t end = std::min<std::size_t>(offset, total);
    std::string rows;
    for (std::size_t count = 0; end < total && count < MaxRows; ++count, ++end)
    {
        std::string const& row = index.Items[filtered ? index.Matches[end] : end].WireRow;
        if (MaxHeaderBytes + rows.size() + row.size() > PayloadBudget)
            break;
        rows.append(row);
    }

    return { true, std::to_string(end < total ? end : 0) + "|" + std::to_string(total) + "|" + std::to_string(library.Revision) + rows };
}
}

void Initialize()
{
    CatalogLoaded = false;
    ManagedItemsLoaded = false;
    Original.ItemIds.clear();
    Custom.ItemIds.clear();
    Donors.clear();
    Invalidate(Original);
    Invalidate(Custom);

    std::unordered_set<uint32> managed;
    if (!LoadManagedItems(managed))
    {
        TC_LOG_WARN("scripts.woweditor", "WoWEditor item libraries are unavailable because the ownership data could not be loaded");
        return;
    }

    for (ItemSparseEntry const* sparse : sItemSparseStore)
        if (!managed.contains(sparse->ID) && sObjectMgr->GetItemTemplate(sparse->ID))
            Original.ItemIds.push_back(sparse->ID);
    std::ranges::sort(Original.ItemIds);
    for (uint32 itemId : Original.ItemIds)
        IndexDonor(itemId);
    for (uint32 itemId : Custom.ItemIds)
        IndexDonor(itemId);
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
    std::optional<std::string> const decoded = UnescapeField(fields[3]);
    if (!offset || !revision || (*offset && !*revision) || !decoded || decoded->size() > MaxQueryBytes
        || std::ranges::any_of(*decoded, [](unsigned char c) { return c < 0x20 || c == 0x7F; }))
        return { false, "BAD_REQUEST" };

    bool const custom = fields[0] == "CUSTOM";
    if (!CatalogLoaded || (custom && !ManagedItemsLoaded))
        return { false, "ITEM_CATALOG_UNAVAILABLE" };

    Library& library = custom ? Custom : Original;
    if (*revision && *revision != library.Revision)
        return { false, "CATALOG_CHANGED" };

    LocaleConstant const locale = player.GetSession()->GetSessionDbcLocale();
    std::string_view query = *decoded;
    std::size_t const first = query.find_first_not_of(' ');
    if (first == std::string_view::npos)
        return ReadPage(library, locale, *offset, {});
    query = query.substr(first, query.find_last_not_of(' ') - first + 1);

    if (std::ranges::all_of(query, [](char c) { return c >= '0' && c <= '9'; }))
    {
        std::optional<uint32> const id = ParseUnsigned(query);
        return id && *id ? ReadExact(library, locale, *offset, *id) : CatalogReply{ false, "BAD_REQUEST" };
    }

    std::wstring folded;
    if (!Utf8toWStr(query, folded))
        return { false, "BAD_REQUEST" };
    wstrToLower(folded);
    return ReadPage(library, locale, *offset, folded);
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
}
