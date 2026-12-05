#include "WoWEditorProtocol.h"
#include "ChatPackets.h"
#include "Common.h"
#include "Config.h"
#include "Log.h"
#include "Player.h"
#include "RBAC.h"
#include "ScriptMgr.h"
#include "WorldSession.h"

namespace
{
class WoWEditorAddonScript final : public PlayerScript
{
public:
    WoWEditorAddonScript() : PlayerScript("WoWEditorAddonScript") { }

    void OnAddonMessageSent(Player* player, uint32 type, std::string const& prefix, std::string const& text, Player* receiver) override
    {
        if (type != CHAT_MSG_WHISPER || receiver != player || prefix != WoWEditor::Prefix)
            return;

        WorldSession* session = player->GetSession();
        if (!session || !session->IsAddonRegistered(WoWEditor::Prefix))
            return;

        auto const request = WoWEditor::ParseRequest(text);
        if (!request)
            return;

        bool const enabled = sConfigMgr->GetBoolDefault("WoWEditor.Enable", false, true);
        bool const authorized = enabled && session->GetSecurity() >= SEC_GAMEMASTER && session->HasPermission(rbac::RBAC_PERM_COMMAND_NPC_ADD);
        WoWEditor::Reply const reply = WoWEditor::GetReply(*request, enabled, authorized);
        std::string const response = WoWEditor::FormatReply(*request, reply);

        TC_LOG_DEBUG("scripts.woweditor", "WoWEditor request {} reply: {}", request->Id, reply.Value);

        WorldPackets::Chat::Chat packet;
        packet.Initialize(CHAT_MSG_WHISPER, LANG_ADDON, player, player, response, 0, "", DEFAULT_LOCALE, WoWEditor::Prefix);
        session->SendPacket(packet.Write());
    }
};
}

void AddSC_wow_editor()
{
    new WoWEditorAddonScript();
}
