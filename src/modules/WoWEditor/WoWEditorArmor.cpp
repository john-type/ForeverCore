#include "WoWEditorArmor.h"
#include "WoWEditorItemCatalog.h"
#include "DB2Stores.h"
#include "GameTables.h"
#include "ItemEnchantmentMgr.h"
#include "ItemTemplate.h"
#include "StringFormat.h"
#include "TransmogMgr.h"
#include "Util.h"
#include <algorithm>
#include <cmath>
#include <limits>

namespace WoWEditor::ItemMaker
{
namespace
{
constexpr std::size_t MaxNameBytes = 64;
constexpr std::size_t MaxFlavorBytes = 96;
constexpr std::array AttributeTypes{ ITEM_MOD_STRENGTH, ITEM_MOD_AGILITY, ITEM_MOD_STAMINA, ITEM_MOD_INTELLECT, ITEM_MOD_SPIRIT };

struct ArmorText
{
    std::string Name;
    std::string Flavor;
};

bool IsSafeText(std::string const& text, std::size_t limit)
{
    std::wstring decoded;
    if (text.size() > limit || !Utf8toWStr(text, decoded))
        return false;

    return std::ranges::none_of(decoded, [](wchar_t character)
    {
        return character < 0x20 || (character >= 0x7f && character <= 0x9f) || character == L'|'
            || character == 0x2028 || character == 0x2029;
    });
}

std::optional<int32> EncodeAttribute(uint32 amount, float points, float multiplier)
{
    if (amount > uint32(std::numeric_limits<int32>::max()) || !std::isfinite(points) || points <= 0.0f
        || !std::isfinite(multiplier) || multiplier <= 0.0f)
        return std::nullopt;

    // Mirror Item::GetItemStatValue and Player::_ApplyItemBonuses for an item with no socket costs.
    auto effective = [points, multiplier](uint32 allocation) -> double
    {
        float value = float(int32(allocation) * points) * 0.0001f;
        value *= multiplier;
        return std::round(value);
    };

    // Prefer the center of the native rounding interval, as the Classic stat importer does.
    double const ideal = std::round(double(amount) * 10000.0 / (double(points) * multiplier));
    if (ideal >= 1.0 && ideal <= std::numeric_limits<int32>::max() && effective(uint32(ideal)) == amount)
        return int32(ideal);

    // At the limits of float precision, search the same monotonic native rounding function.
    uint32 first = 1;
    uint32 last = std::numeric_limits<int32>::max();
    while (first < last)
    {
        uint32 const middle = first + (last - first) / 2;
        if (effective(middle) < amount)
            first = middle + 1;
        else
            last = middle;
    }
    if (effective(first) != amount)
        return std::nullopt;
    return int32(first);
}
}

bool IsSupportedArmorType(uint32 subclass, uint32 slot)
{
    if (subclass < ITEM_SUBCLASS_ARMOR_CLOTH || subclass > ITEM_SUBCLASS_ARMOR_PLATE)
        return false;

    switch (slot)
    {
        case INVTYPE_HEAD:
        case INVTYPE_SHOULDERS:
        case INVTYPE_CHEST:
        case INVTYPE_WAIST:
        case INVTYPE_LEGS:
        case INVTYPE_FEET:
        case INVTYPE_WRISTS:
        case INVTYPE_HANDS:
        case INVTYPE_CLOAK:
        case INVTYPE_ROBE:
            return true;
        default:
            return false;
    }
}

std::optional<ArmorDonor> FindArmorDonor(uint32 itemId)
{
    ItemEntry const* basic = itemId ? sItemStore.LookupEntry(itemId) : nullptr;
    if (!basic || basic->ClassID != ITEM_CLASS_ARMOR || basic->IconFileDataID <= 0
        || !IsSupportedArmorType(basic->SubclassID, uint32(basic->InventoryType)))
        return std::nullopt;

    ItemSparseEntry const* sparse = sItemSparseStore.LookupEntry(itemId);
    if (!sparse || sparse->InventoryType != basic->InventoryType)
        return std::nullopt;

    ItemModifiedAppearanceEntry const* modified = TransmogMgr::GetDefaultItemModifiedAppearance(itemId);
    if (!modified || modified->ItemID != itemId || modified->ItemAppearanceModifierID || modified->ItemAppearanceID <= 0)
        return std::nullopt;
    ItemAppearanceEntry const* appearance = sItemAppearanceStore.LookupEntry(modified->ItemAppearanceID);
    if (!appearance || appearance->ItemDisplayInfoID <= 0)
        return std::nullopt;

    return ArmorDonor{ basic, sparse, modified };
}

std::optional<CompiledArmor> CompileArmor(ArmorDraft const& draft, std::string& error)
{
    error.clear();
    auto reject = [&error](char const* reason) -> std::optional<CompiledArmor>
    {
        error = reason;
        return std::nullopt;
    };

    if (draft.Name.find_first_not_of(' ') == std::string::npos || !IsSafeText(draft.Name, MaxNameBytes))
        return reject("INVALID_NAME");
    if (!IsSafeText(draft.Flavor, MaxFlavorBytes))
        return reject("INVALID_FLAVOR");
    if (draft.Quality > ITEM_QUALITY_EPIC || !IsSupportedArmorType(draft.Subclass, draft.Slot)
        || draft.RequiredLevel > std::numeric_limits<int8>::max() || draft.Bonding > BIND_ON_EQUIP)
        return reject("INVALID_ARMOR");

    auto const donor = FindArmorDonor(draft.Donor);
    if (!donor || !donor->Matches(draft.Subclass, draft.Slot))
        return reject("INVALID_APPEARANCE");

    if (draft.IconFileDataID > uint32(std::numeric_limits<int32>::max())
        || (draft.IconFileDataID && !ItemCatalog::ContainsIcon(draft.IconFileDataID)))
        return reject("INVALID_ICON");

    uint16 const level = draft.ItemLevel ? draft.ItemLevel : donor->Sparse->ItemLevel;
    if (level < MIN_ITEM_LEVEL || level > MAX_ITEM_LEVEL)
        return reject("INVALID_ITEM_LEVEL");

    CompiledArmor result{};
    result.Basic.ClassID = ITEM_CLASS_ARMOR;
    result.Basic.SubclassID = draft.Subclass;
    result.Basic.Material = donor->Basic->Material;
    result.Basic.InventoryType = int8(draft.Slot);
    result.Basic.SoundOverrideSubclassID = donor->Basic->SoundOverrideSubclassID;
    result.Basic.IconFileDataID = draft.IconFileDataID ? int32(draft.IconFileDataID) : donor->Basic->IconFileDataID;
    if (result.Basic.IconFileDataID != donor->Basic->IconFileDataID)
        result.IconOverrideFileDataID = uint32(result.Basic.IconFileDataID);
    result.Basic.ItemGroupSoundsID = donor->Basic->ItemGroupSoundsID;

    result.Sparse.StatModifierBonusStat.fill(-1);
    result.Sparse.Stackable = 1;
    result.Sparse.AllowableRace.RawValue.fill(-1);
    result.Sparse.SellPrice = draft.SellPrice;
    result.Sparse.VendorStackCount = 1;
    result.Sparse.PriceVariance = 1.0f;
    result.Sparse.PriceRandomValue = 1.0f;
    result.Sparse.Flags[1] = ITEM_FLAG2_NO_SOURCE_FOR_ITEM_VISUAL;
    result.Sparse.ItemLevel = level;
    result.Sparse.AllowableClass = -1;
    result.Sparse.Material = donor->Sparse->Material;
    result.Sparse.Bonding = draft.Bonding;
    result.Sparse.RequiredLevel = int8(draft.RequiredLevel);
    result.Sparse.InventoryType = int8(draft.Slot);
    result.Sparse.OverallQualityID = int8(draft.Quality);

    float const points = GetRandomPropertyPoints(level, draft.Quality, draft.Slot, draft.Subclass);
    GtStaminaMultByILvl const* stamina = sStaminaMultByILvlGameTable.GetRow(level);
    float const staminaMultiplier = stamina ? GetIlvlStatMultiplier(stamina, InventoryType(draft.Slot)) : 1.0f;
    std::size_t stat = 0;
    for (std::size_t index = 0; index < AttributeTypes.size(); ++index)
    {
        uint32 const amount = draft.Attributes[index];
        if (!amount)
            continue;
        auto const encoded = EncodeAttribute(amount, points, AttributeTypes[index] == ITEM_MOD_STAMINA ? staminaMultiplier : 1.0f);
        if (!encoded)
            return reject("UNREPRESENTABLE_STAT");
        result.Sparse.StatModifierBonusStat[stat] = AttributeTypes[index];
        result.Sparse.StatPercentEditor[stat++] = *encoded;
    }

    ItemTemplate item{};
    item.BasicData = &result.Basic;
    item.ExtendedData = &result.Sparse;
    result.Armor = item.GetArmor(level);
    if (!result.Armor)
        return reject("INVALID_ARMOR");

    result.Appearance.ItemAppearanceID = donor->ModifiedAppearance->ItemAppearanceID;
    result.Appearance.TransmogSourceTypeEnum = donor->ModifiedAppearance->TransmogSourceTypeEnum;

    auto const text = std::make_shared<ArmorText const>(ArmorText{ draft.Name, draft.Flavor });
    result.Sparse.Display.Str.fill(text->Name.c_str());
    result.Sparse.Description.Str.fill(text->Flavor.c_str());
    result.Sparse.Display1.Str.fill("");
    result.Sparse.Display2.Str.fill("");
    result.Sparse.Display3.Str.fill("");
    result.Text = text;
    return result;
}

std::string CanonicalArmorDraft(ArmorDraft const& draft, CompiledArmor const& rows)
{
    // Receipt version 1 remains byte-for-byte stable for an inherited icon.
    std::string const prefix = rows.IconOverrideFileDataID ? "2/" + std::to_string(rows.IconOverrideFileDataID) : "1";
    return Trinity::StringFormat("{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}:{}{}", prefix, draft.Donor, uint32(draft.Quality),
        uint32(draft.Subclass), uint32(draft.Slot), rows.Sparse.ItemLevel, uint32(draft.RequiredLevel), uint32(draft.Bonding),
        draft.Durability ? std::to_string(*draft.Durability) : "-", draft.SellPrice,
        draft.Attributes[0], draft.Attributes[1], draft.Attributes[2], draft.Attributes[3], draft.Attributes[4],
        draft.Name.size(), draft.Name, draft.Flavor);
}
}
