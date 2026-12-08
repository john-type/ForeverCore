#include "ItemNativeMocks.h"
#include "WoWEditorArmor.h"
#include "WoWEditorItemCatalog.h"
#include <span>

namespace
{
std::unordered_map<uint32, ItemTemplate> Templates;

void AddDonor(uint32 id, char const* name, bool original = true, int32 appearance = 7001)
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
    sItemAppearanceStore.Entries.try_emplace(uint32(appearance), ItemAppearanceEntry{ 5406 });
    sItemModifiedAppearanceStore.Entries.emplace(modified, ItemModifiedAppearanceEntry{ appearance, modified, id });
}

void AddConsumable(uint32 id, char const* name, int32 icon)
{
    AddDonor(id, name);
    sItemStore.Entries.at(id).ClassID = 0;
    sItemStore.Entries.at(id).InventoryType = 0;
    sItemStore.Entries.at(id).IconFileDataID = icon;
    sItemSparseStore.Entries.at(id).InventoryType = 0;
    TransmogMgr::ModifiedByItem.erase(id);
}
}

int main()
{
    using namespace WoWEditor;
    using namespace WoWEditor::ItemMaker;

    sItemAppearanceStore.Entries.emplace(7002, ItemAppearanceEntry{ 0 });
    std::string const longName = std::string(90, '%') + "|end";
    AddDonor(101, longName.c_str());
    for (uint32 id = 102; id <= 113; ++id)
        AddDonor(id, longName.c_str(), true, int32(7000 + id));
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
    AddDonor(117, "Second wearer of the same model");
    sItemStore.Entries.at(117).IconFileDataID = 555555;
    AddDonor(120, "Custom Gloves", false);
    sItemSparseStore.Entries.at(120).Display[1] = "Gants, & | Cuir";
    ManagedItemRows.push_back({ Field{ 120 }, Field{ 5120 } });
    AddConsumable(180, "Old Apple", 600001);
    sItemSparseStore.Entries.at(180).Display[1] = "Pomme croquante";
    AddConsumable(181, "Bitter Apple Tonic", 600001);
    for (uint32 id = 200; id < 214; ++id)
        AddConsumable(id, longName.c_str(), int32(700000 + id));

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

    // A valid Custom choice remains exact even though the picker groups it with item 101.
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
    assert(found.size() == 13 && found.front() == 101 && found.back() == 113);
    assert(read("2|10|13|" + revision + "|0").Value == "BAD_REQUEST");
    auto const duplicate = read("2|10|0|0|117");
    assert(duplicate.Ok && Trinity::Tokenize(duplicate.Value, '|', true)[2] == "117,555555,Second wearer of the same model");
    auto const otherSlot = read("2|1|0|0|115");
    assert(otherSlot.Ok && otherSlot.Value.ends_with("|115,132955,Helmet|115,132955,Helmet"));

    auto const largeCandidate = read("2|10|0|0|101");
    assert(largeCandidate.Ok && largeCandidate.Value.size() <= PayloadBudget);
    auto const largeFields = Trinity::Tokenize(largeCandidate.Value, '|', true);
    assert(largeFields.size() >= 4 && largeFields[2].ends_with("...") && largeFields[3].ends_with("..."));

    auto appearances = [&](std::string const& args) { return ItemCatalog::ReadAppearances(owner, args); };
    auto const exactAppearance = appearances("2|10|0|0|120");
    assert(exactAppearance.Ok && exactAppearance.Value.starts_with("0|1|")
        && exactAppearance.Value.ends_with("|120,132955,Gants%2C & %7C Cuir"));
    std::string const appearanceRevision(Trinity::Tokenize(exactAppearance.Value, '|', true)[2]);
    assert(appearances("2|10|0|0|CUSTOM GLOVES").Value == exactAppearance.Value);
    assert(appearances("2|10|0|0|Gants%2C %26 %7C Cuir").Value == exactAppearance.Value);
    assert(appearances("2|10|0|0|same model").Value.ends_with("|117,555555,Second wearer of the same model"));
    assert(appearances("2|10|0|0|115").Value == "0|0|" + appearanceRevision);
    assert(appearances("2|10|0|0|180").Value == "0|0|" + appearanceRevision);
    assert(appearances("2|10|1|" + appearanceRevision + "|120").Value == "0|1|" + appearanceRevision);
    assert(appearances("2|1|0|0|Helmet").Value.ends_with("|115,132955,Helmet"));
    assert(appearances("4|20|0|0|").Value.starts_with("0|0|"));
    assert(appearances("2|11|0|0|").Value == "BAD_REQUEST");
    assert(appearances("2|10|1|0|").Value == "BAD_REQUEST");
    assert(appearances("2|10|0|0|42949672960").Value == "BAD_REQUEST");
    assert(appearances("2|10|0|0|%FF").Value == "BAD_REQUEST");
    assert(appearances("2|10|0|0|%00").Value == "BAD_REQUEST");
    assert(appearances("2|10|0|0|").Value == appearances("2|10|0|0|%25").Value);

    std::vector<uint32> searchedDonors;
    do
    {
        auto const page = appearances("2|10|" + std::to_string(offset) + "|" + appearanceRevision + "|%25");
        auto const parts = Trinity::Tokenize(page.Value, '|', true);
        assert(page.Ok && page.Value.size() <= PayloadBudget && parts.size() >= 4 && parts.size() <= 15);
        assert(parts[1] == "13" && parts[2] == appearanceRevision);
        for (auto const row : std::span(parts).subspan(3))
        {
            auto const columns = Trinity::Tokenize(row, ',', true);
            assert(columns.size() == 3 && columns[1] == "132955" && UnescapeField(columns[2]));
            searchedDonors.push_back(uint32(std::stoul(std::string(columns[0]))));
        }
        uint32 const next = uint32(std::stoul(std::string(parts[0])));
        assert(!next || next == offset + parts.size() - 3);
        offset = next;
        assert(appearances("2|10|0|0|custom gloves").Value == exactAppearance.Value);
    } while (offset);
    assert(searchedDonors == found);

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

    auto icons = [&](std::string const& args) { return ItemCatalog::ReadIcons(owner, args); };
    assert(ItemCatalog::ContainsIcon(132955) && ItemCatalog::ContainsIcon(600001));
    assert(!ItemCatalog::ContainsIcon(0) && !ItemCatalog::ContainsIcon(4294967295u));
    auto const exactIcon = icons("0|0|600001");
    assert(exactIcon.Ok && exactIcon.Value.starts_with("0|1|") && exactIcon.Value.ends_with("|600001,180,Pomme croquante"));
    std::string const iconRevision(Trinity::Tokenize(exactIcon.Value, '|', true)[2]);
    assert(icons("0|0|OLD APPLE").Value == exactIcon.Value);
    assert(icons("0|0|pomme").Value == exactIcon.Value);
    assert(icons("0|0|apple").Value == exactIcon.Value);
    assert(icons("0|0| Tonic ").Value.ends_with("|600001,181,Bitter Apple Tonic"));
    assert(icons("0|0|0").Value == "BAD_REQUEST");
    assert(icons("1|0|600001").Value == "BAD_REQUEST");
    assert(icons("0|0|42949672960").Value == "BAD_REQUEST");
    assert(icons("0|0|%FF").Value == "BAD_REQUEST");
    assert(icons("0|0|%00").Value == "BAD_REQUEST");
    assert(icons("0|0|180").Value.starts_with("0|0|"));
    assert(icons("1|" + iconRevision + "|600001").Value == "0|1|" + iconRevision);

    std::vector<uint32> iconIds;
    do
    {
        auto const reply = icons(std::to_string(offset) + "|" + iconRevision + "|");
        assert(reply.Ok && reply.Value.size() <= PayloadBudget);
        auto const fields = Trinity::Tokenize(reply.Value, '|', true);
        assert(fields.size() >= 4 && fields[1] == "17" && fields[2] == iconRevision);
        for (std::size_t index = 3; index < fields.size(); ++index)
        {
            auto const row = Trinity::Tokenize(fields[index], ',', true);
            assert(row.size() == 3 && UnescapeField(row[2]));
            iconIds.push_back(uint32(std::stoul(std::string(row[0]))));
        }
        uint32 const next = uint32(std::stoul(std::string(fields[0])));
        assert(!next || next == offset + fields.size() - 3);
        offset = next;
    } while (offset);
    assert(iconIds.size() == 17 && iconIds[0] == 132955 && iconIds[1] == 555555 && iconIds[2] == 600001 && iconIds.back() == 700213);

    AddDonor(121, "Fresh custom gloves", false);
    ItemCatalog::Published(121);
    // A new alias affects icon search, while its already listed native model leaves donor pages stable.
    auto const refreshed = read("2|10|0|" + revision + "|121");
    assert(refreshed.Ok && Trinity::Tokenize(refreshed.Value, '|', true)[2] == "121,132955,Fresh custom gloves");
    assert(appearances("2|10|0|" + appearanceRevision + "|custom gloves").Value == "CATALOG_CHANGED");
    auto const matchingAliases = appearances("2|10|0|0|custom gloves");
    assert(matchingAliases.Ok && matchingAliases.Value.starts_with("0|1|")
        && matchingAliases.Value.ends_with("|120,132955,Gants%2C & %7C Cuir"));
    assert(appearances("2|10|0|0|Fresh custom").Value.ends_with("|121,132955,Fresh custom gloves"));
    assert(icons("0|" + iconRevision + "|Fresh custom").Value == "CATALOG_CHANGED");
    assert(icons("0|0|Fresh custom").Value.ends_with("|132955,121,Fresh custom gloves"));

    AddDonor(122, "Another model", false, 7500);
    sItemStore.Entries.at(122).IconFileDataID = 130001;
    ItemCatalog::Published(122);
    assert(ItemCatalog::ContainsIcon(130001));
    assert(read("2|10|0|" + revision + "|122").Value == "CATALOG_CHANGED");
    assert(read("4|20|0|" + emptyRevision + "|0").Value == empty.Value);
}
