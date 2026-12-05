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
    assert(Reply("Q|1|0123abcd|HELLO") == "R|1|0123abcd|OK|0.1.0|HELLO");
    assert(Reply("Q|1|0123abcd|PING") == "R|1|0123abcd|OK|0.1.0|PONG");
    assert(Reply("Q|1|0123abcd|GET_CAPABILITIES") == "R|1|0123abcd|OK|0.1.0|HELLO,PING,GET_CAPABILITIES");
    assert(Reply("Q|1|0123abcd|PING", false) == "R|1|0123abcd|ERR|0.1.0|DISABLED");
    assert(Reply("Q|1|0123abcd|PING", true, false) == "R|1|0123abcd|ERR|0.1.0|FORBIDDEN");
    assert(Reply("Q|99|0123abcd|PING") == "R|1|0123abcd|ERR|0.1.0|VERSION_MISMATCH");
    assert(Reply("Q|1|0123abcd|OTHER") == "R|1|0123abcd|ERR|0.1.0|UNKNOWN_OPERATION");
    assert(Reply("Q|1|0123abcd|PING|x") == "R|1|0123abcd|ERR|0.1.0|BAD_REQUEST");
    assert(Reply("Q|x|0123abcd|PING") == "R|1|0123abcd|ERR|0.1.0|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd") == "R|1|0123abcd|ERR|0.1.0|BAD_REQUEST");
    assert(Reply("Q|1|0123abcd|") == "R|1|0123abcd|ERR|0.1.0|BAD_REQUEST");
    assert(Reply(std::string("Q|1|0123abcd|") + std::string(65, 'A')) == "R|1|0123abcd|ERR|0.1.0|BAD_REQUEST");
    assert(Reply("Q|1|0123abcD|PING").empty());
    assert(Reply("R|1|0123abcd|OK|0.1.0|PONG").empty());
}
