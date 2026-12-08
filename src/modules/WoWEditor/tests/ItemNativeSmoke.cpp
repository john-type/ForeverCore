#include "ItemNativeMocks.h"
#include "WoWEditorItemCatalog.h"
#include "WoWEditorItemNative.h"

bool WoWEditor::ItemCatalog::ContainsCustom(uint32 id)
{
    return id == 399589 || id == 399590;
}

int main()
{
    using namespace WoWEditor::ItemMaker;

    ItemEntry basic;
    std::string const flavor = std::string(95, 'F') + "\xC3\xA9 tail";
    ItemSparseEntry sparse{ INVTYPE_HANDS, 2, { flavor.c_str(), nullptr } };
    ItemTemplate briarwood{ &basic, &sparse };
    briarwood.StatTypes[0] = ITEM_MOD_AGILITY;
    briarwood.StatTypes[1] = ITEM_MOD_STAMINA;
    briarwood.Allocations[0] = 15000;
    briarwood.Allocations[1] = 10000;
    TestObjectMgr.Items[briarwood.Id] = &briarwood;
    TransmogMgr::ModifiedAppearances.Entries.emplace(briarwood.Id, ItemModifiedAppearanceEntry{ 64154 });
    sItemAppearanceStore.Entries.emplace(64154, ItemAppearanceEntry{ 10303 });
    sStaminaMultByILvlGameTable.Entries.emplace(13, GtStaminaMultByILvl{ 1.0f });

    ItemTemplate scaled = briarwood;
    scaled.Id = 399590;
    scaled.OffsetCurve = 1;
    TestObjectMgr.Items[scaled.Id] = &scaled;

    Player owner;
    auto reply = ReadItemDetail(owner, "399589", false);
    assert(reply.Ok && reply.Value == "399589|399589|2|2|10|13|10|2|25|0|42|132955|1|0|3|2|0|0");
    reply = ReadItemDetail(owner, "399590", false);
    assert(reply.Ok && reply.Value.ends_with("|0|-|-|-|-|-"));
    reply = ReadItemDetail(owner, "399589", true);
    std::string expectedFlavor;
    for (unsigned index = 0; index < 95; ++index)
        expectedFlavor += "46";
    assert(reply.Ok && reply.Value == expectedFlavor);
    sparse.Description[1] = "\xC3\xA9";
    assert(ReadItemDetail(owner, "399589", true).Value == "C3A9");
    assert(ReadItemDetail(owner, "0", false).Value == "BAD_REQUEST");
    assert(ReadItemDetail(owner, "399589|1", false).Value == "BAD_REQUEST");
    assert(ReadItemDetail(owner, "399588", false).Value == "NOT_FOUND");
    assert(NaturalArmorDurability(2, INVTYPE_HANDS, 2, 13) == 25);
    assert(NaturalArmorDurability(2, INVTYPE_HANDS, 255, 13) == 0);

    assert(GrantItem(owner, "399589|AAAABBBBCCCCDDDD").Ok);
    reply = GrantItem(owner, "399589|aaaabbbbccccdddd");
    assert(reply.Ok && reply.Value == "399589");
    assert(owner.StoredItems == 1 && owner.Notifications == 1 && owner.LastStoredItem == 399589);

    Player relogged;
    assert(GrantItem(relogged, "399589|aaaabbbbccccdddd").Ok);
    assert(relogged.StoredItems == 0 && relogged.Notifications == 0);
    assert(GrantItem(relogged, "399590|aaaabbbbccccdddd").Value == "GRANT_NONCE_MISMATCH");
    assert(GrantItem(relogged, "3058|aaaabbbbccccddde").Value == "NOT_CUSTOM_ITEM");
    assert(GrantItem(relogged, "399589|aaaabbbbccccdddx").Value == "BAD_REQUEST");

    owner.InventoryFull = true;
    assert(GrantItem(owner, "399589|aaaabbbbccccdddf").Value == "INVENTORY_FULL");
    owner.InventoryFull = false;
    assert(GrantItem(owner, "399589|aaaabbbbccccdddf").Value == "INVENTORY_FULL");
    owner.StoreFails = true;
    assert(GrantItem(owner, "399589|aaaabbbbccccddd0").Value == "GRANT_FAILED");
    owner.StoreFails = false;
    assert(GrantItem(owner, "399589|aaaabbbbccccddd1").Ok);
    assert(owner.StoredItems == 2 && owner.Notifications == 2);

    Player other;
    other.Guid = 2;
    assert(GrantItem(other, "399589|aaaabbbbccccdddd").Ok);
    assert(other.StoredItems == 1 && other.Notifications == 1);
}
