#ifndef WOW_EDITOR_CATALOG_MOCKS_H
#define WOW_EDITOR_CATALOG_MOCKS_H

#include <cassert>
#include <codecvt>
#include <cstdint>
#include <locale>
#include <stdexcept>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

using uint32 = std::uint32_t;
using LocaleConstant = std::size_t;

struct CreatureModel
{
    uint32 CreatureDisplayID;
};

struct CreatureModelInfo
{
    bool is_trigger = false;
};

struct CreatureTemplate
{
    std::string Name;
    std::string SubName;
    uint32 type = 0;
    uint32 Classification = 0;
    uint32 faction = 0;
    std::vector<CreatureModel> Models;
};

struct CreatureLocale
{
    std::vector<std::string> Name;
    std::vector<std::string> Title;
};

using CreatureTemplateContainer = std::unordered_map<uint32, CreatureTemplate>;

struct ItemTemplate;

struct ObjectMgr
{
    CreatureTemplateContainer const& GetCreatureTemplates() const { return Templates; }
    CreatureTemplate const* GetCreatureTemplate(uint32 entry) const
    {
        auto it = Templates.find(entry);
        return it == Templates.end() ? nullptr : &it->second;
    }
    CreatureLocale const* GetCreatureLocale(uint32 entry) const
    {
        auto it = Locales.find(entry);
        return it == Locales.end() ? nullptr : &it->second;
    }
    CreatureModelInfo const* GetCreatureModelInfo(uint32 display) const
    {
        auto it = ModelInfos.find(display);
        return it == ModelInfos.end() ? nullptr : &it->second;
    }
    ItemTemplate const* GetItemTemplate(uint32 entry) const
    {
        auto it = Items.find(entry);
        return it == Items.end() ? nullptr : it->second;
    }
    static std::string_view GetLocaleString(std::vector<std::string> const& values, LocaleConstant locale)
    {
        return locale < values.size() ? std::string_view(values[locale]) : std::string_view{};
    }
    static void GetLocaleString(std::vector<std::string> const& values, LocaleConstant locale, std::string_view& result)
    {
        if (auto value = GetLocaleString(values, locale); !value.empty())
            result = value;
    }

    CreatureTemplateContainer Templates;
    std::unordered_map<uint32, CreatureLocale> Locales;
    std::unordered_map<uint32, CreatureModelInfo> ModelInfos;
    std::unordered_map<uint32, ItemTemplate const*> Items;
};

inline ObjectMgr TestObjectMgr;
inline ObjectMgr* sObjectMgr = &TestObjectMgr;

struct CreatureDisplayInfoEntry
{
    std::uint16_t ModelID;
    std::uint8_t CreatureModelAlpha = 255;
};

struct CreatureModelDataEntry
{
    uint32 FileDataID;
};

template <typename Entry>
struct CatalogStore
{
    Entry const* LookupEntry(uint32 id) const
    {
        auto it = Entries.find(id);
        return it == Entries.end() ? nullptr : &it->second;
    }

    std::unordered_map<uint32, Entry> Entries;
};

inline CatalogStore<CreatureDisplayInfoEntry> sCreatureDisplayInfoStore;
inline CatalogStore<CreatureModelDataEntry> sCreatureModelDataStore;

struct CatalogLog
{
    std::string_view Category;
    std::string_view Format;
    std::size_t Original;
    std::size_t Excluded;
    std::size_t Remaining;
};

inline std::vector<CatalogLog> TestCatalogLogs;

inline void RecordCatalogLog(std::string_view category, std::string_view format,
    std::size_t original, std::size_t excluded, std::size_t remaining)
{
    TestCatalogLogs.push_back({ category, format, original, excluded, remaining });
}

#define TC_LOG_INFO(...) RecordCatalogLog(__VA_ARGS__)

struct WorldSession
{
    LocaleConstant GetSessionDbLocaleIndex() const { return Locale; }
    LocaleConstant GetSessionDbcLocale() const { return Locale; }

    LocaleConstant Locale = 1;
};

struct Item { };
using ItemPosCountVec = std::vector<uint32>;
using ObjectGuid = std::uint64_t;
enum { NULL_BAG = 255, NULL_SLOT = 255, EQUIP_ERR_OK = 0 };

struct Player
{
    WorldSession const* GetSession() const { return &Session; }
    ObjectGuid GetGUID() const { return Guid; }
    bool IsInWorld() const { return InWorld; }

    int CanStoreNewItem(int bag, int slot, ItemPosCountVec& positions, uint32, uint32 quantity) const
    {
        assert(bag == NULL_BAG && slot == NULL_SLOT && quantity == 1);
        if (InventoryFull)
            return 1;
        positions.push_back(quantity);
        return EQUIP_ERR_OK;
    }

    Item* StoreNewItem(ItemPosCountVec const& positions, uint32 id, bool update)
    {
        assert(positions.size() == 1 && positions.front() == 1 && update);
        if (StoreFails)
            return nullptr;
        LastStoredItem = id;
        ++StoredItems;
        return &StoredItem;
    }

    void SendNewItem(Item* item, uint32 quantity, bool pushed, bool created)
    {
        assert(item == &StoredItem && quantity == 1 && !pushed && created);
        ++Notifications;
    }

    WorldSession Session;
    ObjectGuid Guid = 1;
    bool InWorld = true;
    bool InventoryFull = false;
    bool StoreFails = false;
    Item StoredItem;
    uint32 LastStoredItem = 0;
    unsigned StoredItems = 0;
    unsigned Notifications = 0;
};

inline bool Utf8toWStr(std::string_view text, std::wstring& result)
{
    try
    {
        std::wstring_convert<std::codecvt_utf8<wchar_t>> converter;
        result = converter.from_bytes(text.data(), text.data() + text.size());
        return converter.converted() == text.size();
    }
    catch (std::range_error const&)
    {
        return false;
    }
}

inline void wstrToLower(std::wstring& text)
{
    for (wchar_t& letter : text)
        if ((letter >= L'A' && letter <= L'Z') || (letter >= 0x00C0 && letter <= 0x00D6) ||
            (letter >= 0x00D8 && letter <= 0x00DE))
            letter += 0x0020;
}

inline bool Utf8FitTo(std::string_view text, std::wstring_view search)
{
    std::wstring decoded;
    if (!Utf8toWStr(text, decoded))
        return false;

    wstrToLower(decoded);
    return decoded.find(search) != std::wstring::npos;
}

#endif
