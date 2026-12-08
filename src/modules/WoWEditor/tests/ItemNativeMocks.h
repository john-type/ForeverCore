#ifndef WOWEDITOR_ITEM_NATIVE_MOCKS_H
#define WOWEDITOR_ITEM_NATIVE_MOCKS_H

#include "CatalogMocks.h"
#include <array>
#include <memory>
#include <optional>
#include <type_traits>

using int8 = std::int8_t;
using uint8 = std::uint8_t;
using uint16 = std::uint16_t;
using uint64 = std::uint64_t;
using int32 = std::int32_t;
using int64 = std::int64_t;
constexpr LocaleConstant LOCALE_enUS = 0;

enum InventoryType
{
    INVTYPE_HEAD = 1, INVTYPE_SHOULDERS = 3, INVTYPE_CHEST = 5, INVTYPE_WAIST = 6, INVTYPE_LEGS = 7,
    INVTYPE_FEET = 8, INVTYPE_WRISTS = 9, INVTYPE_HANDS = 10, INVTYPE_CLOAK = 16, INVTYPE_ROBE = 20, MAX_INVTYPE = 35
};
enum
{
    ITEM_CLASS_ARMOR = 4, ITEM_SUBCLASS_ARMOR_CLOTH = 1, ITEM_SUBCLASS_ARMOR_PLATE = 4, ITEM_QUALITY_EPIC = 4, BIND_ON_EQUIP = 2,
    MIN_ITEM_LEVEL = 1, MAX_ITEM_LEVEL = 1000, MAX_ITEM_QUALITY = 8, MAX_ITEM_PROTO_STATS = 10
};
constexpr int ITEM_FLAG2_NO_SOURCE_FOR_ITEM_VISUAL = 1;
enum
{
    ITEM_MOD_AGILITY = 3, ITEM_MOD_STRENGTH = 4, ITEM_MOD_INTELLECT = 5, ITEM_MOD_SPIRIT = 6, ITEM_MOD_STAMINA = 7,
    ITEM_MOD_EXTRA_ARMOR = 50, ITEM_MOD_AGI_STR_INT = 71, ITEM_MOD_AGI_STR = 72, ITEM_MOD_AGI_INT = 73, ITEM_MOD_STR_INT = 74
};

struct ItemEntry
{
    int32 IconFileDataID = 132955;
    int InventoryType = INVTYPE_HANDS;
    uint8 SubclassID = 2;
    int32 ClassID = ITEM_CLASS_ARMOR;
    uint8 Material = 8;
    int8 SoundOverrideSubclassID = -1;
    uint32 ItemGroupSoundsID = 7;
};

struct ItemLocalizedString
{
    std::array<char const*, 2> Str{};
    char const* operator[](std::size_t locale) const { return Str.at(locale); }
    char const*& operator[](std::size_t locale) { return Str.at(locale); }
};

struct ItemSparseEntry
{
    int InventoryType = INVTYPE_HANDS;
    int OverallQualityID = 2;
    ItemLocalizedString Description{};
    uint32 ID = 0;
    uint16 ItemLevel = 13;
    uint8 RequiredLevel = 10;
    uint8 Bonding = BIND_ON_EQUIP;
    uint8 Material = 8;
    int32 Stackable = 1;
    int32 AllowableClass = -1;
    uint32 SellPrice = 0;
    uint32 VendorStackCount = 1;
    float PriceVariance = 1.0f;
    float PriceRandomValue = 1.0f;
    struct { std::array<int32, 2> RawValue{}; } AllowableRace{};
    std::array<int32, 2> Flags{};
    std::array<int32, MAX_ITEM_PROTO_STATS> StatModifierBonusStat{}, StatPercentEditor{};
    ItemLocalizedString Display{}, Display1{}, Display2{}, Display3{};
};

struct ItemTemplate
{
    ItemEntry const* BasicData = nullptr;
    ItemSparseEntry const* ExtendedData = nullptr;
    uint32 Id = 399589;
    uint32 MaxDurability = 25;
    uint32 OffsetCurve = 0;
    std::array<int32, MAX_ITEM_PROTO_STATS> StatTypes{}, Allocations{};

    uint32 GetId() const { return Id; }
    char const* GetDefaultLocaleName() const { return ExtendedData->Display[LOCALE_enUS] ? ExtendedData->Display[LOCALE_enUS] : ""; }
    char const* GetName(LocaleConstant locale) const
    {
        char const* name = ExtendedData->Display[locale];
        return name && *name ? name : GetDefaultLocaleName();
    }
    uint32 GetClass() const { return ITEM_CLASS_ARMOR; }
    uint32 GetQuality() const { return ExtendedData->OverallQualityID; }
    uint32 GetSubClass() const { return 2; }
    InventoryType GetInventoryType() const { return InventoryType(ExtendedData->InventoryType); }
    uint32 GetBaseItemLevel() const { return 13; }
    int32 GetBaseRequiredLevel() const { return 10; }
    uint32 GetBonding() const { return BIND_ON_EQUIP; }
    uint32 GetSellPrice() const { return 0; }
    uint32 GetArmor(uint32) const { return 41; }
    float GetClassicBonusArmor() const { return 1.0f; }
    uint32 GetPlayerLevelToItemLevelCurveId() const { return 0; }
    uint32 GetItemLevelOffsetCurveId() const { return OffsetCurve; }
    int32 GetStatModifierBonusStat(uint32 index) const { return StatTypes.at(index); }
    int32 GetStatPercentEditor(uint32 index) const { return Allocations.at(index); }
    float GetStatPercentageOfSocket(uint32) const { return 0.0f; }
};

