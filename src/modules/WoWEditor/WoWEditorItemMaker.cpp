#include "WoWEditorItemMaker.h"
#include "WoWEditorArmor.h"
#include "WoWEditorItemCatalog.h"
#include "AsyncCallbackProcessor.h"
#include "Chat.h"
#include "ChatCommand.h"
#include "Config.h"
#include "DatabaseEnv.h"
#include "DB2Stores.h"
#include "Log.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "RBAC.h"
#include "ScriptMgr.h"
#include "StringFormat.h"
#include "TransmogMgr.h"
#include "World.h"
#include "WorldSession.h"
#include <algorithm>
#include <charconv>
#include <memory>

using namespace Trinity::ChatCommands;

namespace WoWEditor::ItemMaker
{
namespace
{
constexpr uint32 FirstID = 399600;
constexpr uint32 LastID = 409599;
constexpr uint32 FirstPush = 28000000;
constexpr uint32 LastPush = 28029999;
constexpr uint32 FirstSeed = 1910000000;
constexpr uint32 LastSeed = 1910029999;
constexpr uint32 Build = 71037;
constexpr unsigned MaxAttempts = 16;

struct IDs
{
    uint32 Item;
    uint32 Appearance;
    uint32 Push;
    uint32 Seed;

    bool IsValid() const
    {
        return Item >= FirstID && Item <= LastID && Appearance >= FirstID && Appearance <= LastID
            && Push >= FirstPush && Push <= LastPush - 2 && (Push - FirstPush) % 3 == 0
            && Seed >= FirstSeed && Seed <= LastSeed - 2 && (Seed - FirstSeed) % 3 == 0;
    }
};

struct Publication
{
    uint32 Account;
    std::string Key;
    ArmorDraft Draft;
    CompiledArmor Rows;
    std::string Canonical;
    unsigned Attempts = 0;
    PublishCompletion Completion;
};

std::unique_ptr<Publication> Pending;
bool Adopting = false;
AsyncCallbackProcessor<QueryCallback> Queries;
AsyncCallbackProcessor<TransactionCallback> Transactions;

std::string Binary(std::string_view text)
{
    constexpr char Hex[] = "0123456789ABCDEF";
    std::string literal = "X'";
    literal.reserve(3 + 2 * text.size());
    for (unsigned char byte : text)
    {
        literal += Hex[byte >> 4];
        literal += Hex[byte & 15];
    }
    literal += '\'';
    return literal;
}

std::string Canonical(ArmorDraft const& draft)
{
    return Trinity::StringFormat("1/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}:{}{}", draft.Donor, uint32(draft.Quality),
        uint32(draft.Subclass), uint32(draft.Slot), draft.ItemLevel, uint32(draft.RequiredLevel), uint32(draft.Bonding),
        draft.Durability ? std::to_string(*draft.Durability) : "-", draft.SellPrice,
        draft.Attributes[0], draft.Attributes[1], draft.Attributes[2], draft.Attributes[3], draft.Attributes[4],
        draft.Name.size(), draft.Name, draft.Flavor);
}

bool Confirmed(QueryResult const& result)
{
    return result && result->Fetch()[0].GetUInt64() != 0;
}

void Tell(uint32 account, std::string_view message)
{
    if (WorldSession* session = sWorld->FindSession(account))
        ChatHandler(session).SendSysMessage(message);
}

void Finish(std::string_view message, bool success = false, uint32 itemId = 0, char const* error = "DATABASE_ERROR")
{
    if (success)
        TC_LOG_INFO("scripts.woweditor", "{}", message);
    else
        TC_LOG_WARN("scripts.woweditor", "{}", message);
    auto finished = std::move(Pending);
    if (finished->Completion)
        finished->Completion({ success, success ? std::to_string(itemId) : error });
    else
        Tell(finished->Account, message);
}

uint32 AvailableLocales()
{
    uint32 mask = 0;
    for (uint32 index = 0; index < TOTAL_LOCALES; ++index)
    {
        auto const locale = LocaleConstant(index);
        if (IsValidLocale(locale) && sWorld->GetAvailableDbcLocale(locale) == locale)
            mask |= 1u << index;
    }
    return mask;
}

bool CanPublish(IDs const& ids, uint32 locales)
{
    return ids.IsValid() && !sObjectMgr->GetItemTemplate(ids.Item) && sItemStore.CanRegisterRuntimeRecord(ids.Item)
        && sItemSparseStore.CanRegisterRuntimeRecord(ids.Item) && sItemModifiedAppearanceStore.CanRegisterRuntimeRecord(ids.Appearance)
        && TransmogMgr::CanRegisterRuntimeItemAppearance(ids.Item)
        && sDB2Manager.CanRegisterRuntimeItemHotfixes(ids.Item, ids.Appearance, locales, ids.Push, ids.Seed);
}

void Activate(IDs const& ids)
{
    if (ItemTemplate const* item = sObjectMgr->GetItemTemplate(ids.Item))
    {
        auto const* appearance = TransmogMgr::GetDefaultItemModifiedAppearance(ids.Item);
        if (!appearance || appearance->ID != ids.Appearance || item->GetBaseItemLevel() != Pending->Draft.ItemLevel
            || item->GetBaseRequiredLevel() != Pending->Draft.RequiredLevel
            || (Pending->Draft.Durability && item->MaxDurability != *Pending->Draft.Durability))
        {
            Finish("Item Maker found the saved receipt, but the loaded item differs. Check the database before granting it.", false, 0, "PUBLICATION_INCOMPLETE");
            return;
        }

        ItemCatalog::Published(ids.Item);
        Finish(Trinity::StringFormat("Item Maker already published {} ({}). The request still refers to the same item.", Pending->Draft.Name, ids.Item), true, ids.Item);
        return;
    }

    uint32 const locales = AvailableLocales();
    if (CanPublish(ids, locales))
    {
        CompiledArmor& rows = Pending->Rows;
        rows.Basic.ID = rows.Sparse.ID = rows.Appearance.ItemID = ids.Item;
        rows.Appearance.ID = ids.Appearance;
        ItemEntry const* item = sItemStore.RegisterRuntimeRecord(rows.Basic);
        ItemSparseEntry const* sparse = sItemSparseStore.RegisterRuntimeRecord(rows.Sparse, rows.Text);
        ItemModifiedAppearanceEntry const* appearance = sItemModifiedAppearanceStore.RegisterRuntimeRecord(rows.Appearance);
        if (item && sparse && appearance && TransmogMgr::RegisterRuntimeItemAppearance(*appearance)
            && sDB2Manager.RegisterRuntimeItemHotfixes(ids.Item, ids.Appearance, locales, ids.Push, ids.Seed)
            && sObjectMgr->PublishManagedItemTemplate(*item, *sparse, Pending->Draft.Durability))
        {
            ItemCatalog::Published(ids.Item);
            sDB2Manager.NotifyRuntimeItemHotfixes(ids.Item);
            Finish(Trinity::StringFormat("Item Maker published {} ({}). It is in Custom and its native hotfix offer is queued. No item was granted.",
                Pending->Draft.Name, ids.Item), true, ids.Item);
            return;
        }
    }

    Finish(Trinity::StringFormat("Item Maker committed item {}, but live registration did not finish. Keep the saved receipt and restart to load it.", ids.Item),
        false, 0, "PUBLICATION_INCOMPLETE");
}

std::string HotfixManifestMatches(std::string_view item, std::string_view appearance, std::string_view push, std::string_view seed)
{
    return Trinity::StringFormat("(SELECT COUNT(*) FROM hotfix_data WHERE Status = 1 AND VerifiedBuild = {0} AND "
        "((Id = {1} AND UniqueId = {2} AND TableHash = 1344507586 AND RecordId = {3}) OR "
        "(Id = {1} + 1 AND UniqueId = {2} + 1 AND TableHash = 2442913102 AND RecordId = {3}) OR "
        "(Id = {1} + 2 AND UniqueId = {2} + 2 AND TableHash = 3834752085 AND RecordId = {4}))) = 3", Build, push, seed, item, appearance);
}

std::string NativeRowsMatch()
{
    CompiledArmor const& rows = Pending->Rows;
    std::string stats;
    for (std::size_t index = 0; index < rows.Sparse.StatPercentEditor.size(); ++index)
        stats += Trinity::StringFormat(" AND s.StatPercentEditor{} = {} AND s.StatModifierBonusStat{} = {}", index + 1,
            rows.Sparse.StatPercentEditor[index], index + 1, rows.Sparse.StatModifierBonusStat[index]);

    return Trinity::StringFormat("EXISTS (SELECT 1 FROM item i JOIN item_sparse s ON s.ID = i.ID AND s.VerifiedBuild = i.VerifiedBuild "
        "JOIN item_modified_appearance a ON a.ID = o.appearanceId AND a.ItemID = i.ID AND a.VerifiedBuild = i.VerifiedBuild "
        "WHERE i.ID = o.itemId AND i.VerifiedBuild = {} AND i.ClassID = {} AND i.SubclassID = {} AND i.Material = {} "
        "AND i.InventoryType = {} AND i.SoundOverrideSubclassID = {} AND i.IconFileDataID = {} AND i.ItemGroupSoundsID = {} "
        "AND BINARY s.Display = {} AND BINARY s.Description = {} AND s.QualityModifier = 0 AND s.Flags2 = {} "
        "AND s.ItemLevel = {} AND s.RequiredLevel = {} AND s.OverallQualityID = {} AND s.Bonding = {} AND s.InventoryType = {} "
        "AND s.Material = {} AND s.SellPrice = {} AND s.SocketType1 = 0 AND s.SocketType2 = 0 AND s.SocketType3 = 0{} "
        "AND a.ItemAppearanceID = {} AND a.ItemAppearanceModifierID = 0 AND a.OrderIndex = 0 AND a.TransmogSourceTypeEnum = {} AND a.Flags = 0) AND {}",
        Build, rows.Basic.ClassID, uint32(rows.Basic.SubclassID), uint32(rows.Basic.Material), int32(rows.Basic.InventoryType),
        int32(rows.Basic.SoundOverrideSubclassID), rows.Basic.IconFileDataID, rows.Basic.ItemGroupSoundsID,
        Binary(Pending->Draft.Name), Binary(Pending->Draft.Flavor), rows.Sparse.Flags[1], rows.Sparse.ItemLevel,
        int32(rows.Sparse.RequiredLevel), int32(rows.Sparse.OverallQualityID), uint32(rows.Sparse.Bonding), int32(rows.Sparse.InventoryType),
        uint32(rows.Sparse.Material), rows.Sparse.SellPrice, stats, rows.Appearance.ItemAppearanceID, uint32(rows.Appearance.TransmogSourceTypeEnum),
        HotfixManifestMatches("o.itemId", "o.appearanceId", "o.firstPushId", "o.firstUniqueSeed"));
}

void Allocate();

void ReadReceipt(bool afterWrite, bool transactionAcknowledged = true)
{
    std::string const query = Trinity::StringFormat("SELECT o.itemId, o.appearanceId, o.firstPushId, o.firstUniqueSeed, "
        "o.draft = {}, o.durabilityOverride <=> {}, o.donorItemId = {}, o.origin = 0, {} "
        "FROM (SELECT 1) sentinel LEFT JOIN woweditor_item o ON o.creatorAccount = {} AND o.requestKey = {}",
        Binary(Pending->Canonical), Pending->Draft.Durability ? std::to_string(*Pending->Draft.Durability) : "NULL",
        Pending->Draft.Donor, NativeRowsMatch(), Pending->Account, Binary(Pending->Key));
    Queries.AddCallback(HotfixDatabase.AsyncQuery(query.c_str()).WithCallback([afterWrite, transactionAcknowledged](QueryResult result)
    {
        if (!result)
        {
            Finish("Item Maker could not verify the saved receipt. Retry with the same request key to check it safely.");
            return;
        }

        Field const* field = result->Fetch();
        if (field[0].IsNull())
        {
            if (!afterWrite || transactionAcknowledged)
                Allocate();
            else
                Finish("Item Maker found no committed receipt after the failed write. You can retry with the same request key.");
            return;
        }
        if (!field[4].GetUInt64())
        {
            Finish("Item Maker already used this request key for a different draft. Reuse its original values or choose a new key.", false, 0, "REQUEST_CONFLICT");
            return;
        }
        if (!field[5].GetUInt64() || !field[6].GetUInt64() || !field[7].GetUInt64() || !field[8].GetUInt64())
        {
            Finish("Item Maker found an inconsistent saved receipt. Check its native rows before granting the item.", false, 0, "PUBLICATION_INCOMPLETE");
            return;
        }

        Activate({ field[0].GetUInt32(), field[1].GetUInt32(), field[2].GetUInt32(), field[3].GetUInt32() });
    }));
}

void Write(IDs const& ids, bool free)
{
    auto transaction = HotfixDatabase.BeginTransaction();
    transaction->RequireAtomicExecution();
    // Updating this single row serializes allocators even when two realms share a hotfix database.
    transaction->PAppend("UPDATE woweditor_item_allocator SET nextItemId = {} + 1, nextAppearanceId = {} + 1, nextPushId = {} + 3, "
        "nextUniqueSeed = {} + 3 WHERE id = 1 AND nextItemId = {} AND nextAppearanceId = {} AND nextPushId = {} AND nextUniqueSeed = {}",
        ids.Item, ids.Appearance, ids.Push, ids.Seed, ids.Item, ids.Appearance, ids.Push, ids.Seed);
    transaction->Append("SET @woe_claim = ROW_COUNT() = 1, @woe_insert = 0");

    if (free)
    {
        transaction->PAppend(R"sql(
SET @woe_insert = @woe_claim AND NOT (
    EXISTS (SELECT 1 FROM woweditor_item WHERE (creatorAccount = {4} AND requestKey = {5})
        OR itemId = {0} OR appearanceId = {1} OR firstPushId BETWEEN {2} - 2 AND {2} + 2 OR firstUniqueSeed BETWEEN {3} - 2 AND {3} + 2)
    OR EXISTS (SELECT 1 FROM item WHERE ID = {0})
    OR EXISTS (SELECT 1 FROM item_sparse WHERE ID = {0})
    OR EXISTS (SELECT 1 FROM item_sparse_locale WHERE ID = {0})
    OR EXISTS (SELECT 1 FROM item_search_name WHERE ID = {0})
    OR EXISTS (SELECT 1 FROM item_modified_appearance WHERE ID = {1} OR ItemID = {0})
    OR EXISTS (SELECT 1 FROM item_modified_appearance_extra WHERE ID = {1})
    OR EXISTS (SELECT 1 FROM item_x_item_effect WHERE ItemID = {0})
    OR EXISTS (SELECT 1 FROM item_x_bonus_tree WHERE ItemID = {0})
    OR EXISTS (SELECT 1 FROM item_spec_override WHERE ItemID = {0})
    OR EXISTS (SELECT 1 FROM hotfix_data WHERE Id BETWEEN {2} AND {2} + 2 OR UniqueId BETWEEN {3} AND {3} + 2
        OR (RecordId = {0} AND TableHash IN (1344507586,2442913102,428746933)) OR (RecordId = {1} AND TableHash = 3834752085))
    OR EXISTS (SELECT 1 FROM hotfix_blob WHERE (RecordId = {0} AND TableHash IN (1344507586,2442913102,428746933))
        OR (RecordId = {1} AND TableHash = 3834752085))
    OR EXISTS (SELECT 1 FROM hotfix_optional_data WHERE (RecordId = {0} AND TableHash IN (1344507586,2442913102,428746933))
        OR (RecordId = {1} AND TableHash = 3834752085))
)
)sql", ids.Item, ids.Appearance, ids.Push, ids.Seed, Pending->Account, Binary(Pending->Key));

        CompiledArmor const& rows = Pending->Rows;
        transaction->PAppend("INSERT INTO woweditor_item (itemId,appearanceId,firstPushId,firstUniqueSeed,creatorAccount,requestKey,origin,"
            "donorItemId,durabilityOverride,draft) SELECT {},{},{},{},{},{},0,{},{},{} WHERE @woe_insert", ids.Item, ids.Appearance,
            ids.Push, ids.Seed, Pending->Account, Binary(Pending->Key), Pending->Draft.Donor,
            Pending->Draft.Durability ? std::to_string(*Pending->Draft.Durability) : "NULL", Binary(Pending->Canonical));
        transaction->PAppend("INSERT INTO item (ID,ClassID,SubclassID,Material,InventoryType,SoundOverrideSubclassID,IconFileDataID,"
            "ItemGroupSoundsID,VerifiedBuild) SELECT {},{},{},{},{},{},{},{},{} WHERE @woe_insert", ids.Item, rows.Basic.ClassID,
            uint32(rows.Basic.SubclassID), uint32(rows.Basic.Material), int32(rows.Basic.InventoryType), int32(rows.Basic.SoundOverrideSubclassID),
            rows.Basic.IconFileDataID, rows.Basic.ItemGroupSoundsID, Build);

        std::string statColumns, statValues;
        for (std::size_t index = 0; index < rows.Sparse.StatPercentEditor.size(); ++index)
        {
            statColumns += Trinity::StringFormat(",StatPercentEditor{0},StatModifierBonusStat{0}", index + 1);
            statValues += Trinity::StringFormat(",{},{}", rows.Sparse.StatPercentEditor[index], rows.Sparse.StatModifierBonusStat[index]);
        }
        transaction->PAppend("INSERT INTO item_sparse (ID,Description,Display3,Display2,Display1,Display,Stackable,AllowableRace1,AllowableRace2,"
            "VendorStackCount,PriceVariance,PriceRandomValue,Flags2,ItemLevel,AllowableClass,Material,Bonding,RequiredLevel,InventoryType,OverallQualityID,SellPrice,VerifiedBuild{}) "
            "SELECT {},{},'','','',{},1,-1,-1,1,1,1,{},{},-1,{},{},{},{},{},{},{}{} WHERE @woe_insert", statColumns, ids.Item,
            Binary(Pending->Draft.Flavor), Binary(Pending->Draft.Name), rows.Sparse.Flags[1], rows.Sparse.ItemLevel, uint32(rows.Sparse.Material),
            uint32(rows.Sparse.Bonding), int32(rows.Sparse.RequiredLevel), int32(rows.Sparse.InventoryType), int32(rows.Sparse.OverallQualityID),
            rows.Sparse.SellPrice, Build, statValues);
        transaction->PAppend("INSERT INTO item_modified_appearance (ID,ItemID,ItemAppearanceModifierID,ItemAppearanceID,OrderIndex,TransmogSourceTypeEnum,Flags,VerifiedBuild) "
            "SELECT {},{},0,{},0,{},0,{} WHERE @woe_insert", ids.Appearance, ids.Item, rows.Appearance.ItemAppearanceID,
            uint32(rows.Appearance.TransmogSourceTypeEnum), Build);
        transaction->PAppend("INSERT INTO hotfix_data (Id,UniqueId,TableHash,RecordId,Status,VerifiedBuild) "
            "SELECT {0},{1},1344507586,{2},1,{4} WHERE @woe_insert UNION ALL SELECT {0}+1,{1}+1,2442913102,{2},1,{4} WHERE @woe_insert "
            "UNION ALL SELECT {0}+2,{1}+2,3834752085,{3},1,{4} WHERE @woe_insert", ids.Push, ids.Seed, ids.Item, ids.Appearance, Build);
    }

    Transactions.AddCallback(HotfixDatabase.AsyncCommitTransaction(transaction)).AfterComplete([](bool confirmed)
    {
        // A missing commit acknowledgement is ambiguous. The durable request key decides.
        ReadReceipt(true, confirmed);
    });
}

void CheckWorld(IDs const& ids)
{
    std::string const query = Trinity::StringFormat("SELECT NOT (EXISTS (SELECT 1 FROM classic_item_durability WHERE entry = {0}) "
        "OR EXISTS(SELECT 1 FROM classic_item_damage WHERE entry = {0}) OR EXISTS(SELECT 1 FROM item_template_addon WHERE Id = {0}) "
        "OR EXISTS(SELECT 1 FROM item_script_names WHERE Id = {0}) OR EXISTS(SELECT 1 FROM item_random_bonus_list_template WHERE Id = {0}))", ids.Item);
    Queries.AddCallback(WorldDatabase.AsyncQuery(query.c_str()).WithCallback([ids](QueryResult world)
    {
        if (!world)
        {
            Finish("Item Maker could not check the world database. No item was published.");
            return;
        }
        if (!Confirmed(world))
        {
            Write(ids, false);
            return;
        }
        std::string const query = Trinity::StringFormat("SELECT NOT EXISTS (SELECT 1 FROM item_instance WHERE itemEntry = {})", ids.Item);
        Queries.AddCallback(CharacterDatabase.AsyncQuery(query.c_str()).WithCallback([ids](QueryResult characters)
        {
            if (!characters)
                Finish("Item Maker could not check the character database. No item was published.");
            else
                Write(ids, Confirmed(characters) && CanPublish(ids, AvailableLocales()));
        }));
    }));
}

void Allocate()
{
    if (++Pending->Attempts > MaxAttempts)
    {
        Finish("Item Maker found too many occupied allocations. Retry with the same request key to continue safely.");
        return;
    }
    Queries.AddCallback(HotfixDatabase.AsyncQuery("SELECT nextItemId,nextAppearanceId,nextPushId,nextUniqueSeed, "
        "(SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=DATABASE() AND engine='InnoDB' AND table_name IN "
        "('woweditor_item','woweditor_item_allocator','item','item_sparse','item_modified_appearance','hotfix_data'))=6 "
        "FROM woweditor_item_allocator WHERE id = 1")
        .WithCallback([](QueryResult result)
    {
        if (!result)
        {
            Finish("Item Maker could not read its allocator. Check the hotfix database migration.");
            return;
        }
        Field const* field = result->Fetch();
        if (!field[4].GetUInt64())
        {
            Finish("Item Maker requires InnoDB for its allocator, ownership, and native item tables.");
            return;
        }
        IDs const ids{ field[0].GetUInt32(), field[1].GetUInt32(), field[2].GetUInt32(), field[3].GetUInt32() };
        if (!ids.IsValid())
            Finish("Item Maker's reserved ID range is exhausted or invalid.");
        else if (!CanPublish(ids, AvailableLocales()))
            Write(ids, false);
        else
            CheckWorld(ids);
    }));
}

struct Legacy
{
    uint8 Origin;
    uint32 Item;
    uint32 Push;
    uint32 Seed;
    uint32 Donor;
    uint32 Icon;
    uint32 Appearance;
    uint32 SourceType;
    uint32 FirstStat;
    uint32 FirstAllocation;
    uint32 SecondAllocation;
    uint32 BonusArmor;
    std::string_view Name;
    std::string_view Flavor;
};

constexpr Legacy Briarwood{ 1, 399589, 27000589, 1900000589, 3058, 132955, 64154, 4, 3, 15000, 10000, 1,
    "Briarwood Gloves", "Stitched by the craftsmen of Elwynn." };
constexpr Legacy Oakwood{ 2, 399590, 27000600, 1900000600, 2312, 132939, 63871, 8, 4, 10000, 15000, 0,
    "Oakwood Gloves", "Made for those who work the land." };

void Adopt(uint32 account, Legacy item)
{
    Adopting = true;
    std::string const native = Trinity::StringFormat("EXISTS (SELECT 1 FROM item i JOIN item_sparse s ON s.ID=i.ID AND s.VerifiedBuild=i.VerifiedBuild "
        "JOIN item_modified_appearance a ON a.ID=i.ID AND a.ItemID=i.ID AND a.VerifiedBuild=i.VerifiedBuild WHERE i.ID={} AND i.VerifiedBuild={} "
        "AND i.ClassID=4 AND i.SubclassID=2 AND i.InventoryType=10 AND i.IconFileDataID={} AND BINARY s.Display={} AND BINARY s.Description={} "
        "AND s.ItemLevel=13 AND s.RequiredLevel=10 AND s.OverallQualityID=2 AND s.Bonding=2 AND s.QualityModifier={} AND s.StatModifierBonusStat1={} "
        "AND s.StatPercentEditor1={} AND s.StatModifierBonusStat2=7 AND s.StatPercentEditor2={} AND a.ItemAppearanceID={} AND a.TransmogSourceTypeEnum={} "
        "AND a.ItemAppearanceModifierID=0) AND {}", item.Item, Build, item.Icon, Binary(item.Name), Binary(item.Flavor), item.BonusArmor,
        item.FirstStat, item.FirstAllocation, item.SecondAllocation, item.Appearance, item.SourceType,
        HotfixManifestMatches(std::to_string(item.Item), std::to_string(item.Item), std::to_string(item.Push), std::to_string(item.Seed)));

    auto transaction = HotfixDatabase.BeginTransaction();
    transaction->RequireAtomicExecution();
    transaction->Append("UPDATE woweditor_item_allocator SET id = id WHERE id = 1");
    transaction->PAppend("INSERT INTO woweditor_item (itemId,appearanceId,firstPushId,firstUniqueSeed,origin,donorItemId) "
        "SELECT {0},{0},{1},{2},{3},{4} WHERE {5} AND NOT EXISTS (SELECT 1 FROM woweditor_item WHERE itemId={0} OR appearanceId={0} "
        "OR firstPushId BETWEEN {1}-2 AND {1}+2 OR firstUniqueSeed BETWEEN {2}-2 AND {2}+2)", item.Item, item.Push, item.Seed,
        uint32(item.Origin), item.Donor, native);
    Transactions.AddCallback(HotfixDatabase.AsyncCommitTransaction(transaction)).AfterComplete([account, item, native](bool)
    {
        std::string const readback = Trinity::StringFormat("SELECT ({0}) AND EXISTS (SELECT 1 FROM woweditor_item WHERE itemId={1} AND appearanceId={1} "
            "AND firstPushId={2} AND firstUniqueSeed={3} AND origin={4} AND donorItemId={5} AND durabilityOverride IS NULL)", native,
            item.Item, item.Push, item.Seed, uint32(item.Origin), item.Donor);
        Queries.AddCallback(HotfixDatabase.AsyncQuery(readback.c_str()).WithCallback([account, item](QueryResult result)
        {
            Adopting = false;
            if (!Confirmed(result))
            {
                Tell(account, "Item Maker could not verify the matching legacy item and its ownership. Its native records were left intact.");
                return;
            }
            ItemCatalog::Published(item.Item);
            Tell(account, Trinity::StringFormat("Item Maker registered {} ({}) in Custom. Its native records and existing copies were preserved.", item.Name, item.Item));
        }));
    });
}

bool Reject(ChatHandler* handler, std::string_view message)
{
    handler->SendSysMessage(message);
    handler->SetSentErrorMessage(true);
    return false;
}

bool HandleItemMaker(ChatHandler* handler, std::string_view action, Optional<std::string_view> key, Optional<uint32> profile,
    Optional<uint16> itemLevel, Optional<uint8> requiredLevel)
{
    WorldSession* session = handler->GetSession();
    if (!session || !session->GetPlayer() || session->GetSecurity() < SEC_GAMEMASTER || !session->HasPermission(rbac::RBAC_PERM_COMMAND_ADDITEM))
        return Reject(handler, "Item Maker requires an in-game GM with .additem permission.");
    if (!Available())
        return Reject(handler, "Item Maker authoring requires its hotfix migration and both WoWEditor.Enable and WoWEditor.ItemMaker.Enable.");

    if (action == "list" && !profile)
    {
        CatalogReply reply = ItemCatalog::Read(*session->GetPlayer(), "CUSTOM|0|0|" + EscapeField(key.value_or("")));
        if (!reply.Ok)
            return Reject(handler, reply.Value);
        // Chat interprets pipe escapes. The structured library reply is displayed with safe separators here.
        std::ranges::replace(reply.Value, '|', '/');
        handler->SendSysMessage("Custom items (next offset / total / revision / results): " + reply.Value);
        return true;
    }
    if (action == "status" && key && !profile)
    {
        uint32 id = 0;
        auto const [end, parse] = std::from_chars(key->data(), key->data() + key->size(), id);
        if (parse != std::errc{} || end != key->data() + key->size() || !id)
            return Reject(handler, "Enter a numeric item ID.");
        handler->PSendSysMessage("Item %u is %s. Native hotfix responses for this session: %s.", id,
            sObjectMgr->GetItemTemplate(id) ? "registered" : "absent",
            session->HasDeliveredRuntimeItemHotfixes(id) ? "sent" : "not observed (pending or client cache)");
        return true;
    }
    if (action == "adopt" && key && !profile && (*key == "briarwood" || *key == "oakwood"))
    {
        if (Pending || Adopting)
            return Reject(handler, "Item Maker is processing another request. Wait for its result.");
        Legacy const& legacy = *key == "briarwood" ? Briarwood : Oakwood;
        ItemTemplate const* item = sObjectMgr->GetItemTemplate(legacy.Item);
        auto const* appearance = TransmogMgr::GetDefaultItemModifiedAppearance(legacy.Item);
        if (!item || item->MaxDurability != 25 || !appearance || appearance->ID != legacy.Item || uint32(appearance->ItemAppearanceID) != legacy.Appearance)
            return Reject(handler, "The expected legacy item, appearance and 25 durability must already be loaded.");
        Adopt(session->GetAccountId(), legacy);
        handler->SendSysMessage("Item Maker is checking and registering the existing item.");
        return true;
    }

    if (action != "publish" || !key || !profile || (*profile != 1 && *profile != 2))
        return Reject(handler, "Use .woweditor itemmaker publish <request-key> <1|2> [item-level] [required-level], list [entry], status <entry>, or adopt <briarwood|oakwood>.");
    if (key->empty() || key->size() > 48 || !std::ranges::all_of(*key, [](char c)
        { return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '-' || c == '_'; }))
        return Reject(handler, "Use 1 to 48 letters, digits, dashes or underscores for the request key.");
    if (Pending || Adopting)
        return Reject(handler, "Item Maker is processing another request. Wait for its result and retry with the same key.");

    bool const first = *profile == 1;
    ArmorDraft draft{ first ? "Alderhide Gloves" : "Hearthwork Gloves", first ? "Soft as bark after rain." : "Warm hands make light work.",
        first ? 2312u : 3058u, 2, 2, 10, itemLevel.value_or(13), requiredLevel.value_or(first ? 10 : 11), 2,
        uint16(first ? 37 : 52), first ? 123u : 234u, first ? std::array<uint32, 5>{ 2, 0, 3, 0, 0 } : std::array<uint32, 5>{ 0, 4, 2, 0, 0 } };
    CatalogReply const submitted = Submit(session->GetAccountId(), *key, std::move(draft), {});
    if (submitted.Value != "PENDING")
        return Reject(handler, submitted.Value);
    handler->SendSysMessage("Item Maker is checking the saved request and preparing publication. Keep this request key for any retry.");
    return true;
}

class WoWEditorItemMakerCommands final : public CommandScript
{
public:
    WoWEditorItemMakerCommands() : CommandScript("WoWEditorItemMakerCommands") { }

