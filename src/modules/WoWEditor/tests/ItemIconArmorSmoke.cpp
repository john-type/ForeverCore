#include "ItemNativeMocks.h"
#include "WoWEditorArmor.h"
#include "WoWEditorItemCatalog.h"
#include <limits>

namespace
{
std::unordered_map<uint32, ItemTemplate> Templates;

void AddItem(uint32 id, char const* name, int32 icon, int32 itemClass)
{
    ItemEntry& basic = sItemStore.Entries.try_emplace(id).first->second;
    basic.IconFileDataID = icon;
    basic.ClassID = itemClass;
    ItemSparseEntry& sparse = sItemSparseStore.Entries.try_emplace(id).first->second;
    sparse.ID = id;
    sparse.Display[0] = name;
    sItemSparseStore.Stock.push_back(&sparse);
    TestObjectMgr.Items[id] = &Templates.emplace(id, ItemTemplate{ &basic, &sparse, id }).first->second;
}
}

int main()
{
    using namespace WoWEditor::ItemMaker;

    AddItem(101, "Donor Gloves", 132955, ITEM_CLASS_ARMOR);
    AddItem(102, "Source Weapon", 329152, 2);
    AddItem(103, "Source Trinket", 329153, ITEM_CLASS_ARMOR);
    sItemStore.Entries.at(103).InventoryType = sItemSparseStore.Entries.at(103).InventoryType = 12;
    sItemAppearanceStore.Entries.emplace(7001, ItemAppearanceEntry{ 5406 });
    sItemModifiedAppearanceStore.Entries.emplace(5101, ItemModifiedAppearanceEntry{ 7001, 5101, 101 });
    TransmogMgr::ModifiedByItem.emplace(101, 5101);
    WoWEditor::ItemCatalog::Initialize();

    ArmorDraft draft;
    draft.Name = "Draft/: Gloves";
    draft.Flavor = " /: Flavor";
    draft.Donor = 101;
    draft.Quality = 2;
    draft.Subclass = 2;
    draft.Slot = INVTYPE_HANDS;
    draft.RequiredLevel = 7;
    draft.Bonding = BIND_ON_EQUIP;
    draft.SellPrice = 321;
    draft.Attributes = { 1, 2, 3, 4, 5 };
    std::string error;

    // Existing publications use these exact bytes, even when ItemLevel was left at zero.
    std::string const legacy = "1/101/2/2/10/13/7/2/-/321/1/2/3/4/5/14:Draft/: Gloves /: Flavor";
    auto const inherited = CompileArmor(draft, error);
    assert(inherited && error.empty() && inherited->Basic.IconFileDataID == 132955);
    assert(CanonicalArmorDraft(draft, *inherited) == legacy);

    draft.IconFileDataID = 132955;
    auto const sameIcon = CompileArmor(draft, error);
    assert(sameIcon && CanonicalArmorDraft(draft, *sameIcon) == legacy);

    draft.IconFileDataID = 329152;
    auto const customIcon = CompileArmor(draft, error);
    assert(customIcon && customIcon->Basic.IconFileDataID == 329152);
    assert(customIcon->Appearance.ItemAppearanceID == inherited->Appearance.ItemAppearanceID);
    assert(customIcon->Sparse.StatPercentEditor == inherited->Sparse.StatPercentEditor);
    std::string const canonical = "2/329152/" + legacy.substr(2);
    assert(CanonicalArmorDraft(draft, *customIcon) == canonical);
    draft.ItemLevel = 13;
    assert(CanonicalArmorDraft(draft, *customIcon) == canonical);

    draft.IconFileDataID = 329153;
    auto const otherIcon = CompileArmor(draft, error);
    assert(otherIcon && otherIcon->Basic.IconFileDataID == 329153 && otherIcon->Appearance.ItemAppearanceID == 7001);
    assert(CanonicalArmorDraft(draft, *otherIcon) != canonical);

    // Framing keeps requests distinct even when the concatenated name and flavor match.
    draft.IconFileDataID = 329152;
    draft.Name += ' ';
    draft.Flavor.erase(0, 1);
    auto const movedText = CompileArmor(draft, error);
    assert(movedText && CanonicalArmorDraft(draft, *movedText) != canonical);

    for (uint32 invalid : { 1u, uint32(std::numeric_limits<int32>::max()) + 1u, std::numeric_limits<uint32>::max() })
    {
        draft.IconFileDataID = invalid;
        assert(!CompileArmor(draft, error) && error == "INVALID_ICON");
    }
}
