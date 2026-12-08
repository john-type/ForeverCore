#ifndef WOWEDITOR_ARMOR_H
#define WOWEDITOR_ARMOR_H

#include "DB2Structure.h"
#include <array>
#include <memory>
#include <optional>
#include <string>

namespace WoWEditor::ItemMaker
{
struct ArmorDraft
{
    std::string Name;
    std::string Flavor;
    uint32 Donor = 0;
    uint8 Quality = 0;
    uint8 Subclass = 0;
    uint8 Slot = 0;
    uint16 ItemLevel = 0;
    uint8 RequiredLevel = 0;
    uint8 Bonding = 0;
    std::optional<uint16> Durability;
    uint32 SellPrice = 0;
    std::array<uint32, 5> Attributes{}; // Strength, Agility, Stamina, Intellect, Spirit.
    uint32 IconFileDataID = 0;
};

struct CompiledArmor
{
    ItemEntry Basic;
    ItemSparseEntry Sparse;
    ItemModifiedAppearanceEntry Appearance;
    // Owns the strings referenced by Sparse's localized fields.
    std::shared_ptr<void const> Text;
    uint32 Armor;
    uint32 IconOverrideFileDataID = 0;
};

struct ArmorDonor
{
    ItemEntry const* Basic;
    ItemSparseEntry const* Sparse;
    ItemModifiedAppearanceEntry const* ModifiedAppearance;

    bool Matches(uint32 subclass, uint32 slot) const { return Basic->SubclassID == subclass && uint32(Basic->InventoryType) == slot; }
};

bool IsSupportedArmorType(uint32 subclass, uint32 slot);
std::optional<ArmorDonor> FindArmorDonor(uint32 itemId);
std::optional<CompiledArmor> CompileArmor(ArmorDraft const& draft, std::string& error);
std::string CanonicalArmorDraft(ArmorDraft const& draft, CompiledArmor const& rows);
}

#endif
