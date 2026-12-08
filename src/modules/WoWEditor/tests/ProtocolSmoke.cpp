#include "WoWEditorProtocol.h"

#include <cassert>
#include <string>

static std::string Reply(std::string_view message, bool enabled = true, bool authorized = true, bool spawnStatsAvailable = false,
    bool spawnNameAvailable = false, bool spawnStatRangesAvailable = false, bool itemMakerAvailable = false)
{
    auto const request = WoWEditor::ParseRequest(message);
    if (!request)
        return {};
    return WoWEditor::FormatReply(*request,
        WoWEditor::GetReply(*request, enabled, authorized, spawnStatsAvailable, spawnNameAvailable, spawnStatRangesAvailable, itemMakerAvailable));
}

int main()
{
    assert(Reply("Q|1|0123abcd|HELLO") == "R|1|0123abcd|OK|0.2.10|HELLO");
    assert(Reply("Q|1|0123abcd|PING") == "R|1|0123abcd|OK|0.2.10|PONG");
    assert(Reply("Q|1|0123abcd|GET_CAPABILITIES") == "R|1|0123abcd|OK|0.2.10|HELLO,PING,GET_CAPABILITIES");
    assert(Reply("Q|1|0123abcd|PING", false) == "R|1|0123abcd|ERR|0.2.10|DISABLED");
    assert(Reply("Q|1|0123abcd|PING", true, false) == "R|1|0123abcd|ERR|0.2.10|FORBIDDEN");
    assert(Reply("Q|99|0123abcd|PING") == "R|1|0123abcd|ERR|0.2.10|VERSION_MISMATCH");
    assert(Reply("Q|1|0123abcd|OTHER") == "R|1|0123abcd|ERR|0.2.10|UNKNOWN_OPERATION");
    assert(Reply("Q|1|0123abcd|PING|x") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply("Q|x|0123abcd|PING") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply(std::string("Q|1|0123abcd|") + std::string(65, 'A')) == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply("Q|1|0123abcD|PING").empty());
    assert(Reply("R|1|0123abcd|OK|0.2.10|PONG").empty());
    std::string const capabilities = Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES");
    assert(capabilities.find("NPC_SEARCH,NPC_CATALOG,NPC_DETAIL") != std::string::npos);
    assert(capabilities.ends_with(",NPC_CATALOG_SCROLL,PREVIEW_SET,RSP"));
    assert(capabilities.find(",NPC_INSPECT,SPAWN_INSPECT,") != std::string::npos);
    assert(Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES", true, true, true) == capabilities + ",NPC_STATS");
    assert(Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES", true, true, true, true) == capabilities + ",NPC_STATS");
    assert(Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES", true, false, true) == "R|1|0123abcd|ERR|0.2.10|FORBIDDEN");
    constexpr std::string_view nameCapabilities = "Q|1|0123abcd|GET_NAME_CAPABILITIES";
    auto const nameRequest = WoWEditor::ParseRequest(nameCapabilities);
    assert(nameRequest && nameRequest->Error.empty() && WoWEditor::GetRoute(nameRequest->Operation) == WoWEditor::Route::Control);
    assert(Reply(nameCapabilities) == "R|1|0123abcd|ERR|0.2.10|NAME_UNAVAILABLE");
    assert(Reply(nameCapabilities, true, true, false, true) == "R|1|0123abcd|OK|0.2.10|SPAWN_NAME");
    assert(Reply(nameCapabilities, true, false, false, true) == "R|1|0123abcd|ERR|0.2.10|FORBIDDEN");
    assert(Reply(nameCapabilities, false, true, false, true) == "R|1|0123abcd|ERR|0.2.10|DISABLED");
    assert(Reply("Q|1|0123abcd|GET_NAME_CAPABILITIES|extra") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    constexpr std::string_view rangeCapabilities = "Q|1|0123abcd|GET_STAT_RANGE_CAPABILITIES";
    assert(Reply(rangeCapabilities) == "R|1|0123abcd|ERR|0.2.10|STAT_RANGES_UNAVAILABLE");
    assert(Reply(rangeCapabilities, true, true, true, true, true) ==
        "R|1|0123abcd|OK|0.2.10|NPC_STATS_RANGE,NPC_COMBAT_RANGE,STAT_RANGES");
    assert(Reply(rangeCapabilities, true, false, true, true, true) == "R|1|0123abcd|ERR|0.2.10|FORBIDDEN");
    assert(Reply(rangeCapabilities, false, true, true, true, true) == "R|1|0123abcd|ERR|0.2.10|DISABLED");
    assert(Reply("Q|1|0123abcd|GET_STAT_RANGE_CAPABILITIES|extra") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES", true, true, true, true, true) == capabilities + ",NPC_STATS");
    constexpr std::string_view itemCapabilities = "Q|1|0123abcd|GET_ITEM_MAKER_CAPABILITIES";
    assert(Reply(itemCapabilities) == "R|1|0123abcd|ERR|0.2.10|ITEM_MAKER_UNAVAILABLE");
    assert(Reply(itemCapabilities, true, true, false, false, false, true) ==
        "R|1|0123abcd|OK|0.2.10|ITEM_CATALOG,ITEM_DETAIL,ITEM_DETAIL_TEXT,ITEM_PREVIEW,ITEM_TEXT,ITEM_PUBLISH,ITEM_PUBLISH_STATUS,ITEM_CANCEL,ITEM_GRANT,ITEM_DONORS,ITEM_ICONS,ITEM_APPEARANCES");
    assert(Reply(itemCapabilities, false, true, false, false, false, true) == "R|1|0123abcd|ERR|0.2.10|DISABLED");
    assert(Reply(itemCapabilities, true, false, false, false, false, true) == "R|1|0123abcd|ERR|0.2.10|FORBIDDEN");
    assert(Reply("Q|1|0123abcd|GET_ITEM_MAKER_CAPABILITIES|extra") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES", true, true, true, true, true, true) == capabilities + ",NPC_STATS");
    auto const itemCatalog = WoWEditor::ParseRequest("Q|1|0123abcd|ITEM_CATALOG|ORIGINAL|0|0|Oakwood%2C%20Gloves");
    assert(itemCatalog && itemCatalog->Error.empty() && itemCatalog->Arguments == "ORIGINAL|0|0|Oakwood%2C%20Gloves"
        && WoWEditor::GetRoute(itemCatalog->Operation) == WoWEditor::Route::ItemCatalog);
    assert(Reply("Q|1|0123abcd|ITEM_CATALOG") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply(std::string("Q|1|0123abcd|ITEM_CATALOG|CUSTOM|0|0|") + std::string(240, 'A')) == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");

    constexpr std::string_view itemDonors = "Q|1|0123abcd|ITEM_DONORS|2|10|0|0|2312";
    auto const itemDonorsRequest = WoWEditor::ParseRequest(itemDonors);
    assert(itemDonorsRequest && itemDonorsRequest->Error.empty() && itemDonorsRequest->Arguments == "2|10|0|0|2312"
        && WoWEditor::GetRoute(itemDonorsRequest->Operation) == WoWEditor::Route::ItemRead);
    assert(Reply("Q|1|0123abcd|ITEM_DONORS") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    std::string maxSizeDonors(itemDonors);
    maxSizeDonors.resize(240, '0');
    assert(WoWEditor::ParseRequest(maxSizeDonors)->Error.empty());
    assert(Reply(maxSizeDonors + "0") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");

    constexpr std::string_view itemIcons = "Q|1|0123abcd|ITEM_ICONS|0|0|Forest%2C Leather";
    auto const itemIconsRequest = WoWEditor::ParseRequest(itemIcons);
    assert(itemIconsRequest && itemIconsRequest->Error.empty() && itemIconsRequest->Arguments == "0|0|Forest%2C Leather"
        && WoWEditor::GetRoute(itemIconsRequest->Operation) == WoWEditor::Route::ItemRead);
    auto const allIconsRequest = WoWEditor::ParseRequest("Q|1|0123abcd|ITEM_ICONS|0|0|");
    assert(allIconsRequest && allIconsRequest->Error.empty() && allIconsRequest->Arguments == "0|0|");
    assert(Reply("Q|1|0123abcd|ITEM_ICONS") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    std::string maxSizeIcons(itemIcons);
    maxSizeIcons.resize(240, 'x');
    assert(WoWEditor::ParseRequest(maxSizeIcons)->Error.empty());
    assert(Reply(maxSizeIcons + "x") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");

    constexpr std::string_view itemAppearances = "Q|1|0123abcd|ITEM_APPEARANCES|2|10|0|0|Forest%2C Leather";
    auto const appearanceRequest = WoWEditor::ParseRequest(itemAppearances);
    assert(appearanceRequest && appearanceRequest->Error.empty() && appearanceRequest->Arguments == "2|10|0|0|Forest%2C Leather"
        && WoWEditor::GetRoute(appearanceRequest->Operation) == WoWEditor::Route::ItemRead);
    auto const allAppearances = WoWEditor::ParseRequest("Q|1|0123abcd|ITEM_APPEARANCES|2|10|0|0|");
    assert(allAppearances && allAppearances->Error.empty() && allAppearances->Arguments == "2|10|0|0|");
    assert(Reply("Q|1|0123abcd|ITEM_APPEARANCES") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    std::string maxSizeAppearances(itemAppearances);
    maxSizeAppearances.resize(240, 'x');
    assert(WoWEditor::ParseRequest(maxSizeAppearances)->Error.empty());
    assert(Reply(maxSizeAppearances + "x") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");

    for (std::string_view operation : { "ITEM_DETAIL", "ITEM_DETAIL_TEXT", "ITEM_PREVIEW", "ITEM_PUBLISH_STATUS",
        "ITEM_TEXT", "ITEM_PUBLISH", "ITEM_CANCEL", "ITEM_GRANT" })
    {
        using WoWEditor::Route;
        Route const expected = operation == "ITEM_DETAIL" || operation == "ITEM_DETAIL_TEXT" ||
            operation == "ITEM_PREVIEW" || operation == "ITEM_PUBLISH_STATUS" ? Route::ItemRead : Route::ItemMutation;
        std::string const prefix = std::string("Q|1|0123abcd|") + std::string(operation);
        std::string const message = prefix + "|exact|arguments";
        auto const parsed = WoWEditor::ParseRequest(message);
        assert(parsed && parsed->Error.empty() && parsed->Operation == operation && parsed->Arguments == "exact|arguments");
        assert(WoWEditor::GetRoute(parsed->Operation) == expected);
        assert(Reply(prefix) == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    }
    std::string itemText = "Q|1|0123abcd|ITEM_TEXT|0123456789abcdef|F|";
    itemText.resize(240, 'a');
    assert(WoWEditor::ParseRequest(itemText)->Error.empty());
    assert(Reply(itemText + "a") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");

    auto const inspect = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_INSPECT|448|COMBAT|0");
    assert(inspect && inspect->Error.empty() && inspect->Arguments == "448|COMBAT|0"
        && WoWEditor::GetRoute(inspect->Operation) == WoWEditor::Route::Catalog);
    assert(WoWEditor::GetRoute("SPAWN_INSPECT") == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|SPAWN_INSPECT") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    auto const respawn = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_RESPAWN|448");
    assert(respawn && respawn->Error.empty() && respawn->Arguments == "448"
        && WoWEditor::GetRoute(respawn->Operation) == WoWEditor::Route::Catalog);
    auto const savedRespawn = WoWEditor::ParseRequest("Q|1|0123abcd|SPAWN_RESPAWN|18446744073709551613");
    assert(savedRespawn && savedRespawn->Error.empty() && savedRespawn->Arguments == "18446744073709551613"
        && WoWEditor::GetRoute(savedRespawn->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|SPAWN_RESPAWN") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    auto const corpse = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_CORPSE|448");
    assert(corpse && corpse->Error.empty() && corpse->Arguments == "448"
        && WoWEditor::GetRoute(corpse->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_CORPSE") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    auto const combatDefaults = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_COMBAT_DEFAULTS|448|-|1750");
    assert(combatDefaults && combatDefaults->Error.empty() && combatDefaults->Arguments == "448|-|1750"
        && WoWEditor::GetRoute(combatDefaults->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_COMBAT_DEFAULTS") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");

    auto const search = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_SEARCH|0|Moon%7CBear");
    assert(search && search->Error.empty() && search->Arguments == "0|Moon%7CBear");
    assert(WoWEditor::GetRoute(search->Operation) == WoWEditor::Route::Catalog);
    auto const catalog = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_CATALOG|0|");
    assert(catalog && catalog->Error.empty() && catalog->Arguments == "0|" && WoWEditor::GetRoute(catalog->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_CATALOG") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    auto const scroll = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_CATALOG_SCROLL|189400|17|Moon%7CBear");
    assert(scroll && scroll->Error.empty() && scroll->Arguments == "189400|17|Moon%7CBear");
    assert(WoWEditor::GetRoute(scroll->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_CATALOG_SCROLL") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(WoWEditor::GetRoute("DELETE_CONFIRM") == WoWEditor::Route::Placement);
    auto const placement = WoWEditor::ParseRequest("Q|1|0123abcd|PREVIEW_SET|preview|1|-12|22|-1|360");
    assert(placement && placement->Error.empty() && placement->Arguments == "preview|1|-12|22|-1|360"
        && WoWEditor::GetRoute(placement->Operation) == WoWEditor::Route::Placement);
    assert(Reply("Q|1|0123abcd|PREVIEW_SET") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    for (std::string arguments : { "448|0", "448|0|Riverpaw%20Watchman%27s-Guard" })
    {
        std::string const wire = "Q|1|0123abcd|PREVIEW_START|" + arguments;
        auto const start = WoWEditor::ParseRequest(wire);
        assert(start && start->Error.empty() && start->Arguments == arguments
            && WoWEditor::GetRoute(start->Operation) == WoWEditor::Route::Placement);
    }
    for (std::string arguments : { "preview|Riverpaw%20Watchman%27s-Guard", "preview|-" })
    {
        std::string const wire = "Q|1|0123abcd|PREVIEW_NAME|" + arguments;
        auto const name = WoWEditor::ParseRequest(wire);
        assert(name && name->Error.empty() && name->Arguments == arguments
            && WoWEditor::GetRoute(name->Operation) == WoWEditor::Route::Placement);
    }
    assert(Reply("Q|1|0123abcd|PREVIEW_NAME") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    auto const stats = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_STATS|448|63|4096|-|0");
    assert(stats && stats->Error.empty() && stats->Arguments == "448|63|4096|-|0"
        && WoWEditor::GetRoute(stats->Operation) == WoWEditor::Route::Placement);
    assert(Reply("Q|1|0123abcd|NPC_STATS") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    auto const rangeRead = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_STATS_RANGE|589|14~16|300~500|-~900|20~-|preview|10");
    assert(rangeRead && rangeRead->Error.empty() && rangeRead->Arguments == "589|14~16|300~500|-~900|20~-|preview|10"
        && WoWEditor::GetRoute(rangeRead->Operation) == WoWEditor::Route::Placement);
    auto const combatRange = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_COMBAT_RANGE|589|14~16|1750|15|preview|10");
    assert(combatRange && combatRange->Error.empty() && combatRange->Arguments == "589|14~16|1750|15|preview|10"
        && WoWEditor::GetRoute(combatRange->Operation) == WoWEditor::Route::Placement);
    assert(Reply("Q|1|0123abcd|NPC_STATS_RANGE") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|NPC_COMBAT_RANGE") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    auto const overrides = WoWEditor::ParseStatOverrides("63|4096|-|0");
    assert(overrides && overrides->HasAny() && overrides->Level == 63 && overrides->Health == 4096
        && !overrides->Mana && overrides->Armor == 0);
    auto const defaults = WoWEditor::ParseStatOverrides("-|-|-|-");
    assert(defaults && !defaults->HasAny());
    assert(defaults->IsValid() && overrides->IsValid());
    assert(WoWEditor::ParseStatOverrides("255|16777216|0|16777216")->IsValid());
    for (std::string_view invalid : { "0|-|-|-", "256|-|-|-", "-|0|-|-", "-|-|16777217|-", "-|-|-|16777217" })
        assert(!WoWEditor::ParseStatOverrides(invalid)->IsValid());
    for (std::string_view invalid : { "1|-|0", "1|-|0|0|0", "|-|-|-", "-|0|0|", "1|-2|0|0", "1|2.0|0|0", "1|4294967296|0|0" })
        assert(!WoWEditor::ParseStatOverrides(invalid));
    assert(!WoWEditor::ParseStatOverrides("14~16|300~500|-~900|20~-"));
    auto const range = WoWEditor::ParseStatOverrides("14~16|300~500|-~900|20~-", true);
    assert(range && range->HasAny() && !range->Level && range->LevelMin == 14 && range->LevelMax == 16
        && !range->Health && range->HealthEndpoints.AtMinLevel == 300 && range->HealthEndpoints.AtMaxLevel == 500
        && !range->Mana && !range->ManaEndpoints.AtMinLevel && range->ManaEndpoints.AtMaxLevel == 900
        && !range->Armor && range->ArmorEndpoints.AtMinLevel == 20 && !range->ArmorEndpoints.AtMaxLevel);
    assert(WoWEditor::ParseStatOverrides("63~63|4096~4096|-|0~0", true) == overrides);
    auto const rollLevel = WoWEditor::ParseLevelOverride("14~16");
    assert(rollLevel && rollLevel->LevelMin == 14 && rollLevel->LevelMax == 16);
    for (std::string_view invalid : { "14~", "14~-", "-~16", "-~-", "~", "14~16~17", "4294967296~15" })
        assert(!WoWEditor::ParseLevelOverride(invalid));
    for (std::string_view invalid : { "14~-|-|-|-", "-|~-|-|-", "-|1~1~1|-|-", "-|1~4294967296|-|-",
        "-|1~2|-|-|0", "-|1~2|-~|-", "-|1~2|+100~900|-", "-|1~2|100~|0" })
        assert(!WoWEditor::ParseStatOverrides(invalid, true));

    auto const customRespawn = WoWEditor::ParseSpawnSaveOptions("-|-|-|-|7200");
    assert(customRespawn && !customRespawn->Overrides.HasAny() && customRespawn->RespawnSeconds == 7200 && !customRespawn->Name);
    auto const statsWithRespawn = WoWEditor::ParseSpawnSaveOptions("63|4096|-|0|1");
    assert(statsWithRespawn && statsWithRespawn->Overrides == *overrides && statsWithRespawn->RespawnSeconds == 1);
    auto const statsOnly = WoWEditor::ParseSpawnSaveOptions("63|4096|-|0");
    assert(statsOnly && statsOnly->Overrides == *overrides && !statsOnly->RespawnSeconds && !statsOnly->CorpseDecaySeconds && !statsOnly->Name);
    assert(!customRespawn->CorpseDecaySeconds);
    auto const shortCorpse = WoWEditor::ParseSpawnSaveOptions("-|-|-|-|10|5");
    assert(shortCorpse && shortCorpse->RespawnSeconds == 10 && shortCorpse->CorpseDecaySeconds == 5 && !shortCorpse->Name);
    auto const longCorpse = WoWEditor::ParseSpawnSaveOptions("63|4096|-|0|5|10");
    assert(longCorpse && longCorpse->Overrides == *overrides && longCorpse->RespawnSeconds == 5 && longCorpse->CorpseDecaySeconds == 10);
    auto const corpseOnly = WoWEditor::ParseSpawnSaveOptions("-|-|-|-|-|5");
    assert(corpseOnly && !corpseOnly->Overrides.HasAny() && !corpseOnly->RespawnSeconds && corpseOnly->CorpseDecaySeconds == 5);
    auto const withCombat = WoWEditor::ParseSpawnSaveOptions("63|4096|-|0|5|10|0|1250|1750");
    assert(withCombat && withCombat->RespawnSeconds == 5 && withCombat->CorpseDecaySeconds == 10
        && withCombat->Overrides.Level == 63 && withCombat->Overrides.Health == 4096 && withCombat->Overrides.Armor == 0
        && withCombat->Overrides.MeleeDamageMinHundredths == 0 && withCombat->Overrides.MeleeDamageMaxHundredths == 1250
        && withCombat->Overrides.MeleeAttackTimeMs == 1750 && withCombat->Overrides.IsValid() && !withCombat->Name);
    auto const speedOnly = WoWEditor::ParseSpawnSaveOptions("-|-|-|-|-|-|-|-|1500");
    assert(speedOnly && !speedOnly->RespawnSeconds && !speedOnly->CorpseDecaySeconds
        && !speedOnly->Overrides.MeleeDamageMinHundredths && !speedOnly->Overrides.MeleeDamageMaxHundredths
        && speedOnly->Overrides.MeleeAttackTimeMs == 1500 && speedOnly->Overrides.IsValid());
    auto const damageOnly = WoWEditor::ParseSpawnSaveOptions("-|-|-|-|-|-|101|202|-");
    assert(damageOnly && damageOnly->Overrides.MeleeDamageMinHundredths == 101
        && damageOnly->Overrides.MeleeDamageMaxHundredths == 202 && !damageOnly->Overrides.MeleeAttackTimeMs
        && damageOnly->Overrides.IsValid());
    auto const noOverrides = WoWEditor::ParseSpawnSaveOptions("-|-|-|-|-|-|-|-|-");
    assert(noOverrides && !noOverrides->Overrides.HasAny() && !noOverrides->RespawnSeconds && !noOverrides->CorpseDecaySeconds && !noOverrides->Name);

    auto const withName = WoWEditor::ParseSpawnSaveOptions("63|4096|-|0|5|10|0|1250|1750|Riverpaw%20Watchman%27s-Guard");
    assert(withName && withName->Name == "Riverpaw Watchman's-Guard" && withName->Overrides == withCombat->Overrides
        && withName->RespawnSeconds == withCombat->RespawnSeconds && withName->CorpseDecaySeconds == withCombat->CorpseDecaySeconds);
    auto const inheritedName = WoWEditor::ParseSpawnSaveOptions("63|4096|-|0|5|10|0|1250|1750|-");
    assert(inheritedName && !inheritedName->Name && inheritedName->Overrides == withCombat->Overrides);
    std::string const nameOnlyPrefix = "-|-|-|-|-|-|-|-|-|";
    auto const nameOnly = WoWEditor::ParseSpawnSaveOptions(nameOnlyPrefix + "Riverpaw Watchman");
    assert(nameOnly && nameOnly->Name == "Riverpaw Watchman" && !nameOnly->Overrides.HasAny()
        && !nameOnly->RespawnSeconds && !nameOnly->CorpseDecaySeconds);
    assert(WoWEditor::ParseCreatureName("Riverpaw%20Watchman%27s-Guard") == withName->Name);
    assert(WoWEditor::ParseCreatureName("Riverpaw Watchman") == nameOnly->Name);
    assert(!WoWEditor::ParseCreatureName("-"));
    std::string const longestName(48, 'A');
    auto const longestOptions = WoWEditor::ParseSpawnSaveOptions(nameOnlyPrefix + longestName);
    assert(longestOptions && longestOptions->Name == longestName);
    assert(WoWEditor::ParseCreatureName(longestName) == longestOptions->Name);
    std::string const allRanges = "254~255|16777215~16777216|16777215~16777216|16777215~16777216|"
        "429496729|16777216|10000000|10000000|60000|" + longestName;
    std::string const namedRangeSave = "Q|1|0123abcd|SPAWN_SAVE|0123456789abcdef01234567|4294967295|" + allRanges;
    auto const namedRangeRequest = WoWEditor::ParseRequest(namedRangeSave);
    assert(namedRangeSave.size() == 213 && namedRangeRequest && namedRangeRequest->Error.empty());
    auto const namedRanges = WoWEditor::ParseSpawnSaveOptions(allRanges);
    assert(namedRanges && namedRanges->Name == longestName && namedRanges->Overrides.LevelMin == 254
        && namedRanges->Overrides.ArmorEndpoints.AtMaxLevel == 16777216 && namedRanges->RespawnSeconds == 429496729
        && namedRanges->CorpseDecaySeconds == 16777216 && namedRanges->Overrides.MeleeAttackTimeMs == 60000);
    for (std::string_view invalid : { "", "Riverpaw%", "Riverpaw%FG", "Riverpaw|Watchman", "%7C", "%00", "Rivérpaw", "Riv%C3%A9rpaw",
        "Riverpaw 42", "Riverpaw%09Watchman", "Riverpaw%25Watchman", "%20Riverpaw", "Riverpaw%20", "'-'" })
    {
        assert(!WoWEditor::ParseCreatureName(invalid));
        assert(!WoWEditor::ParseSpawnSaveOptions(nameOnlyPrefix + std::string(invalid)));
    }
    assert(!WoWEditor::ParseCreatureName(std::string(49, 'A')));
    assert(!WoWEditor::ParseSpawnSaveOptions(nameOnlyPrefix + std::string(49, 'A')));

    auto const incompleteDamage = WoWEditor::ParseSpawnSaveOptions("-|-|-|-|-|-|100|-|-");
    assert(incompleteDamage && !incompleteDamage->Overrides.IsValid());
    for (std::string_view invalid : { "7200", "-|-|-|7200|", "-|-|-|-|", "-|-|-|-|-1", "-|-|-|-|1.5", "-|-|-|-|4294967296",
        "-|-|-|-|-", "-|-|-|-||5", "-|-|-|-|5|", "-|-|-|-|5|-", "-|-|-|-|5|4294967296", "-|-|-|-|10|20|30",
        "-|-|-|-|-|-|100|200", "-|-|-|-|-|-|100|200|1500|50", "-|-|-|-|-|-|1.5|200|1500", "-|-|-|-|-|-|-1|200|1500",
        "-|-|-|-|-|-|100|4294967296|1500", "-|-|-|-|-|-|100|200|+1500", "-|-|-|-|-|-|100|200|" })
        assert(!WoWEditor::ParseSpawnSaveOptions(invalid));
    assert(WoWEditor::IsValidRespawnSeconds(1));
    assert(WoWEditor::IsValidRespawnSeconds(WoWEditor::MaxRespawnSeconds));
    assert(!WoWEditor::IsValidRespawnSeconds(0));
    assert(!WoWEditor::IsValidRespawnSeconds(WoWEditor::MaxRespawnSeconds + 1));
    assert(!WoWEditor::IsValidRespawnSeconds(4294967295u));
    assert(CreatureSpawnStatOverrides::IsValidCorpseDecaySeconds(1));
    assert(CreatureSpawnStatOverrides::IsValidCorpseDecaySeconds(CreatureSpawnStatOverrides::MaxCorpseDecaySeconds));
    assert(!CreatureSpawnStatOverrides::IsValidCorpseDecaySeconds(0));
    assert(!CreatureSpawnStatOverrides::IsValidCorpseDecaySeconds(CreatureSpawnStatOverrides::MaxCorpseDecaySeconds + 1));
    assert(Reply("Q|1|0123abcd|NPC_SEARCH") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|DELETE_STAGE|1234") == "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(Reply(std::string("Q|1|0123abcd|NPC_SEARCH|0|") + std::string(230, 'x')) ==
        "R|1|0123abcd|ERR|0.2.10|BAD_REQUEST");
    assert(WoWEditor::FormatReply(*search, { true, std::string(WoWEditor::PayloadBudget + 1, 'x') }) ==
        "R|1|0123abcd|ERR|0.2.10|RESPONSE_TOO_LARGE");

    assert(WoWEditor::EscapeField("%|,\n") == "%25%7C%2C%0A");
    assert(WoWEditor::UnescapeField("Moon%7CBear%2c%25") == std::optional<std::string>("Moon|Bear,%"));
    assert(!WoWEditor::UnescapeField("one|two"));
    assert(!WoWEditor::UnescapeField("%FG"));
    assert(!WoWEditor::UnescapeField("%"));
    assert(WoWEditor::ClipField("Wolf|Bear", 7) == "Wolf...");
    assert(WoWEditor::ClipField("\xC3\xA9" "clair", 5) == "\xC3\xA9...");
    assert(WoWEditor::ClipField("a\xF0\x9F\x98\x80" "bcd", 6) == "a...");
    assert(WoWEditor::ClipField("bad\xFF", 10) == "bad?");
}
