#include "CoreMocks.h"

void AddSC_wow_editor();

int main()
{
    AddSC_wow_editor();
    assert(PlayerScript::Script);

    WorldSession session;
    Player sender{ &session };
    Player other{ &session };
    auto deliver = [&](uint32 type, std::string const& prefix, std::string const& message, Player* receiver)
    {
        PlayerScript::Script->OnAddonMessageSent(&sender, type, prefix, message, receiver);
    };

    std::string const hello = "Q|1|abcd1234|HELLO";
    deliver(CHAT_MSG_PARTY, "WoWEditor", hello, &sender);
    deliver(CHAT_MSG_WHISPER, "Different", hello, &sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &other);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "R|1|abcd1234|OK|0.1.0|HELLO", &sender);
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|invalid|HELLO", &sender);
    session.IsRegistered = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.Sent == 0 && session.PermissionChecks == 0);

    session.IsRegistered = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|OK|0.1.0|HELLO" && session.PermissionChecks == 1);

    session.Security = 0;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.1.0|FORBIDDEN" && session.PermissionChecks == 1);

    session.Security = SEC_GAMEMASTER;
    session.CanAddNpc = false;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.1.0|FORBIDDEN" && session.PermissionChecks == 2);

    ConfigState.Enabled = false;
    session.CanAddNpc = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", hello, &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.1.0|DISABLED" && session.PermissionChecks == 2);

    ConfigState.Enabled = true;
    deliver(CHAT_MSG_WHISPER, "WoWEditor", "Q|1|abcd1234|HELLO|NOT_ALLOWED", &sender);
    assert(session.LastReply == "R|1|abcd1234|ERR|0.1.0|BAD_REQUEST" && session.PermissionChecks == 3);
    assert(session.Sent == 5);

    delete PlayerScript::Script;
}
