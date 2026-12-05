#include "WoWEditorPersistence.h"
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

bool MatchesSavedSpawn(Field const* fields, CreatureData const& expected)
{
    Position const& position = expected.spawnPoint;
    return fields[0].GetUInt64() == expected.spawnId
        && fields[1].GetUInt32() == expected.id
        && fields[2].GetUInt16() == expected.mapId
        && fields[3].GetUInt32() == (expected.display ? expected.display->CreatureDisplayID : 0)
        && fields[4].GetFloat() == position.GetPositionX()
        && fields[5].GetFloat() == position.GetPositionY()
        && fields[6].GetFloat() == position.GetPositionZ()
        && fields[7].GetFloat() == position.GetOrientation()
        && (fields[8].IsNull() ? expected.StringId.empty() : fields[8].GetStringView() == expected.StringId);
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

Creature const* GetSingleLiveCreature(Map const& map, uint64 spawnId)
{
    auto [first, last] = map.GetCreatureBySpawnIdStore().equal_range(spawnId);
    if (first == last || std::next(first) != last)
        return nullptr;

    return first->second;
}

void FinishDelete(uint64 spawnId, Status status, Callback const& callback)
{
    PendingDeletions.erase(spawnId);
    callback({ status, spawnId });
}

void RemoveDeletedSpawn(uint64 spawnId, uint32 mapId, Callback callback)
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
        [spawnId, mapId, callback = std::move(callback)](bool)
        {
            std::string const query = Trinity::StringFormat(
                "SELECT COUNT(*) FROM respawn WHERE type = {} AND spawnId = {} AND mapId = {} AND instanceId = 0",
                uint16(SPAWN_TYPE_CREATURE), spawnId, mapId);
            Queries.AddCallback(CharacterDatabase.AsyncQuery(query.c_str()).WithCallback(
                [spawnId, callback](QueryResult result)
                {
                    FinishDelete(spawnId, result && result->Fetch()[0].GetUInt64() == 0
                        ? Status::Success : Status::DeletedWithCleanupError, callback);
                }));
        });
}

std::string DeletePredicate(CreatureData const& data)
{
    Position const& position = data.spawnPoint;
    // Compare the stored position and guard references again in the DELETE.
    // The numbers come from the checked CreatureData, never client strings.
    return Trinity::StringFormat(
        "c.guid = {0} AND c.map = {1} AND c.id = {2} "
        "AND ABS(c.position_x - {3:.17g}) <= 0.0001 AND ABS(c.position_y - {4:.17g}) <= 0.0001 "
        "AND ABS(c.position_z - {5:.17g}) <= 0.0001 AND ABS(c.orientation - {6:.17g}) <= 0.0001 "
        "AND COALESCE(c.ScriptName, '') = '' AND COALESCE(c.StringId, '') IN ('', '{7}') "
        "AND c.phaseUseFlags = 0 AND c.phaseid = 0 AND c.phasegroup = 0 AND c.terrainSwapMap = -1 "
        "AND NOT EXISTS (SELECT 1 FROM creature_formations f WHERE f.leaderGUID = c.guid OR f.memberGUID = c.guid) "
        "AND NOT EXISTS (SELECT 1 FROM creature_addon a WHERE a.guid = c.guid) "
        "AND NOT EXISTS (SELECT 1 FROM creature_movement_override m WHERE m.SpawnId = c.guid) "
        "AND NOT EXISTS (SELECT 1 FROM creature_static_flags_override f WHERE f.SpawnId = c.guid) "
        "AND NOT EXISTS (SELECT 1 FROM spawn_group g WHERE g.spawnType = 0 AND g.spawnId = c.guid) "
        "AND NOT EXISTS (SELECT 1 FROM spawn_tracking t WHERE t.SpawnType = 0 AND t.SpawnId = c.guid) "
        "AND NOT EXISTS (SELECT 1 FROM pool_members p WHERE p.type = 0 AND p.spawnId = c.guid) "
        "AND NOT EXISTS (SELECT 1 FROM game_event_creature e WHERE e.guid = c.guid) "
        "AND NOT EXISTS (SELECT 1 FROM game_event_model_equip e WHERE e.guid = c.guid) "
        "AND NOT EXISTS (SELECT 1 FROM smart_scripts s WHERE s.source_type = 0 AND s.entryorguid = -CAST(c.guid AS DECIMAL(20))) "
        "AND NOT EXISTS (SELECT 1 FROM linked_respawn l WHERE (l.guid = c.guid AND l.linkType IN (0, 1)) "
        "OR (l.linkedGuid = c.guid AND l.linkType IN (0, 3)))",
        data.spawnId, data.mapId, data.id, double(position.GetPositionX()), double(position.GetPositionY()),
        double(position.GetPositionZ()), double(position.GetOrientation()), Creature::FixedDisplaySpawnStringId);
}

