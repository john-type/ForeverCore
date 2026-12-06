#include "WoWEditorProtocol.h"

#include <cassert>
#include <string>

static std::string Reply(std::string_view message, bool enabled = true, bool authorized = true, bool spawnStatsAvailable = false,
    bool spawnNameAvailable = false)
{
    auto const request = WoWEditor::ParseRequest(message);
    if (!request)
        return {};
    return WoWEditor::FormatReply(*request, WoWEditor::GetReply(*request, enabled, authorized, spawnStatsAvailable, spawnNameAvailable));
}

int main()
{
    assert(Reply("Q|1|0123abcd|HELLO") == "R|1|0123abcd|OK|0.2.5|HELLO");
    assert(Reply("Q|1|0123abcd|PING") == "R|1|0123abcd|OK|0.2.5|PONG");
    assert(Reply("Q|1|0123abcd|GET_CAPABILITIES") == "R|1|0123abcd|OK|0.2.5|HELLO,PING,GET_CAPABILITIES");
    assert(Reply("Q|1|0123abcd|PING", false) == "R|1|0123abcd|ERR|0.2.5|DISABLED");
    assert(Reply("Q|1|0123abcd|PING", true, false) == "R|1|0123abcd|ERR|0.2.5|FORBIDDEN");
    assert(Reply("Q|99|0123abcd|PING") == "R|1|0123abcd|ERR|0.2.5|VERSION_MISMATCH");
    assert(Reply("Q|1|0123abcd|OTHER") == "R|1|0123abcd|ERR|0.2.5|UNKNOWN_OPERATION");
    assert(Reply("Q|1|0123abcd|PING|x") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    assert(Reply("Q|x|0123abcd|PING") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    assert(Reply(std::string("Q|1|0123abcd|") + std::string(65, 'A')) == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    assert(Reply("Q|1|0123abcD|PING").empty());
    assert(Reply("R|1|0123abcd|OK|0.2.5|PONG").empty());
    std::string const capabilities = Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES");
    assert(capabilities.find("NPC_SEARCH,NPC_CATALOG,NPC_DETAIL") != std::string::npos);
    assert(capabilities.ends_with(",NPC_CATALOG_SCROLL,PREVIEW_SET,RSP"));
    assert(capabilities.find(",NPC_INSPECT,SPAWN_INSPECT,") != std::string::npos);
    assert(Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES", true, true, true) == capabilities + ",NPC_STATS");
    assert(Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES", true, true, true, true) == capabilities + ",NPC_STATS");
    assert(Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES", true, false, true) == "R|1|0123abcd|ERR|0.2.5|FORBIDDEN");
    constexpr std::string_view nameCapabilities = "Q|1|0123abcd|GET_NAME_CAPABILITIES";
    auto const nameRequest = WoWEditor::ParseRequest(nameCapabilities);
    assert(nameRequest && nameRequest->Error.empty() && WoWEditor::GetRoute(nameRequest->Operation) == WoWEditor::Route::Control);
    assert(Reply(nameCapabilities) == "R|1|0123abcd|ERR|0.2.5|NAME_UNAVAILABLE");
    assert(Reply(nameCapabilities, true, true, false, true) == "R|1|0123abcd|OK|0.2.5|SPAWN_NAME");
    assert(Reply(nameCapabilities, true, false, false, true) == "R|1|0123abcd|ERR|0.2.5|FORBIDDEN");
    assert(Reply(nameCapabilities, false, true, false, true) == "R|1|0123abcd|ERR|0.2.5|DISABLED");
    assert(Reply("Q|1|0123abcd|GET_NAME_CAPABILITIES|extra") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    auto const inspect = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_INSPECT|448|COMBAT|0");
    assert(inspect && inspect->Error.empty() && inspect->Arguments == "448|COMBAT|0"
        && WoWEditor::GetRoute(inspect->Operation) == WoWEditor::Route::Catalog);
    assert(WoWEditor::GetRoute("SPAWN_INSPECT") == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|SPAWN_INSPECT") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    auto const respawn = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_RESPAWN|448");
    assert(respawn && respawn->Error.empty() && respawn->Arguments == "448"
        && WoWEditor::GetRoute(respawn->Operation) == WoWEditor::Route::Catalog);
    auto const savedRespawn = WoWEditor::ParseRequest("Q|1|0123abcd|SPAWN_RESPAWN|18446744073709551613");
    assert(savedRespawn && savedRespawn->Error.empty() && savedRespawn->Arguments == "18446744073709551613"
        && WoWEditor::GetRoute(savedRespawn->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|SPAWN_RESPAWN") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    auto const corpse = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_CORPSE|448");
    assert(corpse && corpse->Error.empty() && corpse->Arguments == "448"
        && WoWEditor::GetRoute(corpse->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_CORPSE") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    auto const combatDefaults = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_COMBAT_DEFAULTS|448|-|1750");
    assert(combatDefaults && combatDefaults->Error.empty() && combatDefaults->Arguments == "448|-|1750"
        && WoWEditor::GetRoute(combatDefaults->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_COMBAT_DEFAULTS") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");

    auto const search = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_SEARCH|0|Moon%7CBear");
    assert(search && search->Error.empty() && search->Arguments == "0|Moon%7CBear");
    assert(WoWEditor::GetRoute(search->Operation) == WoWEditor::Route::Catalog);
    auto const catalog = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_CATALOG|0|");
    assert(catalog && catalog->Error.empty() && catalog->Arguments == "0|" && WoWEditor::GetRoute(catalog->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_CATALOG") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    auto const scroll = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_CATALOG_SCROLL|189400|17|Moon%7CBear");
    assert(scroll && scroll->Error.empty() && scroll->Arguments == "189400|17|Moon%7CBear");
    assert(WoWEditor::GetRoute(scroll->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_CATALOG_SCROLL") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    assert(WoWEditor::GetRoute("DELETE_CONFIRM") == WoWEditor::Route::Placement);
    auto const placement = WoWEditor::ParseRequest("Q|1|0123abcd|PREVIEW_SET|preview|1|-12|22|-1|360");
    assert(placement && placement->Error.empty() && placement->Arguments == "preview|1|-12|22|-1|360"
        && WoWEditor::GetRoute(placement->Operation) == WoWEditor::Route::Placement);
    assert(Reply("Q|1|0123abcd|PREVIEW_SET") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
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
    assert(Reply("Q|1|0123abcd|PREVIEW_NAME") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    auto const stats = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_STATS|448|63|4096|-|0");
    assert(stats && stats->Error.empty() && stats->Arguments == "448|63|4096|-|0"
        && WoWEditor::GetRoute(stats->Operation) == WoWEditor::Route::Placement);
    assert(Reply("Q|1|0123abcd|NPC_STATS") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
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
    assert(Reply("Q|1|0123abcd|NPC_SEARCH") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|DELETE_STAGE|1234") == "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    assert(Reply(std::string("Q|1|0123abcd|NPC_SEARCH|0|") + std::string(230, 'x')) ==
        "R|1|0123abcd|ERR|0.2.5|BAD_REQUEST");
    assert(WoWEditor::FormatReply(*search, { true, std::string(WoWEditor::PayloadBudget + 1, 'x') }) ==
        "R|1|0123abcd|ERR|0.2.5|RESPONSE_TOO_LARGE");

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
