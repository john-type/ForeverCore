#include "AsyncCallbackProcessor.h"
#include "Chat.h"
#include "ChatCommand.h"
#include "Config.h"
#include "DB2Stores.h"
#include "DatabaseEnv.h"
#include "ItemTemplate.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "RBAC.h"
#include "ScriptMgr.h"
#include "TransmogMgr.h"
#include "World.h"
#include "WorldSession.h"
#include <string>
#include <string_view>

using namespace Trinity::ChatCommands;

namespace
{
constexpr uint32 Oakwood = 399590;
constexpr uint32 Donor = 2312;
constexpr int32 Appearance = 63871;
constexpr int32 Icon = 132939;
constexpr uint16 Durability = 25;
constexpr char Name[] = "Oakwood Gloves";
constexpr char Description[] = "Made for those who work the land.";

enum class State { Idle, Checking, Writing, Published, Blocked };
State ProbeState = State::Idle;
std::string_view Failure;
uint32 LocaleMask = 0;
AsyncCallbackProcessor<QueryCallback> Queries;
AsyncCallbackProcessor<TransactionCallback> Transactions;

constexpr char WorldIsFree[] = R"sql(
SELECT NOT (
    EXISTS (SELECT 1 FROM classic_item_durability WHERE entry = 399590)
    OR EXISTS (SELECT 1 FROM classic_item_damage WHERE entry = 399590)
    OR EXISTS (SELECT 1 FROM item_template_addon WHERE Id = 399590)
    OR EXISTS (SELECT 1 FROM item_script_names WHERE Id = 399590)
    OR EXISTS (SELECT 1 FROM item_random_bonus_list_template WHERE Id = 399590)
)
)sql";

constexpr char HotfixesAreFree[] = R"sql(
(SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE()
    AND table_name IN ('item', 'item_sparse', 'item_modified_appearance', 'hotfix_data') AND engine = 'InnoDB') = 4
AND NOT (
    EXISTS (SELECT 1 FROM item WHERE ID = 399590)
    OR EXISTS (SELECT 1 FROM item_sparse WHERE ID = 399590)
    OR EXISTS (SELECT 1 FROM item_sparse_locale WHERE ID = 399590)
    OR EXISTS (SELECT 1 FROM item_search_name WHERE ID = 399590)
    OR EXISTS (SELECT 1 FROM item_modified_appearance WHERE ID = 399590 OR ItemID = 399590)
    OR EXISTS (SELECT 1 FROM item_modified_appearance_extra WHERE ID = 399590)
    OR EXISTS (SELECT 1 FROM item_x_item_effect WHERE ItemID = 399590)
    OR EXISTS (SELECT 1 FROM item_x_bonus_tree WHERE ItemID = 399590)
    OR EXISTS (SELECT 1 FROM item_spec_override WHERE ItemID = 399590)
    OR EXISTS (SELECT 1 FROM hotfix_data WHERE Id IN (27000600, 27000601, 27000602)
        OR UniqueId IN (1900000600, 1900000601, 1900000602)
        OR (RecordId = 399590 AND TableHash IN (1344507586, 2442913102, 3834752085, 428746933)))
    OR EXISTS (SELECT 1 FROM hotfix_blob WHERE RecordId = 399590 AND TableHash IN (1344507586, 2442913102, 3834752085, 428746933))
    OR EXISTS (SELECT 1 FROM hotfix_optional_data WHERE RecordId = 399590 AND TableHash IN (1344507586, 2442913102, 3834752085, 428746933))
)
)sql";

constexpr char InsertItem[] = R"sql(
INSERT INTO item (ID, ClassID, SubclassID, Material, InventoryType, SoundOverrideSubclassID, IconFileDataID, ItemGroupSoundsID, VerifiedBuild)
SELECT 399590, 4, 2, 8, 10, -1, 132939, 7, 71037 WHERE @woweditor_oakwood_free
)sql";

constexpr char InsertSparse[] = R"sql(
INSERT INTO item_sparse (ID, Description, Display3, Display2, Display1, Display, StatPercentEditor1, StatPercentEditor2,
    StatModifierBonusStat1, StatModifierBonusStat2, StatModifierBonusStat3, StatModifierBonusStat4, StatModifierBonusStat5,
    StatModifierBonusStat6, StatModifierBonusStat7, StatModifierBonusStat8, StatModifierBonusStat9, StatModifierBonusStat10,
    Stackable, AllowableRace1, AllowableRace2, VendorStackCount, PriceVariance, PriceRandomValue, Flags2,
    ItemLevel, AllowableClass, Material, Bonding, RequiredLevel, InventoryType, OverallQualityID, VerifiedBuild)
