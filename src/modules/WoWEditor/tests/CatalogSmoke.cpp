#include "CatalogMocks.h"
#include "WoWEditorCatalog.h"
#include <cassert>

using namespace WoWEditor;

std::vector<std::string_view> Split(std::string_view fields, char separator)
{
    std::vector<std::string_view> result;
    while (true)
    {
        std::size_t const offset = fields.find(separator);
        result.push_back(fields.substr(0, offset));
        if (offset == std::string_view::npos)
            return result;
        fields.remove_prefix(offset + 1);
    }
}

int main()
{
    Player player;
    auto& templates = TestObjectMgr.Templates;
    templates[8] = { "Wolf", "Guardian", 1, 2, 3, { { 22 }, { 0 }, { 99 }, { 22 }, { 11 } } };
    sCreatureDisplayInfoStore.ValidIDs = { 11, 22 };
    TestObjectMgr.Locales[8] = { { "", "Loup % | ," }, { "", "Gardien" } };
    templates[9].Name = "Missing model";
    std::string longName = "Bear È | , ";
    for (std::size_t i = 0; i < 50; ++i)
        longName += "日%";
    for (uint32 entry = 100; entry < 125; ++entry)
        templates[entry].Name = longName;
    for (uint32 display = 200; display < 221; ++display)
    {
        templates[100].Models.push_back({ display });
        sCreatureDisplayInfoStore.ValidIDs.insert(display);
    }

    Catalog::Initialize();
    auto request = [&](std::string_view op, std::string_view args)
    {
        CatalogReply response = Catalog::Handle(player, op, args);
        assert(response.Value.size() <= PayloadBudget);
        return response;
    };
    auto succeeds = [&](std::string_view op, std::string_view args, std::string_view value)
    {
        CatalogReply const response = request(op, args);
        assert(response.Ok && response.Value == value);
    };
    auto fails = [&](std::string_view op, std::string_view args, std::string_view value)
    {
        CatalogReply const response = request(op, args);
        assert(!response.Ok && response.Value == value);
    };

    std::string const localized = "0|8,Loup %25 %7C %2C";
    succeeds("NPC_SEARCH", "0| 0008  ", localized);
    succeeds("NPC_SEARCH", "0|LOUP", localized);
    succeeds("NPC_SEARCH", "0|wolf", localized);
    succeeds("NPC_SEARCH", "8|8", "0");
    succeeds("NPC_SEARCH", "0|999", "0");
    succeeds("NPC_SEARCH", "0|Unknown", "0");
    succeeds("NPC_DETAIL", "8", "8|Loup %25 %7C %2C|Gardien|1|2|3|2");
    succeeds("NPC_DISPLAYS", "8|0", "0|22|11");
    succeeds("NPC_DISPLAYS", "9|0", "0");

    fails("NPC_SEARCH", "0|0", "BAD_REQUEST");
    fails("NPC_SEARCH", "0|4294967296", "BAD_REQUEST");
    fails("NPC_SEARCH", "4294967296|Wolf", "BAD_REQUEST");
    fails("NPC_SEARCH", "8x|Wolf", "BAD_REQUEST");
    fails("NPC_SEARCH", "0|name|extra", "BAD_REQUEST");
    fails("NPC_SEARCH", "0|%G0", "BAD_REQUEST");
    fails("NPC_SEARCH", "0|%00", "BAD_REQUEST");
    fails("NPC_SEARCH", "0|%FF", "BAD_REQUEST");
    fails("NPC_SEARCH", "0|" + std::string(65, 'x'), "BAD_REQUEST");
    fails("NPC_DETAIL", "999", "NOT_FOUND");
    fails("NPC_DETAIL", "8|0", "BAD_REQUEST");
    fails("NPC_DETAIL", "8x", "BAD_REQUEST");
    fails("NPC_DETAIL", "-1", "BAD_REQUEST");
    fails("NPC_DISPLAYS", "8|3", "BAD_REQUEST");

    uint32 expected = 100;
    std::string next = "0";
    do
    {
        CatalogReply const page = request("NPC_SEARCH", next + "|bear È");
        assert(page.Ok);
        auto const rows = Split(page.Value, '|');
        assert(rows.size() > 1);
        next = rows[0];
        for (std::size_t i = 1; i < rows.size(); ++i)
        {
            auto const row = Split(rows[i], ',');
            assert(row.size() == 2 && row[0] == std::to_string(expected++));
            auto const name = UnescapeField(row[1]);
            std::wstring decoded;
            assert(name && name->starts_with("Bear È | , ") && name->ends_with("...") && Utf8toWStr(*name, decoded));
        }
    } while (next != "0");
    assert(expected == 125);

    expected = 200;
    do
    {
        CatalogReply const page = request("NPC_DISPLAYS", "100|" + next);
        assert(page.Ok);
        auto const rows = Split(page.Value, '|');
        next = rows[0];
        assert(rows.size() > 1);
        for (std::size_t i = 1; i < rows.size(); ++i)
            assert(rows[i] == std::to_string(expected++));
    } while (next != "0");
    assert(expected == 221);

    TestObjectMgr.Locales[8].Name[1] = "Renamed";
    succeeds("NPC_SEARCH", "0|renamed", "0|8,Renamed");
    succeeds("NPC_SEARCH", "0|LOUP", "0");
}
