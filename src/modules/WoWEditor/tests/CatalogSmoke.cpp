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
    auto addTemplate = [&](uint32 entry, std::string_view name, uint32 display = 11)
    {
        templates[entry].Name = name;
        templates[entry].Models = { { display } };
    };
    constexpr uint32 invisibleFallback = 11686;
    constexpr uint32 triggerDisplay = 44;
    constexpr uint32 displayWithoutModelInfo = 55;
    constexpr uint32 invisibleDisplay = 61001;
    constexpr uint32 sharedInvisibleDisplay = 61002;
    constexpr uint32 otherInvisibleDisplay = 61003;
    constexpr uint32 invisibleFile = 124639;
    constexpr std::uint16_t visibleModel = 17;
    constexpr std::uint16_t invisibleModel = 49;
    constexpr std::uint16_t otherInvisibleModel = 129;
    constexpr std::uint16_t missingModelData = 73;
    templates[8] = { "Wolf", "Guardian", 1, 2, 3,
        { { 0 }, { 99 }, { invisibleFallback }, { triggerDisplay }, { displayWithoutModelInfo }, { invisibleDisplay },
            { sharedInvisibleDisplay }, { otherInvisibleDisplay }, { 22 }, { 22 }, { 11 } } };
    // Display 11 has alpha 1 but references a visible model file.
    sCreatureDisplayInfoStore.Entries = {
        { 0, { visibleModel } }, { 11, { visibleModel, 1 } }, { 22, { missingModelData } },
        { triggerDisplay, { visibleModel } }, { displayWithoutModelInfo, { visibleModel } }, { invisibleFallback, { visibleModel } },
        { invisibleDisplay, { invisibleModel } }, { sharedInvisibleDisplay, { invisibleModel, 1 } }, { otherInvisibleDisplay, { otherInvisibleModel } },
    };
    sCreatureModelDataStore.Entries = {
        { visibleModel, { invisibleFile - 1 } }, { invisibleModel, { invisibleFile } }, { otherInvisibleModel, { invisibleFile } },
    };
    TestObjectMgr.ModelInfos = {
        { 0, {} }, { 11, {} }, { 22, {} }, { 99, {} }, { triggerDisplay, { true } }, { invisibleFallback, {} },
        { invisibleDisplay, {} }, { sharedInvisibleDisplay, {} }, { otherInvisibleDisplay, {} },
    };
    TestObjectMgr.Locales[8] = { { "", "Loup % | ," }, { "", "Gardien" } };
    templates[9].Name = "Wolf without models";
    addTemplate(10, "Wolf with zero display", 0);
    addTemplate(12, "Wolf with unknown display", 99);
    addTemplate(13, "Wolf with fallback display", invisibleFallback);
    addTemplate(14, "Wolf with trigger display", triggerDisplay);
    addTemplate(15, "Wolf without model data", displayWithoutModelInfo);
    addTemplate(16, "Wolf with invisible choices", invisibleFallback);
    templates[16].Models.push_back({ triggerDisplay });
    addTemplate(17, "Wolf with invisible file", invisibleDisplay);
    addTemplate(18, "Wolf sharing an invisible model", sharedInvisibleDisplay);
    addTemplate(19, "Wolf sharing an invisible file", otherInvisibleDisplay);
    uint32 const hiddenEntries[] = { 9, 10, 12, 13, 14, 15, 16, 17, 18, 19 };
    std::string longName = "Bear È | , ";
    for (std::size_t i = 0; i < 50; ++i)
        longName += "日%";
    std::vector<uint32> bearEntries;
    for (uint32 entry = 100; entry < 125; ++entry)
    {
        bearEntries.push_back(entry);
        addTemplate(entry, longName);
    }
    templates[100].Models = { { invisibleDisplay }, { triggerDisplay } };
    for (uint32 display = 200; display < 221; ++display)
    {
        if (display == 209 || display == 215)
            templates[100].Models.push_back({ otherInvisibleDisplay });
        templates[100].Models.push_back({ display });
        sCreatureDisplayInfoStore.Entries[display] = { visibleModel };
        TestObjectMgr.ModelInfos[display] = {};
    }

    auto checkCatalogLog = [](std::size_t messages, std::size_t original, std::size_t excluded, std::size_t remaining)
    {
        assert(TestCatalogLogs.size() == messages);
        CatalogLog const& log = TestCatalogLogs.back();
        assert(log.Category == "server.loading" && log.Format.find("WoWEditor creature catalog") != std::string_view::npos);
        assert(log.Original == original && log.Excluded == excluded && log.Remaining == remaining);
    };
    Catalog::Initialize();
    checkCatalogLog(1, 36, 10, 26);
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
    succeeds("NPC_DISPLAYS", "8|1", "0|11");
    for (uint32 entry : hiddenEntries)
    {
        std::string const id = std::to_string(entry);
        succeeds("NPC_SEARCH", "0|" + id, "0");
        succeeds("NPC_CATALOG", "0|" + id, "0|0");
        succeeds("NPC_DETAIL", id, id + "|" + templates.at(entry).Name + "||0|0|0|0");
        succeeds("NPC_DISPLAYS", id + "|0", "0");
    }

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
    fails("NPC_DISPLAYS", "999|0", "NOT_FOUND");

    auto collectLegacy = [&](std::string_view query, std::vector<uint32> const& expectedEntries)
    {
        std::size_t index = 0;
        std::string next = "0";
        do
        {
            CatalogReply const page = request("NPC_SEARCH", next + "|" + std::string(query));
            assert(page.Ok);
            auto const rows = Split(page.Value, '|');
            assert(rows.size() > 1 && rows.size() <= 13);
            next = rows[0];
            for (std::size_t i = 1; i < rows.size(); ++i)
            {
                auto const row = Split(rows[i], ',');
                assert(index < expectedEntries.size() && row.size() == 2);
                uint32 const entry = expectedEntries[index++];
                assert(row[0] == std::to_string(entry));
                auto const name = UnescapeField(row[1]);
                std::wstring decoded;
                assert(name && Utf8toWStr(*name, decoded));
                if (entry >= 100 && entry < 125)
                    assert(name->starts_with("Bear È | , ") && name->ends_with("..."));
            }
            assert(next == (index < expectedEntries.size() ? std::to_string(expectedEntries[index - 1]) : "0"));
        } while (next != "0");
        assert(index == expectedEntries.size());
    };

    collectLegacy("bear È", bearEntries);
    std::vector<uint32> visibleByEntry = { 8 };
    visibleByEntry.insert(visibleByEntry.end(), bearEntries.begin(), bearEntries.end());
    collectLegacy("", visibleByEntry);

    uint32 expected = 200;
    std::string next = "0";
    do
    {
        CatalogReply const page = request("NPC_DISPLAYS", "100|" + next);
        assert(page.Ok);
        auto const rows = Split(page.Value, '|');
        next = rows[0];
        assert(rows.size() > 1);
        for (std::size_t i = 1; i < rows.size(); ++i)
            assert(rows[i] == std::to_string(expected++));
        assert(next == (expected < 221 ? std::to_string(expected - 200) : "0"));
    } while (next != "0");
    assert(expected == 221);
    CatalogReply const bearDetail = request("NPC_DETAIL", "100");
    assert(bearDetail.Ok && Split(bearDetail.Value, '|').back() == "21");
    succeeds("NPC_DISPLAYS", "100|21", "0");
    fails("NPC_DISPLAYS", "100|22", "BAD_REQUEST");

    TestObjectMgr.Locales[8].Name[1] = "Renamed";
    succeeds("NPC_SEARCH", "0|renamed", "0|8,Renamed");
    succeeds("NPC_SEARCH", "0|LOUP", "0");

    TestObjectMgr.Locales[8].Name[1] = "Loup % | ,";
    addTemplate(0, "Ignored");
    addTemplate(1, "zulu", 22);
    addTemplate(2, "ALPHA");
    addTemplate(3, "Élan");
    addTemplate(4, "Alpha base");
    addTemplate(71, "Alpha", invisibleFallback);
    addTemplate(135, "Alpha");
    addTemplate(140, "éLAN");
    TestObjectMgr.Locales[4].Name = { "", "Zebra" };
    Catalog::Initialize();
    checkCatalogLog(2, 44, 12, 32);

    succeeds("NPC_CATALOG", "0| 0008  ", "0|1|8,Loup %25 %7C %2C");
    succeeds("NPC_CATALOG", "1|8", "0|1");
    succeeds("NPC_CATALOG", "0|999", "0|0");
    succeeds("NPC_CATALOG", "0|Unknown", "0|0");
    succeeds("NPC_CATALOG", "0|LOUP", "0|1|8,Loup %25 %7C %2C");
    succeeds("NPC_CATALOG", "0|wolf", "0|1|8,Loup %25 %7C %2C");
    succeeds("NPC_CATALOG", "0|alpha", "0|3|2,ALPHA|135,Alpha|4,Zebra");
    succeeds("NPC_CATALOG", "1|alpha", "0|3|135,Alpha|4,Zebra");
    succeeds("NPC_CATALOG", "4294967295|alpha", "0|3");
    succeeds("NPC_CATALOG", "0|éLan", "0|2|3,Élan|140,éLAN");
    succeeds("NPC_SEARCH", "0|alpha", "0|2,ALPHA|4,Zebra|135,Alpha");
    succeeds("NPC_DETAIL", "1", "1|zulu||0|0|0|1");
    succeeds("NPC_DISPLAYS", "1|0", "0|22");
    fails("NPC_CATALOG", "0|4294967296", "BAD_REQUEST");
    fails("NPC_CATALOG", "4294967296|wolf", "BAD_REQUEST");
    fails("NPC_CATALOG", "0|%7Fwolf", "BAD_REQUEST");

    player.Session.Locale = 0;
    succeeds("NPC_CATALOG", "0|LOUP", "0|0");
    succeeds("NPC_CATALOG", "0|wolf", "0|1|8,Wolf");
    succeeds("NPC_CATALOG", "0|alpha", "0|3|2,ALPHA|135,Alpha|4,Alpha base");
    player.Session.Locale = 1;

    std::vector<uint32> alphabetical = { 2, 135 };
    alphabetical.insert(alphabetical.end(), bearEntries.begin(), bearEntries.end());
    alphabetical.insert(alphabetical.end(), { 8, 4, 1, 3, 140 });
    std::string const total = std::to_string(alphabetical.size());

    auto collect = [&](std::string_view query, std::vector<uint32> const& expectedEntries,
        std::size_t offset = 0, std::string_view revision = {})
    {
        std::string_view const operation = revision.empty() ? "NPC_CATALOG" : "NPC_CATALOG_SCROLL";
        std::size_t const firstRow = revision.empty() ? 2 : 3;
        std::string const suffix = revision.empty() ? "|" : "|" + std::string(revision) + "|";
        do
        {
            CatalogReply const page = request(operation, std::to_string(offset) + suffix + std::string(query));
            assert(page.Ok);
            auto const fields = Split(page.Value, '|');
            assert(fields.size() > firstRow && fields.size() <= firstRow + 12);
            assert(fields[1] == std::to_string(expectedEntries.size()));
            assert(revision.empty() || fields[2] == revision);
            for (std::size_t i = firstRow; i < fields.size(); ++i)
            {
                auto const row = Split(fields[i], ',');
                assert(offset < expectedEntries.size() && row.size() == 2 && row[0] == std::to_string(expectedEntries[offset++]));
                auto const name = UnescapeField(row[1]);
                std::wstring decoded;
                assert(name && Utf8toWStr(*name, decoded));
                if (name->starts_with("Bear"))
                    assert(name->starts_with("Bear È | , ") && name->ends_with("..."));
            }
            assert(fields[0] == (offset < expectedEntries.size() ? std::to_string(offset) : "0"));
        } while (offset < expectedEntries.size());
    };

    collect("", alphabetical);
    collect("bear è", bearEntries);
    succeeds("NPC_CATALOG", total + "|", "0|" + total);

    CatalogReply const initialScroll = request("NPC_CATALOG_SCROLL", std::to_string(alphabetical.size() - 3) + "|0|");
    auto const initialFields = Split(initialScroll.Value, '|');
    assert(initialScroll.Ok && initialFields.size() == 6 && initialFields[0] == "0" && initialFields[1] == total);
    std::string const revision(initialFields[2]);
    assert(std::stoul(revision) > 0);
    assert(initialFields[3] == "1,zulu" && initialFields[4] == "3,Élan" && initialFields[5] == "140,éLAN");

    collect("", alphabetical, 20, revision);
    collect("Bear È", bearEntries, 15, revision);
    collect("bear è", bearEntries, 5, revision);
    for (uint32 entry : hiddenEntries)
        succeeds("NPC_CATALOG_SCROLL", "0|" + revision + "|" + std::to_string(entry), "0|0|" + revision);
    succeeds("NPC_CATALOG_SCROLL", "2|" + revision + "|alpha", "0|3|" + revision + "|4,Zebra");
    succeeds("NPC_CATALOG_SCROLL", "0|" + revision + "|wolf", "0|1|" + revision + "|8,Loup %25 %7C %2C");
    succeeds("NPC_CATALOG_SCROLL", "0|" + revision + "|8", "0|1|" + revision + "|8,Loup %25 %7C %2C");
    succeeds("NPC_CATALOG_SCROLL", "1|" + revision + "|8", "0|1|" + revision);
    succeeds("NPC_CATALOG_SCROLL", "0|" + revision + "|Missing search", "0|0|" + revision);
    succeeds("NPC_CATALOG_SCROLL", "4294967295|" + revision + "|", "0|" + total + "|" + revision);
    player.Session.Locale = 0;
    succeeds("NPC_CATALOG_SCROLL", "0|" + revision + "|wolf", "0|1|" + revision + "|8,Wolf");
    player.Session.Locale = 1;
    fails("NPC_CATALOG_SCROLL", "0|0", "BAD_REQUEST");
    fails("NPC_CATALOG_SCROLL", "0||", "BAD_REQUEST");
    fails("NPC_CATALOG_SCROLL", "0|-1|", "BAD_REQUEST");
    fails("NPC_CATALOG_SCROLL", "0|4294967296|", "BAD_REQUEST");
    fails("NPC_CATALOG_SCROLL", "4294967296|0|", "BAD_REQUEST");
    fails("NPC_CATALOG_SCROLL", "0|0|unexpected|field", "BAD_REQUEST");

    templates[2].Models = { { otherInvisibleDisplay } };
    templates[71].Models = { { 11 } };
    TestObjectMgr.Locales[4].Name[1] = "Aardvark";
    Catalog::Initialize();
    checkCatalogLog(3, 44, 12, 32);
    fails("NPC_CATALOG_SCROLL", "0|" + revision + "|8", "CATALOG_CHANGED");
    fails("NPC_CATALOG_SCROLL", "2|" + revision + "|alpha", "CATALOG_CHANGED");
    CatalogReply const reloadedScroll = request("NPC_CATALOG_SCROLL", "0|0|alpha");
    auto const reloadedFields = Split(reloadedScroll.Value, '|');
    assert(reloadedScroll.Ok && reloadedFields.size() == 6 && reloadedFields[2] != revision);
    std::string const reloadedRevision(reloadedFields[2]);
    succeeds("NPC_CATALOG_SCROLL", "1|" + reloadedRevision + "|alpha", "0|3|" + reloadedRevision + "|71,Alpha|135,Alpha");
    succeeds("NPC_CATALOG", "0|alpha", "0|3|4,Aardvark|71,Alpha|135,Alpha");
    succeeds("NPC_SEARCH", "0|alpha", "0|4,Aardvark|71,Alpha|135,Alpha");
    succeeds("NPC_SEARCH", "0|2", "0");
    succeeds("NPC_CATALOG", "0|71", "0|1|71,Alpha");
    succeeds("NPC_CATALOG_SCROLL", "0|" + reloadedRevision + "|2", "0|0|" + reloadedRevision);
    succeeds("NPC_DETAIL", "2", "2|ALPHA||0|0|0|0");
    succeeds("NPC_DISPLAYS", "2|0", "0");
    succeeds("NPC_DISPLAYS", "71|0", "0|11");

    sCreatureDisplayInfoStore.Entries.clear();
    Catalog::Initialize();
    checkCatalogLog(4, 44, 44, 0);
    succeeds("NPC_SEARCH", "0|", "0");
    succeeds("NPC_CATALOG", "0|", "0|0");
    CatalogReply const emptyScroll = request("NPC_CATALOG_SCROLL", "0|0|");
    auto const emptyFields = Split(emptyScroll.Value, '|');
    assert(emptyScroll.Ok && emptyFields.size() == 3 && emptyFields[0] == "0" && emptyFields[1] == "0");
}