struct ItemAppearanceEntry { int32 ItemDisplayInfoID; };
struct ItemModifiedAppearanceEntry
{
    int32 ItemAppearanceID;
    uint32 ID = 0;
    uint32 ItemID = 0;
    int32 ItemAppearanceModifierID = 0;
    uint8 TransmogSourceTypeEnum = 0;
};
inline CatalogStore<ItemEntry> sItemStore;
struct ItemSparseStore : CatalogStore<ItemSparseEntry>
{
    std::vector<ItemSparseEntry const*> Stock;
    auto begin() const { return Stock.begin(); }
    auto end() const { return Stock.end(); }
};
inline ItemSparseStore sItemSparseStore;
inline CatalogStore<ItemAppearanceEntry> sItemAppearanceStore;
inline CatalogStore<ItemModifiedAppearanceEntry> sItemModifiedAppearanceStore;

namespace TransmogMgr
{
inline auto& ModifiedAppearances = sItemModifiedAppearanceStore;
inline std::unordered_map<uint32, uint32> ModifiedByItem;
inline ItemModifiedAppearanceEntry const* GetDefaultItemModifiedAppearance(uint32 id)
{
    auto const itr = ModifiedByItem.find(id);
    return ModifiedAppearances.LookupEntry(itr == ModifiedByItem.end() ? id : itr->second);
}
}

struct Field
{
    std::optional<uint64> Value;
    bool IsNull() const { return !Value; }
    uint32 GetUInt32() const { return uint32(GetUInt64()); }
    uint64 GetUInt64() const { return Value.value_or(0); }
};
using ManagedItemFields = std::array<Field, 2>;
inline std::vector<ManagedItemFields> ManagedItemRows;
struct ItemQueryResult
{
    Field const* Fetch() const { return Rows.at(Position).data(); }
    bool NextRow() { return ++Position < Rows.size(); }

    std::vector<ManagedItemFields> Rows;
    std::size_t Position = 0;
};
using QueryResult = std::shared_ptr<ItemQueryResult>;
struct HotfixPool
{
    QueryResult Query(std::string_view statement) const
    {
        if (statement.starts_with("SELECT EXISTS"))
            return std::make_shared<ItemQueryResult>(ItemQueryResult{ { ManagedItemFields{ Field{ 1 }, Field{ 1 } } } });
        assert(statement.find("LEFT JOIN woweditor_item") != std::string_view::npos);
        return std::make_shared<ItemQueryResult>(ItemQueryResult{ ManagedItemRows.empty()
            ? std::vector<ManagedItemFields>{ {} } : ManagedItemRows });
    }
};
inline HotfixPool HotfixDatabase;

#define TC_LOG_WARN(...) do {} while (false)

struct GtItemSocketCostPerLevelEntry { float SocketCost; };
struct GtStaminaMultByILvl { float ArmorMultiplier; };

template <typename Entry>
struct ItemGameTable : CatalogStore<Entry>
{
    Entry const* GetRow(uint32 id) const { return this->LookupEntry(id); }
};

inline ItemGameTable<GtItemSocketCostPerLevelEntry> sItemSocketCostPerLevelGameTable;
inline ItemGameTable<GtStaminaMultByILvl> sStaminaMultByILvlGameTable;
inline float GetIlvlStatMultiplier(GtStaminaMultByILvl const* row, InventoryType) { return row->ArmorMultiplier; }
inline float GetRandomPropertyPoints(uint32, uint32, uint32, uint32) { return 2.0f; }
inline uint32 FillMaxDurability(uint32 itemClass, uint32 subclass, uint32 slot, uint32 quality, uint32 level)
{
    assert(itemClass == ITEM_CLASS_ARMOR && subclass == 2 && slot == INVTYPE_HANDS && quality == 2 && level == 13);
    return 25;
}

namespace Trinity
{
inline std::vector<std::string_view> Tokenize(std::string_view input, char delimiter, bool keepEmpty)
{
    std::vector<std::string_view> fields;
    while (true)
    {
        std::size_t const end = input.find(delimiter);
        std::string_view const field = input.substr(0, end);
        if (keepEmpty || !field.empty())
            fields.push_back(field);
        if (end == std::string_view::npos)
            return fields;
        input.remove_prefix(end + 1);
    }
}

template <typename Arg>
std::string FormatValue(Arg const& value)
{
    if constexpr (std::is_convertible_v<Arg, std::string_view>)
        return std::string(value);
    else
        return std::to_string(value);
}

template <typename... Args>
std::string StringFormat(std::string_view format, Args const&... args)
{
    std::string result;
    for (std::string const& value : std::array{ FormatValue(args)... })
    {
        std::size_t const field = format.find("{}");
        assert(field != std::string_view::npos);
        result.append(format.substr(0, field)).append(value);
        format.remove_prefix(field + 2);
    }
    return result.append(format);
}

namespace Impl
{
inline std::string ByteArrayToHexStr(uint8 const* bytes, std::size_t length)
{
    constexpr std::string_view Hex = "0123456789ABCDEF";
    std::string result;
    for (std::size_t index = 0; index < length; ++index)
    {
        result += Hex[bytes[index] >> 4];
        result += Hex[bytes[index] & 15];
    }
    return result;
}
}
}

#endif