SELECT 399590, 'Made for those who work the land.', '', '', '', 'Oakwood Gloves', 10000, 15000,
    4, 7, -1, -1, -1, -1, -1, -1, -1, -1, 1, -1, -1, 1, 1, 1, 4194304, 13, -1, 8, 2, 10, 10, 2, 71037
WHERE @woweditor_oakwood_free
)sql";

constexpr char InsertAppearance[] = R"sql(
INSERT INTO item_modified_appearance (ID, ItemID, ItemAppearanceModifierID, ItemAppearanceID, OrderIndex, TransmogSourceTypeEnum, Flags, VerifiedBuild)
SELECT 399590, 399590, 0, 63871, 0, 8, 0, 71037 WHERE @woweditor_oakwood_free
)sql";

constexpr char InsertHotfixes[] = R"sql(
INSERT INTO hotfix_data (Id, UniqueId, TableHash, RecordId, Status, VerifiedBuild)
SELECT 27000600, 1900000600, 1344507586, 399590, 1, 71037 WHERE @woweditor_oakwood_free
UNION ALL SELECT 27000601, 1900000601, 2442913102, 399590, 1, 71037 WHERE @woweditor_oakwood_free
UNION ALL SELECT 27000602, 1900000602, 3834752085, 399590, 1, 71037 WHERE @woweditor_oakwood_free
)sql";

constexpr char Readback[] = R"sql(
SELECT EXISTS (
    SELECT 1 FROM item i
    JOIN item_sparse s ON s.ID = i.ID AND s.VerifiedBuild = i.VerifiedBuild
    JOIN item_modified_appearance a ON a.ID = i.ID AND a.ItemID = i.ID AND a.VerifiedBuild = i.VerifiedBuild
    WHERE i.ID = 399590 AND i.VerifiedBuild = 71037 AND i.ClassID = 4 AND i.SubclassID = 2 AND i.InventoryType = 10
        AND i.Material = 8 AND i.IconFileDataID = 132939 AND i.SoundOverrideSubclassID = -1 AND i.ItemGroupSoundsID = 7
        AND BINARY s.Display = 'Oakwood Gloves' AND BINARY s.Description = 'Made for those who work the land.'
        AND s.ItemLevel = 13 AND s.RequiredLevel = 10 AND s.OverallQualityID = 2 AND s.Bonding = 2 AND s.InventoryType = 10
        AND s.StatPercentEditor1 = 10000 AND s.StatPercentEditor2 = 15000 AND s.StatModifierBonusStat1 = 4 AND s.StatModifierBonusStat2 = 7
        AND s.QualityModifier = 0 AND s.Flags2 = 4194304 AND a.ItemAppearanceID = 63871 AND a.ItemAppearanceModifierID = 0 AND a.OrderIndex = 0
        AND a.TransmogSourceTypeEnum = 8 AND a.Flags = 0
) AND (SELECT COUNT(*) FROM hotfix_data WHERE RecordId = 399590 AND Status = 1 AND VerifiedBuild = 71037
    AND (Id, UniqueId, TableHash) IN ((27000600, 1900000600, 1344507586),
        (27000601, 1900000601, 2442913102), (27000602, 1900000602, 3834752085))) = 3
)sql";

bool Confirmed(QueryResult const& result)
{
    return result && result->Fetch()[0].GetUInt64() != 0;
}

void Block(std::string_view reason)
{
    ProbeState = State::Blocked;
    Failure = reason;
    TC_LOG_ERROR("scripts.woweditor", "Oakwood item probe: {}", reason);
}

bool CanRegister()
{
    ItemEntry const* donor = sItemStore.LookupEntry(Donor);
    ItemAppearanceEntry const* appearance = sItemAppearanceStore.LookupEntry(Appearance);
    return donor && donor->IconFileDataID == Icon && appearance && appearance->ItemDisplayInfoID == 5406
        && !sObjectMgr->GetItemTemplate(Oakwood) && sItemStore.CanRegisterRuntimeRecord(Oakwood)
        && sItemSparseStore.CanRegisterRuntimeRecord(Oakwood) && sItemModifiedAppearanceStore.CanRegisterRuntimeRecord(Oakwood)
        && TransmogMgr::CanRegisterRuntimeItemAppearance(Oakwood) && sDB2Manager.CanRegisterRuntimeItemHotfixes(Oakwood, Oakwood, LocaleMask);
}

