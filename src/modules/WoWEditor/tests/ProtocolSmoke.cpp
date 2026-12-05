#include "WoWEditorProtocol.h"

#include <cassert>
#include <string>

static std::string Reply(std::string_view message, bool enabled = true, bool authorized = true)
{
    auto const request = WoWEditor::ParseRequest(message);
    if (!request)
        return {};
    return WoWEditor::FormatReply(*request, WoWEditor::GetReply(*request, enabled, authorized));
}

int main()
{
    assert(Reply("Q|1|0123abcd|HELLO") == "R|1|0123abcd|OK|0.2.0|HELLO");
    assert(Reply("Q|1|0123abcd|PING") == "R|1|0123abcd|OK|0.2.0|PONG");
    assert(Reply("Q|1|0123abcd|GET_CAPABILITIES") == "R|1|0123abcd|OK|0.2.0|HELLO,PING,GET_CAPABILITIES");
    assert(Reply("Q|1|0123abcd|PING", false) == "R|1|0123abcd|ERR|0.2.0|DISABLED");
    assert(Reply("Q|1|0123abcd|PING", true, false) == "R|1|0123abcd|ERR|0.2.0|FORBIDDEN");
    assert(Reply("Q|99|0123abcd|PING") == "R|1|0123abcd|ERR|0.2.0|VERSION_MISMATCH");
    assert(Reply("Q|1|0123abcd|OTHER") == "R|1|0123abcd|ERR|0.2.0|UNKNOWN_OPERATION");
    assert(Reply("Q|1|0123abcd|PING|x") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(Reply("Q|x|0123abcd|PING") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(Reply(std::string("Q|1|0123abcd|") + std::string(65, 'A')) == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(Reply("Q|1|0123abcD|PING").empty());
    assert(Reply("R|1|0123abcd|OK|0.2.0|PONG").empty());
    std::string const capabilities = Reply("Q|1|0123abcd|GET_EDITOR_CAPABILITIES");
    assert(capabilities.find("NPC_SEARCH,NPC_CATALOG,NPC_DETAIL") != std::string::npos);
    assert(capabilities.ends_with(",NPC_CATALOG_SCROLL,PREVIEW_SET"));
    assert(capabilities.find(",NPC_INSPECT,SPAWN_INSPECT,") != std::string::npos);
    auto const inspect = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_INSPECT|448|COMBAT|0");
    assert(inspect && inspect->Error.empty() && inspect->Arguments == "448|COMBAT|0"
        && WoWEditor::GetRoute(inspect->Operation) == WoWEditor::Route::Catalog);
    assert(WoWEditor::GetRoute("SPAWN_INSPECT") == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|SPAWN_INSPECT") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");

    auto const search = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_SEARCH|0|Moon%7CBear");
    assert(search && search->Error.empty() && search->Arguments == "0|Moon%7CBear");
    assert(WoWEditor::GetRoute(search->Operation) == WoWEditor::Route::Catalog);
    auto const catalog = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_CATALOG|0|");
    assert(catalog && catalog->Error.empty() && catalog->Arguments == "0|" && WoWEditor::GetRoute(catalog->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_CATALOG") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    auto const scroll = WoWEditor::ParseRequest("Q|1|0123abcd|NPC_CATALOG_SCROLL|189400|17|Moon%7CBear");
    assert(scroll && scroll->Error.empty() && scroll->Arguments == "189400|17|Moon%7CBear");
    assert(WoWEditor::GetRoute(scroll->Operation) == WoWEditor::Route::Catalog);
    assert(Reply("Q|1|0123abcd|NPC_CATALOG_SCROLL") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(WoWEditor::GetRoute("DELETE_CONFIRM") == WoWEditor::Route::Placement);
    auto const placement = WoWEditor::ParseRequest("Q|1|0123abcd|PREVIEW_SET|preview|1|-12|22|-1|360");
    assert(placement && placement->Error.empty() && placement->Arguments == "preview|1|-12|22|-1|360"
        && WoWEditor::GetRoute(placement->Operation) == WoWEditor::Route::Placement);
    assert(Reply("Q|1|0123abcd|PREVIEW_SET") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|NPC_SEARCH") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|DELETE_STAGE|1234") == "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(Reply(std::string("Q|1|0123abcd|NPC_SEARCH|0|") + std::string(230, 'x')) ==
        "R|1|0123abcd|ERR|0.2.0|BAD_REQUEST");
    assert(WoWEditor::FormatReply(*search, { true, std::string(WoWEditor::PayloadBudget + 1, 'x') }) ==
        "R|1|0123abcd|ERR|0.2.0|RESPONSE_TOO_LARGE");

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
