#include "WoWEditorPersistence.h"
#include "WoWEditorProtocol.h"
#include "AsyncCallbackProcessor.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "Log.h"
#include "Map.h"
#include "MapManager.h"
#include "ObjectMgr.h"
#include "StringFormat.h"
#include <iterator>
#include <limits>
#include <memory>
#include <unordered_set>
#include <utility>

namespace WoWEditor::Persistence
{
namespace
{
AsyncCallbackProcessor<TransactionCallback> Transactions;
AsyncCallbackProcessor<QueryCallback> Queries;
std::unordered_set<uint64> PendingDeletions;

QueryCallback ReadWorldSpawn(uint64 spawnId)
{
    WorldDatabasePreparedStatement* statement = WorldDatabase.GetPreparedStatement(WORLD_SEL_CREATURE_SPAWN_BY_GUID);
    statement->setUInt64(0, spawnId);
    return WorldDatabase.AsyncQuery(statement);
}

QueryCallback ReadWorldSpawnWithStats(uint64 spawnId, bool readCorpseDecay, bool readMelee)
{
    // Read both rows in one snapshot. CAST preserves the stored FLOAT precision in text protocol results.
    std::string const query = Trinity::StringFormat(
        "SELECT c.guid, c.id, c.map, c.modelid, CAST(c.position_x AS DOUBLE) AS position_x, CAST(c.position_y AS DOUBLE) AS position_y, "
        "CAST(c.position_z AS DOUBLE) AS position_z, CAST(c.orientation AS DOUBLE) AS orientation, c.StringId, c.spawntimesecs, "
        "o.guid AS overrideGuid, o.`level`, o.maxHealth, o.maxMana, o.armor, {} AS overrideCorpseDecay, {} "
        "FROM (SELECT CAST({} AS UNSIGNED) AS guid) requested LEFT JOIN creature c ON c.guid = requested.guid "
        "LEFT JOIN woweditor_creature_stat_override o ON o.guid = requested.guid", readCorpseDecay ? "o.corpseDecaySeconds" : "NULL",
        readMelee ? "o.meleeDamageMinX100, o.meleeDamageMaxX100, o.meleeAttackTimeMs"
            : "NULL AS meleeDamageMinX100, NULL AS meleeDamageMaxX100, NULL AS meleeAttackTimeMs", spawnId);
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
        && matches(fields[17], overrides.MeleeDamageMaxHundredths) && matches(fields[18], overrides.MeleeAttackTimeMs);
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

void ConfirmSavedSpawn(Field const* fields, CreatureData const& data, bool readStats, Callback const& callback)
{
    uint64 const spawnId = data.spawnId;
    if (fields && fields[0].IsNull() && (!readStats || fields[10].IsNull()))
    {
        callback({ Status::DatabaseError, spawnId });
        return;
    }
    if (!fields || !MatchesSavedSpawn(fields, data) || (readStats && !MatchesSavedStats(fields, data)))
    {
        TC_LOG_ERROR("scripts.woweditor", "Could not confirm saved spawn {} in the world database", spawnId);
        callback({ Status::SaveUnconfirmed, spawnId });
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
    transaction->PAppend("INSERT INTO woweditor_creature_stat_override (guid, `level`, maxHealth, maxMana, armor{}{}) "
        "VALUES ({}, {}, {}, {}, {}{}{})", corpseColumn, meleeColumns, data.spawnId, sqlValue(overrides.Level),
        sqlValue(overrides.Health), sqlValue(overrides.Mana), sqlValue(overrides.Armor), corpseValue, meleeValues);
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
    return rows;
}

QueryCallback ReadDeleteState(uint64 spawnId, std::string_view eligibility)
{
    std::string const query = Trinity::StringFormat(
        "SELECT c.guid IS NOT NULL, {}, a.guid IS NULL AND m.SpawnId IS NULL AND s.SpawnId IS NULL AND v.guid IS NULL{} "
        "FROM (SELECT CAST({} AS UNSIGNED) AS guid) requested LEFT JOIN creature c ON c.guid = requested.guid {} LIMIT 1",
        eligibility, CanSaveStats() ? " AND o.guid IS NULL" : "", spawnId, SpawnOwnedRows("requested.guid"));
    return WorldDatabase.AsyncQuery(query.c_str());
}

void SubmitDelete(uint64 spawnId, uint32 mapId, std::string eligibility, Callback callback)
{
    WorldDatabaseTransaction transaction = WorldDatabase.BeginTransaction();
    transaction->RequireAtomicExecution();
    transaction->PAppend("DELETE c, a, m, s, v{} FROM creature c {} WHERE c.guid = {} AND ({}) = 'OK'",
        CanSaveStats() ? ", o" : "", SpawnOwnedRows("c.guid"), spawnId, eligibility);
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
    std::optional<uint32> respawnSeconds, std::optional<uint32> corpseDecaySeconds, Callback callback)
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
    bool const readStats = CanSaveStats();
    bool const readCorpseDecay = CanSaveCorpseDecay();
    bool const readMelee = CanSaveCombat();
    if (overrides.HasAny() && !readStats)
    {
        callback({ Status::Invalid, 0, "STATS_UNAVAILABLE" });
        return;
    }
    if (corpseDecaySeconds && !readCorpseDecay)
    {
        callback({ Status::Invalid, 0, "CORPSE_UNAVAILABLE" });
        return;
    }
    if (overrides.HasMeleeOverrides() && !readMelee)
    {
        callback({ Status::Invalid, 0, "COMBAT_UNAVAILABLE" });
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
    if (readStats)
        AppendSpawnStats(transaction, data);

    // Confirm the committed row with another connection before publishing it. A
    // lost COMMIT response is ambiguous, so a transaction result alone is insufficient.
    Transactions.AddCallback(WorldDatabase.AsyncCommitTransaction(transaction)).AfterComplete(
        [data = std::move(data), readStats, readCorpseDecay, readMelee, callback = std::move(callback)](bool)
        {
            if (readStats)
            {
                Queries.AddCallback(ReadWorldSpawnWithStats(data.spawnId, readCorpseDecay, readMelee).WithCallback(
                    [data, callback](QueryResult result) { ConfirmSavedSpawn(result ? result->Fetch() : nullptr, data, true, callback); }));
                return;
            }
            Queries.AddCallback(ReadWorldSpawn(data.spawnId).WithPreparedCallback(
                [data, callback](PreparedQueryResult result) { ConfirmSavedSpawn(result ? result->Fetch() : nullptr, data, false, callback); }));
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
}
}