void Register()
{
    if (!CanRegister())
    {
        Block("The database has the item, but runtime registration is no longer available. Check the log and restart to load the committed rows.");
        return;
    }

    ItemEntry basic{};
    basic.ID = Oakwood;
    basic.ClassID = ITEM_CLASS_ARMOR;
    basic.SubclassID = ITEM_SUBCLASS_ARMOR_LEATHER;
    basic.Material = 8;
    basic.InventoryType = INVTYPE_HANDS;
    basic.SoundOverrideSubclassID = -1;
    basic.IconFileDataID = Icon;
    basic.ItemGroupSoundsID = 7;

    ItemSparseEntry sparse{};
    sparse.ID = Oakwood;
    sparse.Description.Str.fill(Description);
    sparse.Display.Str.fill(Name);
    sparse.Display1.Str.fill("");
    sparse.Display2.Str.fill("");
    sparse.Display3.Str.fill("");
    sparse.StatPercentEditor[0] = 10000;
    sparse.StatPercentEditor[1] = 15000;
    sparse.StatModifierBonusStat.fill(-1);
    sparse.StatModifierBonusStat[0] = ITEM_MOD_STRENGTH;
    sparse.StatModifierBonusStat[1] = ITEM_MOD_STAMINA;
    sparse.Stackable = 1;
    sparse.AllowableRace.RawValue.fill(-1);
    sparse.VendorStackCount = 1;
    sparse.PriceVariance = 1.0f;
    sparse.PriceRandomValue = 1.0f;
    sparse.Flags[1] = ITEM_FLAG2_NO_SOURCE_FOR_ITEM_VISUAL; // The disposable probe does not unlock an account collection entry.
    sparse.ItemLevel = 13;
    sparse.AllowableClass = -1;
    sparse.Material = 8;
    sparse.Bonding = BIND_ON_EQUIP;
    sparse.RequiredLevel = 10;
    sparse.InventoryType = INVTYPE_HANDS;
    sparse.OverallQualityID = ITEM_QUALITY_UNCOMMON;

    ItemModifiedAppearanceEntry const modified{ Oakwood, Oakwood, 0, Appearance, 0, 8, 0 };
    ItemEntry const* storedBasic = sItemStore.RegisterRuntimeRecord(basic);
    ItemSparseEntry const* storedSparse = sItemSparseStore.RegisterRuntimeRecord(sparse);
    ItemModifiedAppearanceEntry const* storedAppearance = sItemModifiedAppearanceStore.RegisterRuntimeRecord(modified);
    if (!storedBasic || !storedSparse || !storedAppearance || !TransmogMgr::RegisterRuntimeItemAppearance(*storedAppearance)
        || !sDB2Manager.RegisterRuntimeItemHotfixes(Oakwood, Oakwood, LocaleMask)
        || !sObjectMgr->PublishRuntimeItemTemplate(*storedBasic, *storedSparse, Durability))
    {
        Block("The database has the item, but runtime publication could not finish. Do not reinsert the rows. Restart to recover.");
        return;
    }

    ProbeState = State::Published;
    sDB2Manager.NotifyRuntimeItemHotfixes();
    TC_LOG_INFO("scripts.woweditor", "Published Oakwood Gloves ({}) and queued the native hotfix offer.", Oakwood);
}

void WriteHotfixes()
{
    ProbeState = State::Writing;
    HotfixDatabaseTransaction transaction = HotfixDatabase.BeginTransaction();
    transaction->RequireAtomicExecution();
    transaction->PAppend("SET @woweditor_oakwood_free = ({})", HotfixesAreFree);
    transaction->Append(InsertItem);
    transaction->Append(InsertSparse);
    transaction->Append(InsertAppearance);
    transaction->Append(InsertHotfixes);
    Transactions.AddCallback(HotfixDatabase.AsyncCommitTransaction(transaction)).AfterComplete([](bool)
    {
        // Inspect the durable result even if the transaction acknowledgment was lost.
        Queries.AddCallback(HotfixDatabase.AsyncQuery(Readback).WithCallback([](QueryResult result)
        {
            if (Confirmed(result))
                Register();
            else
                Block("The database did not confirm all Oakwood records. No item was registered in this process.");
        }));
    });
}

