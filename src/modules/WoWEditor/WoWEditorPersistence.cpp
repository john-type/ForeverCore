#include "WoWEditorPersistence.h"
#include "WoWEditorProtocol.h"
#include "AsyncCallbackProcessor.h"
#include "Creature.h"
#include "CreatureSpawnName.h"
#include "DB2Stores.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Map.h"
#include "MapManager.h"
#include "ObjectMgr.h"
#include "StringFormat.h"
#include "Util.h"
#include "World.h"
#include "WorldSession.h"
#include <deque>
#include <iterator>
#include <limits>
#include <memory>
#include <span>
#include <unordered_set>
#include <utility>

namespace WoWEditor::Persistence
{
namespace
{
AsyncCallbackProcessor<TransactionCallback> Transactions;
AsyncCallbackProcessor<QueryCallback> Queries;
std::unordered_set<uint64> PendingDeletions;

struct SpawnReadback
{
    bool Stats;
    bool CorpseDecay;
    bool Melee;
    bool Name;
    bool StatRanges;
};

struct DeferredSpawn
{
    CreatureData Data;
    Callback Complete;
};

std::deque<DeferredSpawn> DeferredSpawns;

QueryCallback ReadWorldSpawn(uint64 spawnId)
{
    WorldDatabasePreparedStatement* statement = WorldDatabase.GetPreparedStatement(WORLD_SEL_CREATURE_SPAWN_BY_GUID);
    statement->setUInt64(0, spawnId);
    return WorldDatabase.AsyncQuery(statement);
}

QueryCallback ReadWorldSpawnWithExtras(uint64 spawnId, SpawnReadback read)
{
    // Read the full save in one snapshot. CAST preserves the stored FLOAT precision in text protocol results.
    std::string const query = Trinity::StringFormat(
        "SELECT c.guid, c.id, c.map, c.modelid, CAST(c.position_x AS DOUBLE) AS position_x, CAST(c.position_y AS DOUBLE) AS position_y, "
        "CAST(c.position_z AS DOUBLE) AS position_z, CAST(c.orientation AS DOUBLE) AS orientation, c.StringId, c.spawntimesecs, "
        "{}, {} AS overrideCorpseDecay, {}, {}, {} "
        "FROM (SELECT CAST({} AS UNSIGNED) AS guid) requested LEFT JOIN creature c ON c.guid = requested.guid{}{}",
        read.Stats ? "o.guid AS overrideGuid, o.`level`, o.maxHealth, o.maxMana, o.armor"
            : "NULL AS overrideGuid, NULL AS overrideLevel, NULL AS maxHealth, NULL AS maxMana, NULL AS armor",
        read.CorpseDecay ? "o.corpseDecaySeconds" : "NULL",
        read.Melee ? "o.meleeDamageMinX100, o.meleeDamageMaxX100, o.meleeAttackTimeMs"
            : "NULL AS meleeDamageMinX100, NULL AS meleeDamageMaxX100, NULL AS meleeAttackTimeMs",
        read.Name ? "n.guid AS nameGuid, n.recordId, n.uniqueId, n.entry AS nameEntry, n.name AS nameText"
            : "NULL AS nameGuid, NULL AS recordId, NULL AS uniqueId, NULL AS nameEntry, NULL AS nameText",
        read.StatRanges ? "o.levelMin, o.levelMax, o.healthAtMinLevel, o.healthAtMaxLevel, o.manaAtMinLevel, o.manaAtMaxLevel, o.armorAtMinLevel, o.armorAtMaxLevel"
            : "NULL AS levelMin, NULL AS levelMax, NULL AS healthAtMinLevel, NULL AS healthAtMaxLevel, "
              "NULL AS manaAtMinLevel, NULL AS manaAtMaxLevel, NULL AS armorAtMinLevel, NULL AS armorAtMaxLevel", spawnId,
        read.Stats ? " LEFT JOIN woweditor_creature_stat_override o ON o.guid = requested.guid" : "",
        read.Name ? " LEFT JOIN woweditor_spawn_name n ON n.guid = requested.guid" : "");
    return WorldDatabase.AsyncQuery(query.c_str());
}

bool MatchesSavedSpawn(Field const* fields, CreatureData const& expected)
{
    Position const& position = expected.spawnPoint;
    return fields[0].GetUInt64() == expected.spawnId
        && fields[1].GetUInt32() == expected.id
        && fields[2].GetUInt16() == expected.mapId
        && fields[3].GetUInt32() == (expected.display ? expected.display->CreatureDisplayID : 0)
        && float(fields[4].GetDouble()) == position.GetPositionX()
        && float(fields[5].GetDouble()) == position.GetPositionY()
        && float(fields[6].GetDouble()) == position.GetPositionZ()
        && float(fields[7].GetDouble()) == position.GetOrientation()
        && (fields[8].IsNull() ? expected.StringId.empty() : fields[8].GetStringView() == expected.StringId)
        && !fields[9].IsNull() && fields[9].GetUInt32() == uint32(expected.spawntimesecs);
}

bool MatchesSavedStats(Field const* fields, CreatureData const& expected)
{
    Stats::Overrides const& overrides = expected.StatOverrides;
    if (!overrides.HasAny() && !expected.CorpseDecaySeconds)
        return fields[10].IsNull();

    auto matches = [](Field const& field, std::optional<uint32> value)
    {
        return value ? !field.IsNull() && field.GetUInt32() == *value : field.IsNull();
    };
    return fields[10].GetUInt64() == expected.spawnId && matches(fields[11], overrides.Level)
        && matches(fields[12], overrides.Health) && matches(fields[13], overrides.Mana) && matches(fields[14], overrides.Armor)
        && matches(fields[15], expected.CorpseDecaySeconds) && matches(fields[16], overrides.MeleeDamageMinHundredths)
        && matches(fields[17], overrides.MeleeDamageMaxHundredths) && matches(fields[18], overrides.MeleeAttackTimeMs)
        && matches(fields[24], overrides.LevelMin) && matches(fields[25], overrides.LevelMax)
        && matches(fields[26], overrides.HealthEndpoints.AtMinLevel) && matches(fields[27], overrides.HealthEndpoints.AtMaxLevel)
        && matches(fields[28], overrides.ManaEndpoints.AtMinLevel) && matches(fields[29], overrides.ManaEndpoints.AtMaxLevel)
        && matches(fields[30], overrides.ArmorEndpoints.AtMinLevel) && matches(fields[31], overrides.ArmorEndpoints.AtMaxLevel);
}

bool MatchesSavedName(Field const* fields, CreatureData const& expected, std::optional<PreparedName> const& name)
{
    if (!name)
        return fields[19].IsNull();

    return fields[19].GetUInt64() == expected.spawnId && fields[20].GetInt32() == expected.NameRecordId
        && fields[21].GetUInt32() == name->UniqueId && fields[22].GetUInt32() == expected.id
        && fields[23].GetStringView() == name->Text;
}

Status RegisterSavedSpawn(CreatureData data)
{
    uint64 const spawnId = data.spawnId;
    uint32 const mapId = data.mapId;
    if (!sObjectMgr->AddCreatureData(std::move(data)))
        return Status::SavedWithoutLiveSpawn;

    CreatureData const* stored = sObjectMgr->GetCreatureData(spawnId);
    sObjectMgr->AddCreatureToGrid(stored);

    Map* map = sMapMgr->FindMap(mapId, 0);
    if (!map || !map->IsGridLoaded(stored->spawnPoint))
        return Status::SavedWithoutLiveSpawn;

    return Creature::CreateCreatureFromDB(spawnId, map) ? Status::Success : Status::SavedWithoutLiveSpawn;
}

void ConfirmSavedSpawn(Field const* fields, CreatureData const& data, SpawnReadback read, std::optional<PreparedName> const& name, Callback const& callback)
{
    uint64 const spawnId = data.spawnId;
    if (fields && fields[0].IsNull() && (!read.Stats || fields[10].IsNull()) && (!read.Name || fields[19].IsNull()))
    {
        callback({ Status::DatabaseError, spawnId });
        return;
    }
    if (!fields || !MatchesSavedSpawn(fields, data) || (read.Stats && !MatchesSavedStats(fields, data))
        || (read.Name && !MatchesSavedName(fields, data, name)))
    {
        TC_LOG_ERROR("scripts.woweditor", "Could not confirm saved spawn {} in the world database", spawnId);
        callback({ Status::SaveUnconfirmed, spawnId });
        return;
    }

    if (name)
    {
        if (!sObjectMgr->RegisterCreatureSpawnName(data.NameRecordId, name->UniqueId, name->Text))
        {
            TC_LOG_ERROR("scripts.woweditor", "Could not register verified name record {} for saved creature spawn {}", data.NameRecordId, spawnId);
            callback({ Status::SavedWithoutLiveSpawn, spawnId });
            return;
        }

        sDB2Manager.NotifyCreatureSpawnNameHotfix(data.NameRecordId);
        TC_LOG_DEBUG("scripts.woweditor", "Confirmed named spawn {} for creature entry {} and record {}", spawnId, data.id, data.NameRecordId);
        // Queue the public name before making the creature available to grid loads.
        DeferredSpawns.push_back({ data, callback });
        return;
    }

    callback({ RegisterSavedSpawn(data), spawnId });
}

void AppendSpawnStats(WorldDatabaseTransaction const& transaction, CreatureData const& data)
{
    transaction->RequireAtomicExecution();
    Stats::Overrides const& overrides = data.StatOverrides;
    if (!overrides.HasAny() && !data.CorpseDecaySeconds)
    {
        // Prevent any orphan left by manual database edits from applying to a reused GUID.
        transaction->PAppend("DELETE FROM woweditor_creature_stat_override WHERE guid = {}", data.spawnId);
        return;
    }

    auto sqlValue = [](std::optional<uint32> value) { return value ? std::to_string(*value) : "NULL"; };
    std::string_view const corpseColumn = data.CorpseDecaySeconds ? ", corpseDecaySeconds" : "";
    std::string const corpseValue = data.CorpseDecaySeconds ? ", " + sqlValue(data.CorpseDecaySeconds) : "";
    std::string_view const meleeColumns = overrides.HasMeleeOverrides() ? ", meleeDamageMinX100, meleeDamageMaxX100, meleeAttackTimeMs" : "";
    std::string const meleeValues = overrides.HasMeleeOverrides() ? Trinity::StringFormat(", {}, {}, {}",
        sqlValue(overrides.MeleeDamageMinHundredths), sqlValue(overrides.MeleeDamageMaxHundredths), sqlValue(overrides.MeleeAttackTimeMs)) : "";
    std::string_view const rangeColumns = overrides.HasRangeOverrides() ?
        ", levelMin, levelMax, healthAtMinLevel, healthAtMaxLevel, manaAtMinLevel, manaAtMaxLevel, armorAtMinLevel, armorAtMaxLevel" : "";
    std::string const rangeValues = overrides.HasRangeOverrides() ? Trinity::StringFormat(", {}, {}, {}, {}, {}, {}, {}, {}",
        sqlValue(overrides.LevelMin), sqlValue(overrides.LevelMax),
        sqlValue(overrides.HealthEndpoints.AtMinLevel), sqlValue(overrides.HealthEndpoints.AtMaxLevel),
        sqlValue(overrides.ManaEndpoints.AtMinLevel), sqlValue(overrides.ManaEndpoints.AtMaxLevel),
        sqlValue(overrides.ArmorEndpoints.AtMinLevel), sqlValue(overrides.ArmorEndpoints.AtMaxLevel)) : "";
    transaction->PAppend("INSERT INTO woweditor_creature_stat_override (guid, `level`, maxHealth, maxMana, armor{}{}{}) "
        "VALUES ({}, {}, {}, {}, {}{}{}{})", corpseColumn, meleeColumns, rangeColumns, data.spawnId, sqlValue(overrides.Level),
        sqlValue(overrides.Health), sqlValue(overrides.Mana), sqlValue(overrides.Armor), corpseValue, meleeValues, rangeValues);
}

void AppendSpawnName(WorldDatabaseTransaction const& transaction, CreatureData const& data, std::optional<PreparedName> const& name)
{
    transaction->RequireAtomicExecution();
    // The parent INSERT already reserved this GUID. An old unbound row cannot name the new creature.
    transaction->PAppend("UPDATE woweditor_spawn_name SET guid = NULL, entry = NULL, name = NULL WHERE guid = {}", data.spawnId);
    if (!name)
        return;

    std::string const hex = ByteArrayToHexStr(std::span(reinterpret_cast<uint8 const*>(name->Text.data()), name->Text.size()));
    transaction->PAppend("INSERT INTO woweditor_spawn_name (recordId, uniqueId, guid, entry, name) VALUES ({}, {}, {}, {}, X'{}')",
        data.NameRecordId, name->UniqueId, data.spawnId, data.id, hex);
}

Creature const* GetSingleLiveCreature(Map const& map, uint64 spawnId)
{
    auto [first, last] = map.GetCreatureBySpawnIdStore().equal_range(spawnId);
    if (first == last || std::next(first) != last)
        return nullptr;

    return first->second;
}

void FinishDelete(uint64 spawnId, Status status, Callback const& callback, std::string_view rejection = {})
{
    PendingDeletions.erase(spawnId);
    callback({ status, spawnId, std::string(rejection) });
}

void RemoveDeletedSpawn(uint64 spawnId, uint32 mapId, bool worldCleanupComplete, Callback callback)
{
    CharacterDatabaseTransaction transaction = CharacterDatabase.BeginTransaction();
    Creature::RemoveSpawnFromWorld(mapId, spawnId, transaction, true);
    // A map can unload while the world DB request runs. Clear the outdoor instance's
    // respawn row even if it was absent from the map's in-memory respawn state.
    if (!transaction->GetSize())
    {
        CharacterDatabasePreparedStatement* statement = CharacterDatabase.GetPreparedStatement(CHAR_DEL_RESPAWN);
        statement->setUInt16(0, SPAWN_TYPE_CREATURE);
        statement->setUInt64(1, spawnId);
        statement->setUInt16(2, uint16(mapId));
        statement->setUInt32(3, 0);
        transaction->Append(statement);
    }

    Transactions.AddCallback(CharacterDatabase.AsyncCommitTransaction(transaction)).AfterComplete(
        [spawnId, mapId, worldCleanupComplete, callback = std::move(callback)](bool)
        {
            std::string const query = Trinity::StringFormat(
                "SELECT COUNT(*) FROM respawn WHERE type = {} AND spawnId = {} AND mapId = {} AND instanceId = 0",
                uint16(SPAWN_TYPE_CREATURE), spawnId, mapId);
            Queries.AddCallback(CharacterDatabase.AsyncQuery(query.c_str()).WithCallback(
                [spawnId, worldCleanupComplete, callback](QueryResult result)
                {
                    FinishDelete(spawnId, worldCleanupComplete && result && result->Fetch()[0].GetUInt64() == 0
                        ? Status::Success : Status::DeletedWithCleanupError, callback);
                }));
        });
}

std::string SpawnCoordinateChanged(std::string_view column, float coordinate)
{
    // Core startup reads FLOATs through the text protocol, which can round the
    // stored value. Match that representation as well as the original FLOAT.
    return Trinity::StringFormat("(ABS({0} - {1:.17g}) > 0.0001 "
        "AND ABS(CAST(CAST({0} AS CHAR) AS FLOAT) - {1:.17g}) > 0.0001)", column, double(coordinate));
}

std::string DeleteEligibility(CreatureData const& data)
{
    Position const& position = data.spawnPoint;
    // Creature::LoadFromDB resolves imported Classic spawn heights, and Position
    // normalizes facing. The SQL check also accepts those original representations.
    // Use the same check before and during the DELETE, with values from CreatureData.
    return Trinity::StringFormat(
        "CASE WHEN c.guid IS NULL OR c.map <> {0} OR c.id <> {1} "
        "OR TRIM(c.spawnDifficulties) <> '{6}' "
        "OR {2} OR {3} OR (c.position_z > -14999 AND {4}) "
        "OR ABS(MOD(ABS(c.orientation - {5:.17g}) + PI(), 2 * PI()) - PI()) > 0.0001 THEN 'STALE_DELETE' "
        "WHEN c.phaseUseFlags <> 0 OR COALESCE(c.phaseid, 0) <> 0 OR COALESCE(c.phasegroup, 0) <> 0 "
        "OR c.terrainSwapMap <> -1 THEN 'DELETE_PHASED' "
        "WHEN EXISTS (SELECT 1 FROM creature_formations f WHERE f.leaderGUID = c.guid OR f.memberGUID = c.guid) THEN 'DELETE_FORMATION' "
        "WHEN EXISTS (SELECT 1 FROM spawn_group g WHERE g.spawnType = 0 AND g.spawnId = c.guid) THEN 'DELETE_GROUP' "
        "WHEN EXISTS (SELECT 1 FROM spawn_tracking t WHERE t.SpawnType = 0 AND t.SpawnId = c.guid) THEN 'DELETE_TRACKED' "
        "WHEN EXISTS (SELECT 1 FROM pool_members p WHERE p.type = 0 AND p.spawnId = c.guid) THEN 'DELETE_POOL' "
        "WHEN EXISTS (SELECT 1 FROM game_event_creature e WHERE e.guid = c.guid) "
        "OR EXISTS (SELECT 1 FROM game_event_model_equip e WHERE e.guid = c.guid) THEN 'DELETE_EVENT' "
        // SmartAI can attach to a spawn or reference it by GUID in targets, events and actions.
        "WHEN EXISTS (SELECT 1 FROM smart_scripts s WHERE s.source_type = 0 AND s.entryorguid = -CAST(c.guid AS DECIMAL(20))) "
        "OR EXISTS (SELECT 1 FROM smart_scripts s WHERE (s.target_type = 10 AND s.target_param1 = c.guid) "
        "OR (s.source_type = 0 AND s.event_type = 75 AND s.event_param1 = c.guid) "
        "OR (s.action_type = 86 AND s.action_param3 = 10 AND s.action_param4 = c.guid) "
        "OR (s.action_type = 133 AND s.action_param1 = 0 AND s.action_param2 = c.guid)) THEN 'DELETE_SPAWN_AI' "
        // Both modern and legacy OBJECT_ENTRY_GUID conditions can name a creature spawn.
        "WHEN EXISTS (SELECT 1 FROM conditions k WHERE k.ConditionValue3 = c.guid "
        "AND ((k.ConditionTypeOrReference = 51 AND k.ConditionValue1 = 5) "
        "OR (k.ConditionTypeOrReference = 31 AND k.ConditionValue1 = 3))) THEN 'DELETE_CONDITION' "
        "WHEN EXISTS (SELECT 1 FROM linked_respawn l WHERE (l.guid = c.guid AND l.linkType IN (0, 1)) "
        "OR (l.linkedGuid = c.guid AND l.linkType IN (0, 3))) THEN 'DELETE_LINKED_RESPAWN' "
        "ELSE 'OK' END",
        data.mapId, data.id, SpawnCoordinateChanged("c.position_x", position.GetPositionX()),
        SpawnCoordinateChanged("c.position_y", position.GetPositionY()), SpawnCoordinateChanged("c.position_z", position.GetPositionZ()),
        double(position.GetOrientation()), uint32(data.spawnDifficulties.front()));
}

// These overrides belong exclusively to a creature GUID. Their referenced templates
// and waypoint paths can be shared and are deliberately outside the DELETE targets.
std::string SpawnOwnedRows(std::string_view guid)
{
    std::string rows = Trinity::StringFormat(
        " LEFT JOIN creature_addon a ON a.guid = {0}"
        " LEFT JOIN creature_movement_override m ON m.SpawnId = {0}"
        " LEFT JOIN creature_static_flags_override s ON s.SpawnId = {0}"
        " LEFT JOIN creature_classic_level_spawn v ON v.guid = {0}", guid);
    if (CanSaveStats())
        rows += Trinity::StringFormat(" LEFT JOIN woweditor_creature_stat_override o ON o.guid = {}", guid);
    if (CanSaveName())
        rows += Trinity::StringFormat(" LEFT JOIN woweditor_spawn_name n ON n.guid = {}", guid);
    return rows;
}

QueryCallback ReadDeleteState(uint64 spawnId, std::string_view eligibility)
{
    std::string const query = Trinity::StringFormat(
        "SELECT c.guid IS NOT NULL, {}, a.guid IS NULL AND m.SpawnId IS NULL AND s.SpawnId IS NULL AND v.guid IS NULL{}{} "
        "FROM (SELECT CAST({} AS UNSIGNED) AS guid) requested LEFT JOIN creature c ON c.guid = requested.guid {} LIMIT 1",
        eligibility, CanSaveStats() ? " AND o.guid IS NULL" : "", CanSaveName() ? " AND n.guid IS NULL" : "",
        spawnId, SpawnOwnedRows("requested.guid"));
    return WorldDatabase.AsyncQuery(query.c_str());
}

void SubmitDelete(uint64 spawnId, uint32 mapId, std::string eligibility, Callback callback)
{
    WorldDatabaseTransaction transaction = WorldDatabase.BeginTransaction();
    transaction->RequireAtomicExecution();
    transaction->PAppend("DELETE c, a, m, s, v{} FROM creature c {} WHERE c.guid = {} AND ({}) = 'OK'",
        CanSaveStats() ? ", o" : "", SpawnOwnedRows("c.guid"), spawnId, eligibility);
    if (CanSaveName())
        transaction->PAppend("UPDATE woweditor_spawn_name n LEFT JOIN creature c ON c.guid = n.guid "
            "SET n.guid = NULL, n.entry = NULL, n.name = NULL WHERE n.guid = {} AND c.guid IS NULL", spawnId);
    Transactions.AddCallback(WorldDatabase.AsyncCommitTransaction(transaction)).AfterComplete(
        [spawnId, mapId, eligibility = std::move(eligibility), callback = std::move(callback)](bool)
        {
            Queries.AddCallback(ReadDeleteState(spawnId, eligibility).WithCallback(
                [spawnId, mapId, callback](QueryResult result)
                {
                    if (!result)
                    {
                        FinishDelete(spawnId, Status::DeleteUnconfirmed, callback);
                        return;
                    }
                    Field const* fields = result->Fetch();
                    if (fields[0].GetUInt64() != 0)
                    {
                        std::string_view const rejection = fields[1].GetStringView();
                        if (rejection == "OK")
                            FinishDelete(spawnId, Status::DatabaseError, callback);
                        else
                            FinishDelete(spawnId, Status::Invalid, callback, rejection);
                        return;
                    }

                    RemoveDeletedSpawn(spawnId, mapId, fields[2].GetUInt64() != 0, callback);
                }));
        });
}
}

bool IsSupportedMap(Map const& map)
{
    return map.IsWorldMap() && !map.Instanceable() && map.GetInstanceId() == 0
        && map.GetId() <= std::numeric_limits<uint16>::max();
}

bool CanSaveStats()
{
    return sObjectMgr->HasCreatureSpawnStatOverridesTable();
}

bool CanSaveStatRanges()
{
    return sObjectMgr->HasCreatureSpawnStatRangeColumns();
}

bool CanSaveName()
{
    return sObjectMgr->HasCreatureSpawnNameTable();
}

std::optional<PreparedName> PrepareName(std::string_view text, WorldSession& owner)
{
    if (!CanSaveName() || !CreatureSpawnName::IsValid(text))
        return std::nullopt;

    auto const id = sObjectMgr->AllocateCreatureSpawnName();
    if (!id)
        return std::nullopt;

    uint32 localeMask = 0;
    for (uint32 index = 0; index < TOTAL_LOCALES; ++index)
    {
        auto const locale = LocaleConstant(index);
        if (IsValidLocale(locale) && sWorld->GetAvailableDbcLocale(locale) == locale)
            localeMask |= 1u << index;
    }

    auto const [recordId, uniqueId] = *id;
    if (!sDB2Manager.RegisterCreatureSpawnNameHotfix(recordId, uniqueId, text, localeMask, owner.GetAccountId()))
        return std::nullopt;

    sDB2Manager.NotifyCreaturePreviewNameHotfix(recordId, owner);
    return PreparedName{ recordId, uniqueId, std::string(text) };
}

bool CanSaveCorpseDecay()
{
    return sObjectMgr->HasCreatureSpawnCorpseDecayColumn();
}

bool CanSaveCombat()
{
    return sObjectMgr->HasCreatureSpawnMeleeOverrideColumns();
}

std::string_view GetDeleteRejection(Creature const& creature)
{
    Map const* map = creature.FindMap();
    CreatureData const* data = creature.GetCreatureData();
    if (!data || !data->dbData || !data->spawnId || creature.IsSummon() || creature.IsPet() || creature.IsTotem())
        return "SELECT_PERSISTENT_CREATURE";
    if (creature.GetTransport())
        return "DELETE_TRANSPORT";
    if (!map || !IsSupportedMap(*map) || !creature.IsInWorld() || data->mapId != map->GetId()
        || data->spawnDifficulties.size() != 1 || data->spawnDifficulties.front() != map->GetDifficultyID())
        return "DELETE_MAP";
    if (data->spawnId != creature.GetSpawnId() || data->id != creature.GetEntry() || !data->spawnPoint.IsPositionValid())
        return "STALE_DELETE";
    if (creature.IsInCombat())
        return "DELETE_COMBAT";
    if (creature.IsPrivateObject())
        return "DELETE_PRIVATE";
    if (creature.IsVehicle())
        return "DELETE_VEHICLE";
    if (creature.IsTrigger())
        return "DELETE_TRIGGER";
    if (creature.IsDungeonBoss())
        return "DELETE_ENCOUNTER";
    if (data->phaseUseFlags || data->phaseId || data->phaseGroup || data->terrainSwapMap != -1)
        return "DELETE_PHASED";
    if (data->spawnGroupData != sObjectMgr->GetDefaultSpawnGroup())
        return "DELETE_GROUP";
    if (data->spawnTrackingData)
        return "DELETE_TRACKED";
    if (data->poolId)
        return "DELETE_POOL";
    if (GetSingleLiveCreature(*map, data->spawnId) != &creature)
        return "DELETE_MULTIPLE";
    return {};
}

void Save(uint32 entry, uint32 display, Map& map, Position const& position, Stats::Overrides const& overrides,
    std::optional<uint32> respawnSeconds, std::optional<uint32> corpseDecaySeconds, std::optional<PreparedName> const& name, Callback callback)
{
    if (std::string_view error = Stats::Validate(overrides); !error.empty())
    {
        callback({ Status::Invalid, 0, std::string(error) });
        return;
    }
    if (respawnSeconds && !IsValidRespawnSeconds(*respawnSeconds))
    {
        callback({ Status::Invalid, 0, "INVALID_RESPAWN_TIME" });
        return;
    }
    if (corpseDecaySeconds && !CreatureSpawnStatOverrides::IsValidCorpseDecaySeconds(*corpseDecaySeconds))
    {
        callback({ Status::Invalid, 0, "INVALID_CORPSE_DECAY" });
        return;
    }
    if (name && (name->RecordId < CreatureSpawnName::FirstRecordId || name->RecordId > CreatureSpawnName::LastRecordId
        || !name->UniqueId || !CreatureSpawnName::IsValid(name->Text)))
    {
        callback({ Status::Invalid, 0, "INVALID_NAME" });
        return;
    }
    SpawnReadback const read{ CanSaveStats(), CanSaveCorpseDecay(), CanSaveCombat(), CanSaveName(), CanSaveStatRanges() };
    if (overrides.HasAny() && !read.Stats)
    {
        callback({ Status::Invalid, 0, "STATS_UNAVAILABLE" });
        return;
    }
    if (overrides.HasRangeOverrides() && !read.StatRanges)
    {
        callback({ Status::Invalid, 0, "STAT_RANGES_UNAVAILABLE" });
        return;
    }
    if (corpseDecaySeconds && !read.CorpseDecay)
    {
        callback({ Status::Invalid, 0, "CORPSE_UNAVAILABLE" });
        return;
    }
    if (overrides.HasMeleeOverrides() && !read.Melee)
    {
        callback({ Status::Invalid, 0, "COMBAT_UNAVAILABLE" });
        return;
    }
    if (name && !read.Name)
    {
        callback({ Status::Invalid, 0, "NAME_UNAVAILABLE" });
        return;
    }

    CreatureTemplate const* creatureTemplate = sObjectMgr->GetCreatureTemplate(entry);
    if (!IsSupportedMap(map) || !position.IsPositionValid() || !map.IsGridLoaded(position)
        || !creatureTemplate || creatureTemplate->VehicleId
        || (display && (!creatureTemplate->GetModelWithDisplayId(display) || !sObjectMgr->GetCreatureModelInfo(display))))
    {
        callback({ Status::Invalid, 0 });
        return;
    }

    std::unique_ptr<Creature> creature(Creature::CreateCreature(entry, &map, position));
    if (!creature)
    {
        callback({ Status::Invalid, 0 });
        return;
    }
    if (respawnSeconds)
        creature->SetRespawnDelay(*respawnSeconds);

    CreatureData data;
    data.spawnId = sObjectMgr->GenerateCreatureSpawnId();
    WorldDatabaseTransaction transaction = WorldDatabase.BeginTransaction();
    bool const prepared = creature->GetEntry() == entry && creature->GetPosition() == position
        && creature->AppendNewSpawnToDB(data, display, transaction);
    creature->CleanupsBeforeDelete();
    if (!prepared)
    {
        callback({ Status::Invalid, 0 });
        return;
    }
    data.StatOverrides = overrides;
    data.CorpseDecaySeconds = corpseDecaySeconds;
    if (name)
        data.NameRecordId = name->RecordId;
    if (read.Stats)
        AppendSpawnStats(transaction, data);
    if (read.Name)
        AppendSpawnName(transaction, data, name);

    // Confirm the committed row with another connection before publishing it. A
    // lost COMMIT response is ambiguous, so a transaction result alone is insufficient.
    Transactions.AddCallback(WorldDatabase.AsyncCommitTransaction(transaction)).AfterComplete(
        [data = std::move(data), read, name, callback = std::move(callback)](bool)
        {
            if (read.Stats || read.Name)
            {
                Queries.AddCallback(ReadWorldSpawnWithExtras(data.spawnId, read).WithCallback(
                    [data, read, name, callback](QueryResult result)
                    {
                        ConfirmSavedSpawn(result ? result->Fetch() : nullptr, data, read, name, callback);
                    }));
                return;
            }
            Queries.AddCallback(ReadWorldSpawn(data.spawnId).WithPreparedCallback(
                [data, read, callback](PreparedQueryResult result)
                {
                    ConfirmSavedSpawn(result ? result->Fetch() : nullptr, data, read, std::nullopt, callback);
                }));
        });
}

void Delete(uint64 spawnId, Callback callback)
{
    CreatureData const* data = sObjectMgr->GetCreatureData(spawnId);
    Map const* map = data ? sMapMgr->FindMap(data->mapId, 0) : nullptr;
    Creature const* creature = map ? GetSingleLiveCreature(*map, spawnId) : nullptr;
    std::string_view const rejection = creature ? GetDeleteRejection(*creature) : "STALE_DELETE";
    if (!rejection.empty())
    {
        callback({ Status::Invalid, spawnId, std::string(rejection) });
        return;
    }

    if (!PendingDeletions.insert(spawnId).second)
    {
        callback({ Status::Busy, spawnId });
        return;
    }

    uint32 const mapId = data->mapId;
    std::string eligibility = DeleteEligibility(*data);
    Queries.AddCallback(ReadDeleteState(spawnId, eligibility).WithCallback(
        [spawnId, mapId, entry = data->id, position = data->spawnPoint, guid = creature->GetGUID(),
            eligibility = std::move(eligibility), callback = std::move(callback)](QueryResult result) mutable
        {
            if (!result)
            {
                FinishDelete(spawnId, Status::DatabaseError, callback);
                return;
            }

            std::string_view const databaseRejection = result->Fetch()[1].GetStringView();
            if (databaseRejection != "OK")
            {
                FinishDelete(spawnId, Status::Invalid, callback, databaseRejection);
                return;
            }

            Map const* currentMap = sMapMgr->FindMap(mapId, 0);
            Creature const* current = currentMap ? GetSingleLiveCreature(*currentMap, spawnId) : nullptr;
            if (!current || current->GetGUID() != guid || current->GetEntry() != entry || !current->GetCreatureData()
                || current->GetCreatureData()->spawnPoint != position)
            {
                FinishDelete(spawnId, Status::Invalid, callback, "STALE_DELETE");
                return;
            }
            if (std::string_view const currentRejection = GetDeleteRejection(*current); !currentRejection.empty())
            {
                FinishDelete(spawnId, Status::Invalid, callback, currentRejection);
                return;
            }

            SubmitDelete(spawnId, mapId, std::move(eligibility), std::move(callback));
        }));
}

void Update()
{
    Transactions.ProcessReadyCallbacks();
    Queries.ProcessReadyCallbacks();
    sDB2Manager.FlushCreatureSpawnNameHotfixNotifications();

    while (!DeferredSpawns.empty())
    {
        DeferredSpawn deferred = std::move(DeferredSpawns.front());
        DeferredSpawns.pop_front();
        uint64 const spawnId = deferred.Data.spawnId;
        uint32 const entry = deferred.Data.id;
        int32 const recordId = deferred.Data.NameRecordId;
        Status const result = RegisterSavedSpawn(std::move(deferred.Data));
        TC_LOG_DEBUG("scripts.woweditor", "World creation for named spawn {} entry {} record {} succeeded: {}",
            spawnId, entry, recordId, result == Status::Success);
        deferred.Complete({ result, spawnId });
    }
}
}