void SubmitDelete(uint64 spawnId, uint32 mapId, std::string const& predicate, Callback callback)
{
    WorldDatabaseTransaction transaction = WorldDatabase.BeginTransaction();
    transaction->Append(Trinity::StringFormat("DELETE c FROM creature c WHERE {}", predicate).c_str());
    Transactions.AddCallback(WorldDatabase.AsyncCommitTransaction(transaction)).AfterComplete(
        [spawnId, mapId, callback = std::move(callback)](bool)
        {
            std::string const query = Trinity::StringFormat("SELECT COUNT(*) FROM creature WHERE guid = {}", spawnId);
            Queries.AddCallback(WorldDatabase.AsyncQuery(query.c_str()).WithCallback(
                [spawnId, mapId, callback](QueryResult result)
                {
                    if (!result)
                    {
                        FinishDelete(spawnId, Status::DeleteUnconfirmed, callback);
                        return;
                    }
                    if (result->Fetch()[0].GetUInt64() != 0)
                    {
                        FinishDelete(spawnId, Status::DatabaseError, callback);
                        return;
                    }

                    RemoveDeletedSpawn(spawnId, mapId, callback);
                }));
        });
}
}

bool IsSupportedMap(Map const& map)
{
    return map.IsWorldMap() && !map.Instanceable() && map.GetInstanceId() == 0
        && map.GetId() <= std::numeric_limits<uint16>::max();
}

bool CanDeleteSpawn(Creature const& creature)
{
    Map const* map = creature.FindMap();
    CreatureData const* data = creature.GetCreatureData();
    if (!map || !IsSupportedMap(*map) || !creature.IsInWorld() || !creature.IsAlive() || creature.IsInCombat() || !data
        || !data->spawnId || data->spawnId != creature.GetSpawnId() || data->id != creature.GetEntry()
        || data->mapId != map->GetId() || !data->dbData || creature.GetTransport() || creature.IsPrivateObject()
        || creature.IsSummon() || creature.IsPet() || creature.IsTotem() || creature.IsVehicle() || creature.IsTrigger()
        || creature.IsDungeonBoss() || creature.GetScriptId() || !creature.GetAIName().empty() || creature.GetZoneScript())
        return false;

    return data->spawnGroupData == sObjectMgr->GetDefaultSpawnGroup() && !data->spawnTrackingData && !data->poolId
        && !data->phaseUseFlags && !data->phaseId && !data->phaseGroup && data->terrainSwapMap == -1 && data->spawnPoint.IsPositionValid()
        && data->spawnDifficulties.size() == 1 && data->spawnDifficulties.front() == map->GetDifficultyID()
        && (data->StringId.empty() || data->StringId == Creature::FixedDisplaySpawnStringId)
        && GetSingleLiveCreature(*map, data->spawnId) == &creature;
}

void Save(uint32 entry, uint32 display, Map& map, Position const& position, Callback callback)
{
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

    // Confirm the committed row with another connection before publishing it. A
    // lost COMMIT response is ambiguous, so a transaction result alone is insufficient.
    Transactions.AddCallback(WorldDatabase.AsyncCommitTransaction(transaction)).AfterComplete(
        [data = std::move(data), callback = std::move(callback)](bool)
        {
            Queries.AddCallback(ReadWorldSpawn(data.spawnId).WithPreparedCallback(
                [data, callback](PreparedQueryResult result)
                {
                    uint64 const spawnId = data.spawnId;
                    if (result && result->Fetch()[0].IsNull())
                    {
                        callback({ Status::DatabaseError, spawnId });
                        return;
                    }
                    if (!result || !MatchesSavedSpawn(result->Fetch(), data))
                    {
                        TC_LOG_ERROR("scripts.woweditor", "Could not confirm saved spawn {} in the world database", spawnId);
                        callback({ Status::SaveUnconfirmed, spawnId });
                        return;
                    }

                    callback({ RegisterSavedSpawn(data), spawnId });
                }));
        });
}

void Delete(uint64 spawnId, Callback callback)
{
    CreatureData const* data = sObjectMgr->GetCreatureData(spawnId);
    Map const* map = data ? sMapMgr->FindMap(data->mapId, 0) : nullptr;
    Creature const* creature = map ? GetSingleLiveCreature(*map, spawnId) : nullptr;
    if (!creature || !CanDeleteSpawn(*creature))
    {
        callback({ Status::Invalid, spawnId });
        return;
    }

    if (!PendingDeletions.insert(spawnId).second)
    {
        callback({ Status::Busy, spawnId });
        return;
    }

    uint32 const mapId = data->mapId;
    std::string predicate = DeletePredicate(*data);
    std::string const query = Trinity::StringFormat("SELECT COUNT(*) FROM creature c WHERE {}", predicate);
    Queries.AddCallback(WorldDatabase.AsyncQuery(query.c_str()).WithCallback(
        [spawnId, mapId, entry = data->id, position = data->spawnPoint, guid = creature->GetGUID(),
            predicate = std::move(predicate), callback = std::move(callback)](QueryResult result)
        {
            if (!result)
            {
                FinishDelete(spawnId, Status::DatabaseError, callback);
                return;
            }

            Map const* currentMap = sMapMgr->FindMap(mapId, 0);
            Creature const* current = currentMap ? GetSingleLiveCreature(*currentMap, spawnId) : nullptr;
            if (result->Fetch()[0].GetUInt64() != 1 || !current || current->GetGUID() != guid || current->GetEntry() != entry
                || !CanDeleteSpawn(*current) || current->GetCreatureData()->spawnPoint != position)
            {
                FinishDelete(spawnId, Status::Invalid, callback);
                return;
            }

            SubmitDelete(spawnId, mapId, predicate, callback);
        }));
}

void Update()
{
    Transactions.ProcessReadyCallbacks();
    Queries.ProcessReadyCallbacks();
}
}