void Begin()
{
    ProbeState = State::Checking;
    for (uint32 index = 0; index < TOTAL_LOCALES; ++index)
    {
        auto const locale = LocaleConstant(index);
        if (IsValidLocale(locale) && sWorld->GetAvailableDbcLocale(locale) == locale)
            LocaleMask |= 1u << index;
    }

    if (!CanRegister())
    {
        Block("Oakwood's ID is occupied, runtime slots are in use, or the stock donor data is missing.");
        return;
    }
    Queries.AddCallback(CharacterDatabase.AsyncQuery("SELECT NOT EXISTS (SELECT 1 FROM item_instance WHERE itemEntry = 399590)")
        .WithCallback([](QueryResult instances)
    {
        if (!Confirmed(instances))
        {
            Block("The character database has an item 399590 instance or its check failed.");
            return;
        }
        Queries.AddCallback(WorldDatabase.AsyncQuery(WorldIsFree).WithCallback([](QueryResult world)
        {
            if (!Confirmed(world))
            {
                Block("A world definition already uses item 399590 or the world check failed.");
                return;
            }

            std::string const query = "SELECT " + std::string(HotfixesAreFree);
            Queries.AddCallback(HotfixDatabase.AsyncQuery(query.c_str()).WithCallback([](QueryResult hotfixes)
            {
                if (Confirmed(hotfixes))
                    WriteHotfixes();
                else
                    Block("An Oakwood hotfix ID is occupied, the required tables are not InnoDB, or the hotfix check failed.");
            }));
        }));
    }));
}

bool Reject(ChatHandler* handler, std::string_view message)
{
    handler->SendSysMessage(message);
    handler->SetSentErrorMessage(true);
    return false;
}

bool HandleItemProbe(ChatHandler* handler, std::string_view action)
{
    WorldSession* session = handler->GetSession();
    if (!session || session->GetSecurity() < SEC_GAMEMASTER || !session->HasPermission(rbac::RBAC_PERM_COMMAND_ADDITEM))
        return Reject(handler, "The WoWEditor item probe requires an in-game GM with .additem permission.");
    if (!sConfigMgr->GetBoolDefault("WoWEditor.Enable", false, true)
        || !sConfigMgr->GetBoolDefault("WoWEditor.ItemProbe.Enable", false, true))
        return Reject(handler, "Enable WoWEditor and WoWEditor.ItemProbe.Enable to use the Oakwood item probe.");

    if (action == "status")
    {
        if (ProbeState == State::Blocked)
            return Reject(handler, Failure);
        if (ProbeState == State::Published)
            handler->SendSysMessage(session->HasDeliveredRuntimeItemHotfixes()
                ? "Oakwood Gloves (399590) are registered. This session requested and was sent all three native hotfix records. Run .additem 399590 1."
                : "Oakwood Gloves (399590) are registered. This session has not yet requested and been sent all three native hotfix records.");
        else if (sObjectMgr->GetItemTemplate(Oakwood))
            handler->SendSysMessage("An item at 399590 is already registered. A fresh live publication must start with this ID absent.");
        else if (ProbeState == State::Idle)
            handler->SendSysMessage("Item 399590 is absent. Use .woweditor itemprobe publish to start.");
        else
            handler->SendSysMessage("Oakwood Gloves are pending database checks. Use .woweditor itemprobe status again shortly.");
        return true;
    }

    if (action != "publish")
        return Reject(handler, "Use .woweditor itemprobe status or .woweditor itemprobe publish.");
    if (ProbeState != State::Idle || sObjectMgr->GetItemTemplate(Oakwood))
        return Reject(handler, "The Oakwood probe is already running, blocked, or present. Use .woweditor itemprobe status.");

    Begin();
    if (ProbeState == State::Blocked)
        return Reject(handler, Failure);
    handler->SendSysMessage("Oakwood Gloves queued. Use .woweditor itemprobe status before granting the item.");
    return true;
}

class WoWEditorItemProbeCommands final : public CommandScript
{
public:
    WoWEditorItemProbeCommands() : CommandScript("WoWEditorItemProbeCommands") { }

    std::span<ChatCommandBuilder const> GetCommands() const override
    {
        static ChatCommandTable probe = { { "itemprobe", HandleItemProbe, rbac::RBAC_PERM_COMMAND_ADDITEM, Console::No } };
        static ChatCommandTable commands = { { "woweditor", probe } };
        return commands;
    }
};

class WoWEditorItemProbeWorld final : public WorldScript
{
public:
    WoWEditorItemProbeWorld() : WorldScript("WoWEditorItemProbeWorld") { }

    void OnBeforeMapsUpdate(uint32) override
    {
        Transactions.ProcessReadyCallbacks();
        Queries.ProcessReadyCallbacks();
    }
};
}

void AddSC_wow_editor_item_probe()
{
    new WoWEditorItemProbeCommands();
    new WoWEditorItemProbeWorld();
}