    std::span<ChatCommandBuilder const> GetCommands() const override
    {
        static ChatCommandTable commands = { { "woweditor itemmaker", HandleItemMaker, rbac::RBAC_PERM_COMMAND_ADDITEM, Console::No } };
        return commands;
    }
};
}

bool Available()
{
    return ItemCatalog::Ready() && sConfigMgr->GetBoolDefault("WoWEditor.Enable", false, true)
        && sConfigMgr->GetBoolDefault("WoWEditor.ItemMaker.Enable", false, true);
}

bool Publishing(uint32 account, std::string_view key)
{
    return Pending && Pending->Account == account && Pending->Key == key;
}

CatalogReply Submit(uint32 account, std::string_view key, ArmorDraft draft, PublishCompletion completion)
{
    if (Adopting || (Pending && !Publishing(account, key)))
        return { false, "BUSY" };
    std::string error;
    auto rows = CompileArmor(draft, error);
    if (!rows)
        return { false, std::move(error) };

    draft.ItemLevel = rows->Sparse.ItemLevel;
    std::string canonical = Canonical(draft);
    if (Pending)
        return { false, Pending->Canonical == canonical ? "PENDING" : "REQUEST_CONFLICT" };

    Pending = std::make_unique<Publication>(Publication{ account, std::string(key), std::move(draft), std::move(*rows),
        std::move(canonical), 0, std::move(completion) });
    ReadReceipt(false);
    return { false, "PENDING" };
}

void Update()
{
    Transactions.ProcessReadyCallbacks();
    Queries.ProcessReadyCallbacks();
    UpdateDrafts();
}
}

void AddSC_wow_editor_item_maker()
{
    new WoWEditor::ItemMaker::WoWEditorItemMakerCommands();
}
