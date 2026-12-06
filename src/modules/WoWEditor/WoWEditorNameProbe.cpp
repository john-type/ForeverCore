#include "Chat.h"
#include "ChatCommand.h"
#include "Config.h"
#include "Creature.h"
#include "RBAC.h"
#include "ScriptMgr.h"
#include "WorldSession.h"
#include <string>
#include <string_view>

using namespace Trinity::ChatCommands;

namespace
{
// Zarla Ober is a stock SpellOverrideName record in the Forever client.
constexpr int32 StockNameId = 694;

bool RejectNameProbe(ChatHandler* handler, std::string_view message)
{
    handler->SendSysMessage(message);
    handler->SetSentErrorMessage(true);
    return false;
}

bool HandleNameProbe(ChatHandler* handler, std::string_view action)
{
    WorldSession const* session = handler->GetSession();
    if (!session || session->GetSecurity() < SEC_GAMEMASTER)
        return RejectNameProbe(handler, "The WoWEditor name probe requires a GM account in game.");

    if (!sConfigMgr->GetBoolDefault("WoWEditor.Enable", false, true) ||
        !sConfigMgr->GetBoolDefault("WoWEditor.NameProbe.Enable", false, true))
        return RejectNameProbe(handler, "Enable WoWEditor and WoWEditor.NameProbe.Enable to use the name probe.");

    if (action != "status" && action != "apply" && action != "clear")
        return RejectNameProbe(handler, "Use .woweditor nameprobe status, apply, or clear.");

    Creature* creature = handler->getSelectedCreature();
    if (!creature || !creature->IsInWorld() || !creature->IsAlive() || !creature->GetSpawnId() ||
        !creature->GetCreatureData() || !creature->GetCreatureData()->dbData || creature->IsPet() ||
        creature->IsSummon() || creature->IsVehicle() || creature->IsTrigger() || creature->IsPrivateObject())
        return RejectNameProbe(handler, "Target an ordinary living creature with a persistent spawn.");

    int32 const current = creature->m_unitData->SpellOverrideNameID;
    int32 wanted = current;
    if (action != "status")
    {
        if (current != 0 && current != StockNameId)
            return RejectNameProbe(handler, "This creature already has another native name override. Select a different creature.");

        wanted = action == "apply" ? StockNameId : 0;
        auto field = creature->m_values.ModifyValue(&Unit::m_unitData).ModifyValue(&UF::UnitData::SpellOverrideNameID);
        if (UF::SetUpdateFieldValue(field, int32{ wanted }))
            creature->ForceUpdateFieldChange(field);
    }

    handler->PSendSysMessage("WoWEditor name probe reports entry %u, spawn %s, GUID %s, SpellOverrideNameID %d to %d.",
        creature->GetEntry(), std::to_string(creature->GetSpawnId()).c_str(), creature->GetGUID().ToString().c_str(), current, wanted);
    return true;
}

class WoWEditorNameProbeCommands final : public CommandScript
{
public:
    WoWEditorNameProbeCommands() : CommandScript("WoWEditorNameProbeCommands") { }

    std::span<ChatCommandBuilder const> GetCommands() const override
    {
        static ChatCommandTable probe =
        {
            { "nameprobe", HandleNameProbe, rbac::RBAC_PERM_COMMAND_NPC_ADD, Console::No },
        };
        static ChatCommandTable commands =
        {
            { "woweditor", probe },
        };
        return commands;
    }
};
}

void AddSC_wow_editor_name_probe()
{
    new WoWEditorNameProbeCommands();
}
