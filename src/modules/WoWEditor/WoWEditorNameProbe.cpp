#include "Chat.h"
#include "ChatCommand.h"
#include "ChatCommandTags.h"
#include "Config.h"
#include "Creature.h"
#include "DB2Stores.h"
#include "Player.h"
#include "RBAC.h"
#include "ScriptMgr.h"
#include "World.h"
#include "WorldSession.h"
#include <array>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

using namespace Trinity::ChatCommands;

namespace
{
// Zarla Ober is a stock SpellOverrideName record in the Forever client.
constexpr int32 StockNameId = 694;
constexpr uint32 SpellOverrideNameTableHash = 0xBCEAB606;
constexpr int32 FirstProbeRecord = 10000;
constexpr int32 LastProbeRecord = 10015;
constexpr std::size_t MaxProbeNameLength = 48;
std::array<std::optional<DB2Manager::HotfixId>, LastProbeRecord - FirstProbeRecord + 1> PublishedNames;

bool IsProbeRecord(int32 recordId)
{
    return recordId >= FirstProbeRecord && recordId <= LastProbeRecord;
}

DB2Manager::HotfixId const* GetPublishedName(int32 recordId)
{
    if (!IsProbeRecord(recordId))
        return nullptr;

    auto const& push = PublishedNames[recordId - FirstProbeRecord];
    return push ? &*push : nullptr;
}

bool RejectNameProbe(ChatHandler* handler, std::string_view message)
{
    handler->SendSysMessage(message);
    handler->SetSentErrorMessage(true);
    return false;
}

bool PublishNameProbe(ChatHandler* handler, int32 recordId, std::string_view name)
{
    if (!IsProbeRecord(recordId) || GetPublishedName(recordId))
        return RejectNameProbe(handler, "Choose an unused name probe record ID from 10000 to 10015.");

    constexpr std::string_view InvalidName = "Enter 1 to 48 characters using letters, spaces, apostrophes, or hyphens. Include a letter and trim both ends.";
    if (name.empty() || name.size() > MaxProbeNameLength || name.front() == ' ' || name.back() == ' ')
        return RejectNameProbe(handler, InvalidName);

    bool hasLetter = false;
    for (char character : name)
    {
        if ((character >= 'A' && character <= 'Z') || (character >= 'a' && character <= 'z'))
            hasLetter = true;
        else if (character != ' ' && character != '\'' && character != '-')
            return RejectNameProbe(handler, InvalidName);
    }
    if (!hasLetter)
        return RejectNameProbe(handler, InvalidName);

    // The external record ID travels in the hotfix header. The blob contains the name,
    // an empty title, and a 32-bit zero flags field, matching Forever's stock hotfixes.
    std::vector<uint8> content(name.begin(), name.end());
    content.resize(name.size() + 2 + sizeof(int32), 0);

    uint32 localeMask = 0;
    for (uint32 index = 0; index < TOTAL_LOCALES; ++index)
    {
        auto const locale = LocaleConstant(index);
        if (IsValidLocale(locale) && sWorld->GetAvailableDbcLocale(locale) == locale)
            localeMask |= 1u << index;
    }

    auto push = sDB2Manager.RegisterRuntimeHotfixBlob(SpellOverrideNameTableHash, recordId, content, localeMask);
    if (!push)
        return RejectNameProbe(handler, "Could not register this name probe record. Try an unused record ID.");

    PublishedNames[recordId - FirstProbeRecord] = push;
    handler->GetSession()->SendAvailableHotfixes();
    handler->PSendSysMessage("Published name probe record %d (push %d, unique ID %u) and offered it to this session.",
        recordId, push->PushID, push->UniqueID);
    return true;
}

bool HandleNameProbe(ChatHandler* handler, std::string_view action, Optional<int32> recordId, Tail name)
{
    WorldSession const* session = handler->GetSession();
    if (!session || session->GetSecurity() < SEC_GAMEMASTER)
        return RejectNameProbe(handler, "The WoWEditor name probe requires a GM account in game.");

    if (!sConfigMgr->GetBoolDefault("WoWEditor.Enable", false, true) ||
        !sConfigMgr->GetBoolDefault("WoWEditor.NameProbe.Enable", false, true))
        return RejectNameProbe(handler, "Enable WoWEditor and WoWEditor.NameProbe.Enable to use the name probe.");

    if (action == "publish" && recordId)
        return PublishNameProbe(handler, *recordId, name);

    if (action == "offer" && recordId && name.empty())
    {
        if (auto const* push = GetPublishedName(*recordId))
        {
            Player* observer = handler->getSelectedPlayer();
            if (!observer || observer == session->GetPlayer() || !observer->IsInWorld())
                return RejectNameProbe(handler, "Target another online player to observe the name probe.");

            observer->GetSession()->SendAvailableHotfixes();
            handler->PSendSysMessage("Offered name probe record %d (push %d) to the selected player.", *recordId, push->PushID);
            return true;
        }
        return RejectNameProbe(handler, "Publish this name probe record before offering it.");
    }

    bool const custom = action == "custom" && recordId && name.empty();
    bool const basic = (action == "status" || action == "apply" || action == "clear") && !recordId && name.empty();
    if (!custom && !basic)
        return RejectNameProbe(handler, "Use .woweditor nameprobe status, apply, or clear, or publish <id> <name>, offer <id>, or custom <id>.");
    if (custom && !GetPublishedName(*recordId))
        return RejectNameProbe(handler, "Publish this name probe record before applying it.");

    Creature* creature = handler->getSelectedCreature();
    if (!creature || !creature->IsInWorld() || !creature->IsAlive() || !creature->GetSpawnId() ||
        !creature->GetCreatureData() || !creature->GetCreatureData()->dbData || creature->IsPet() ||
        creature->IsSummon() || creature->IsVehicle() || creature->IsTrigger() || creature->IsPrivateObject())
        return RejectNameProbe(handler, "Target an ordinary living creature with a persistent spawn.");

    int32 const current = creature->m_unitData->SpellOverrideNameID;
    int32 wanted = current;
    if (action != "status")
    {
        if (current != 0 && current != StockNameId && !GetPublishedName(current))
            return RejectNameProbe(handler, "This creature already has another native name override. Select a different creature.");

        if (custom)
            wanted = *recordId;
        else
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
