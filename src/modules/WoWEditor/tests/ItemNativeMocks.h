#ifndef WOWEDITOR_ITEM_NATIVE_MOCKS_H
#define WOWEDITOR_ITEM_NATIVE_MOCKS_H

#include "CatalogMocks.h"
#include <array>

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
enum
{
    ITEM_MOD_AGILITY = 3, ITEM_MOD_STRENGTH = 4, ITEM_MOD_INTELLECT = 5, ITEM_MOD_SPIRIT = 6, ITEM_MOD_STAMINA = 7,
    ITEM_MOD_EXTRA_ARMOR = 50, ITEM_MOD_AGI_STR_INT = 71, ITEM_MOD_AGI_STR = 72, ITEM_MOD_AGI_INT = 73, ITEM_MOD_STR_INT = 74
};

struct ItemEntry
{
    int32 IconFileDataID = 132955;
    int InventoryType = INVTYPE_HANDS;
};

struct ItemSparseEntry
{
    int InventoryType = INVTYPE_HANDS;
    int OverallQualityID = 2;
    std::array<char const*, 2> Description{};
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
struct ItemModifiedAppearanceEntry { int32 ItemAppearanceID; };
inline CatalogStore<ItemAppearanceEntry> sItemAppearanceStore;

namespace TransmogMgr
{
inline CatalogStore<ItemModifiedAppearanceEntry> ModifiedAppearances;
inline ItemModifiedAppearanceEntry const* GetDefaultItemModifiedAppearance(uint32 id) { return ModifiedAppearances.LookupEntry(id); }
}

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
inline float GetRandomPropertyPoints(uint32, uint32, InventoryType, uint32) { return 2.0f; }
inline uint32 FillMaxDurability(uint32 itemClass, uint32 subclass, uint32 slot, uint32 quality, uint32 level)
{
    assert(itemClass == ITEM_CLASS_ARMOR && subclass == 2 && slot == INVTYPE_HANDS && quality == 2 && level == 13);
    return 25;
}

namespace Trinity
{
template <typename... Args>
std::string StringFormat(std::string_view format, Args... args)
{
    std::string result;
    for (std::string const& value : std::array{ std::to_string(args)... })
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
