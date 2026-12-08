#include "ItemNativeMocks.h"
#include "WoWEditorArmor.h"
#include "WoWEditorItemCatalog.h"

namespace
{
std::unordered_map<uint32, ItemTemplate> Templates;

void AddDonor(uint32 id, char const* name, bool original = true)
{
    ItemEntry const* basic = &sItemStore.Entries.try_emplace(id).first->second;
    ItemSparseEntry& sparse = sItemSparseStore.Entries.try_emplace(id).first->second;
    sparse.ID = id;
    sparse.Display[0] = name;
    if (original)
        sItemSparseStore.Stock.push_back(&sparse);

    TestObjectMgr.Items[id] = &Templates.emplace(id, ItemTemplate{ basic, &sparse, id }).first->second;
    uint32 const modified = id + 5000;
    TransmogMgr::ModifiedByItem.emplace(id, modified);
    sItemModifiedAppearanceStore.Entries.emplace(modified, ItemModifiedAppearanceEntry{ 7001, modified, id });
}
}

int main()
{
    using namespace WoWEditor;
    using namespace WoWEditor::ItemMaker;

    sItemAppearanceStore.Entries.emplace(7001, ItemAppearanceEntry{ 5406 });
    sItemAppearanceStore.Entries.emplace(7002, ItemAppearanceEntry{ 0 });
    std::string const longName = std::string(90, '%') + "|end";
    for (uint32 id = 101; id <= 113; ++id)
        AddDonor(id, longName.c_str());
    AddDonor(99, "No icon");
    sItemStore.Entries.at(99).IconFileDataID = 0;
    AddDonor(100, "Conflicting slot");
    sItemSparseStore.Entries.at(100).InventoryType = INVTYPE_HEAD;
    AddDonor(114, "No display");
    sItemModifiedAppearanceStore.Entries.at(5114).ItemAppearanceID = 7002;
    AddDonor(115, "Helmet");
    sItemStore.Entries.at(115).InventoryType = INVTYPE_HEAD;
    sItemSparseStore.Entries.at(115).InventoryType = INVTYPE_HEAD;
    AddDonor(116, "Missing appearance");
    TransmogMgr::ModifiedByItem.erase(116);
    AddDonor(120, "Custom Gloves", false);
    sItemSparseStore.Entries.at(120).Display[1] = "Gants, & | Cuir";
    ManagedItemRows.push_back({ Field{ 120 }, Field{ 5120 } });

    ItemCatalog::Initialize();
    assert(ItemCatalog::Ready() && ItemCatalog::ContainsCustom(120));
    Player owner;
    auto read = [&](std::string const& args) { return ItemCatalog::ReadDonors(owner, args); };
    auto const empty = read("4|20|0|0|0");
    assert(empty.Ok && empty.Value.starts_with("0|") && empty.Value.ends_with("|-"));
    std::string const emptyRevision(Trinity::Tokenize(empty.Value, '|', true)[1]);
    assert(read("4|20|1|" + emptyRevision + "|0").Value == "BAD_REQUEST");
    assert(read("2|10|1|0|0").Value == "BAD_REQUEST");
    assert(read("256|10|0|0|0").Value == "BAD_REQUEST");
    assert(read("2|8x|0|0|0").Value == "BAD_REQUEST");
    assert(read("2|11|0|0|0").Value == "BAD_REQUEST");
    assert(read("2|10|42949672960|0|0").Value == "BAD_REQUEST");
    assert(read("2|10|0|0|0|0").Value == "BAD_REQUEST");
    auto const incompatible = read("2|10|0|0|115");
    assert(incompatible.Ok && Trinity::Tokenize(incompatible.Value, '|', true)[2] == "-");

    // Traverse every bounded page while repeating a valid Custom choice from the final page.
    std::vector<uint32> found;
    uint32 offset = 0;
    std::string revision = "0";
    do
    {
        auto const reply = read("2|10|" + std::to_string(offset) + "|" + revision + "|120");
        assert(reply.Ok && reply.Value.size() <= PayloadBudget);
        auto const fields = Trinity::Tokenize(reply.Value, '|', true);
        assert(fields.size() >= 4 && fields[2] == "120,132955,Gants%2C & %7C Cuir");
        if (!offset)
            revision = fields[1];
        assert(revision != "0" && revision == fields[1]);
        for (std::size_t index = 3; index < fields.size(); ++index)
        {
            auto const row = Trinity::Tokenize(fields[index], ',', true);
            assert(row.size() == 3 && row[1] == "132955");
            assert(UnescapeField(row[2]));
            found.push_back(uint32(std::stoul(std::string(row[0]))));
        }
        uint32 const next = uint32(std::stoul(std::string(fields[0])));
        assert(!next || next == offset + fields.size() - 3);
        offset = next;
    } while (offset);
    assert(found.size() == 14 && found.front() == 101 && found[12] == 113 && found.back() == 120);
    assert(read("2|10|14|" + revision + "|0").Value == "BAD_REQUEST");

    auto const largeCandidate = read("2|10|0|0|101");
    assert(largeCandidate.Ok && largeCandidate.Value.size() <= PayloadBudget);
    auto const largeFields = Trinity::Tokenize(largeCandidate.Value, '|', true);
    assert(largeFields.size() >= 4 && largeFields[2].ends_with("...") && largeFields[3].ends_with("..."));

    ArmorDraft draft;
    draft.Name = "Draft Gloves";
    draft.Quality = 2;
    draft.Subclass = 2;
    draft.Slot = INVTYPE_HANDS;
    std::string error;
    for (uint32 id : { 99u, 100u, 114u, 115u, 116u })
    {
        draft.Donor = id;
        assert(!CompileArmor(draft, error) && error == "INVALID_APPEARANCE");
    }
    draft.Donor = 120;
    auto const armor = CompileArmor(draft, error);
    assert(armor && armor->Basic.IconFileDataID == 132955 && armor->Appearance.ItemAppearanceID == 7001);

    ItemCatalog::Published(101);
    assert(read("2|10|0|" + revision + "|101").Ok);
    AddDonor(121, "Fresh custom gloves", false);
    ItemCatalog::Published(121);
    assert(read("2|10|0|" + revision + "|121").Value == "CATALOG_CHANGED");
    auto const refreshed = read("2|10|0|0|121");
    assert(refreshed.Ok && Trinity::Tokenize(refreshed.Value, '|', true)[2] == "121,132955,Fresh custom gloves");
    assert(read("4|20|0|" + emptyRevision + "|0").Value == empty.Value);
}
