#include "WoWEditorInspector.h"
#include "Creature.h"
#include "DatabaseEnv.h"
#include "GameTime.h"
#include "Map.h"
#include "MovementDefines.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "StringFormat.h"
#include "World.h"
#include "WorldSession.h"
#include <charconv>
#include <ctime>
#include <limits>
#include <numbers>

namespace WoWEditor::Inspector
{
namespace
{
std::string FormatSeconds(std::int64_t seconds)
{
    return Trinity::StringFormat("{} s ({:.2f} min)", seconds, static_cast<double>(seconds) / 60.0);
}

std::string FormatPosition(Position const& position)
{
    return Trinity::StringFormat("X {:.2f}, Y {:.2f}, Z {:.2f}, facing {:.1f} deg",
        position.GetPositionX(), position.GetPositionY(), position.GetPositionZ(),
        position.GetOrientation() * (180.0f / std::numbers::pi_v<float>));
}

std::string MovementName(std::uint8_t movement)
{
    switch (movement)
    {
        case IDLE_MOTION_TYPE: return "Idle";
        case RANDOM_MOTION_TYPE: return "Random wander";
        case WAYPOINT_MOTION_TYPE: return "Waypoint patrol";
        default: return Trinity::StringFormat("ID {}", movement);
    }
}

std::string_view StateName(Creature const& creature)
{
    switch (creature.getDeathState())
    {
        case ALIVE: return creature.IsInCombat() ? "Alive, in combat" : "Alive";
        case JUST_DIED: return "Dying";
        case CORPSE: return "Corpse";
        case DEAD: return "Dead";
        case JUST_RESPAWNED: return "Respawning";
    }
    return "Unknown";
}

void AddRespawnRows(Rows& rows, Creature const& creature, CreatureData const& data, Map const& map)
{
    std::uint32_t const baseDelay = creature.GetRespawnDelay();
    std::uint32_t const classicDelay = creature.GetClassicRespawnDelay();
    rows.emplace_back("Configured respawn", FormatSeconds(data.spawntimesecs));
    if (static_cast<std::int64_t>(baseDelay) != data.spawntimesecs)
        rows.emplace_back("Runtime base delay", FormatSeconds(baseDelay));
    // Apply the live population calculation to a local copy. The observed
    // countdown below can differ when the creature died under different conditions.
    if (data.spawnGroupData && (data.spawnGroupData->flags & SPAWNGROUP_FLAG_DYNAMIC_SPAWN_RATE)
        && !map.IsBattlegroundOrArena() && sWorld->getIntConfig(CONFIG_RESPAWN_DYNAMICMODE) == 1)
    {
        std::uint32_t adjustedDelay = classicDelay;
        map.ApplyDynamicModeRespawnScaling(&creature, data.spawnId, adjustedDelay, 1);
        rows.emplace_back("Classic respawn delay", FormatSeconds(classicDelay));
        rows.emplace_back("Effective delay now", FormatSeconds(adjustedDelay) + " (with population scaling)");
    }
    else
        rows.emplace_back("Effective respawn delay", FormatSeconds(classicDelay));

    bool const compatibility = creature.GetRespawnCompatibilityMode();
    rows.emplace_back("Corpse decay delay", FormatSeconds(creature.GetCorpseDelay()));
    rows.emplace_back("Respawn scheduling", compatibility ? "Compatibility mode includes corpse delay in the timer."
        : "A remaining corpse can hold the respawn after the timer is due.");
    if (creature.IsDungeonBoss() && !baseDelay)
        rows.emplace_back("Respawn rule", "This boss does not respawn on a timer in the instance.");
    else if (baseDelay && map.IsRaid() && map.PersistsRespawnTimes())
        rows.emplace_back("Respawn rule", "This raid holds killed spawns until the lockout resets.");

    std::time_t const scheduled = compatibility ? creature.GetRespawnTime() : map.GetCreatureRespawnTime(data.spawnId);
    std::time_t const now = GameTime::GetGameTime();
    if (scheduled == std::numeric_limits<std::time_t>::max())
        rows.emplace_back("Scheduled respawn", "No finite countdown (held by a lockout or spawn rule)");
    else if (scheduled > now)
        rows.emplace_back("Scheduled respawn", FormatSeconds(scheduled - now) + " remaining");
    else if (creature.IsAlive() || !scheduled)
        rows.emplace_back("Scheduled respawn", "No active countdown");
    else
        rows.emplace_back("Scheduled respawn", "Due");

    if (data.poolId)
        rows.emplace_back("Spawn pool", Trinity::StringFormat("ID {} (the pool selects the next spawn)", data.poolId));

    ObjectGuid const linked = sObjectMgr->GetLinkedRespawnGuid(
        ObjectGuid::Create<HighGuid::Creature>(map.GetId(), creature.GetEntry(), data.spawnId));
    if (!linked.IsEmpty())
        rows.emplace_back("Linked respawn", Trinity::StringFormat("{} spawn {}",
            linked.IsGameObject() ? "Game object" : "Creature", linked.GetCounter()));
}

template <typename T>
void AddFlagOverride(Rows& rows, std::string_view label, Optional<T> const& value)
{
    if (value)
        rows.emplace_back(label, Trinity::StringFormat("0x{:X}", static_cast<std::uint64_t>(*value)));
}

void AddOverrideRows(Rows& rows, Creature const& creature, CreatureData const& data, Map const& map)
{
    if (auto const* levels = sObjectMgr->GetCreatureClassicSpawnLevel(data.spawnId))
        rows.emplace_back("Spawn level override", Trinity::StringFormat("{} to {}", levels->first, levels->second));
    rows.emplace_back("Live level", std::to_string(creature.GetLevel()));
    rows.emplace_back("Live display", std::to_string(creature.GetDisplayId()));
    if (creature.GetNativeDisplayId() != creature.GetDisplayId())
        rows.emplace_back("Native display", std::to_string(creature.GetNativeDisplayId()));
    rows.emplace_back("Spawn display override", data.display ? std::to_string(data.display->CreatureDisplayID) : "Template choice");

    std::string equipment = data.equipmentId == -1 ? "Random" : (data.equipmentId == 0 ? "None" : std::to_string(static_cast<uint8>(data.equipmentId)));
    rows.emplace_back("Loaded spawn equipment", std::move(equipment));
    rows.emplace_back("Live equipment set", std::to_string(creature.GetCurrentEquipmentId()));

    rows.emplace_back("Spawn movement", MovementName(data.movementType));
    if (creature.GetDefaultMovementType() != data.movementType)
        rows.emplace_back("Live default movement", MovementName(creature.GetDefaultMovementType()));
    rows.emplace_back("Spawn wander radius", Trinity::StringFormat("{:.2f} yd", data.wander_distance));
    if (creature.GetWaypointPathId())
        rows.emplace_back("Live waypoint path", std::to_string(creature.GetWaypointPathId()));
    if (CreatureMovementData const* movement = sObjectMgr->GetCreatureMovementOverride(data.spawnId))
    {
        std::string description = movement->ToString();
        if (description.starts_with(", "))
            description.erase(0, 2);
        rows.emplace_back("Spawn movement override", std::move(description));
    }
    if (CreatureAddon const* addon = sObjectMgr->GetCreatureAddon(data.spawnId))
        rows.emplace_back("Spawn addon override", Trinity::StringFormat("Path {}, mount {}, emote {}, auras {}",
            addon->PathId, addon->mount, addon->emote, addon->auras.size()));

    if (!creature.GetAIName().empty())
        rows.emplace_back("Creature AI", creature.GetAIName());
    if (data.scriptId)
        rows.emplace_back("Spawn script override", sObjectMgr->GetScriptName(data.scriptId));
    else if (creature.GetScriptId())
        rows.emplace_back("Template script", creature.GetScriptName());
    if (!data.StringId.empty())
        rows.emplace_back("Spawn string ID", data.StringId);

    if (data.curHealthPct)
        rows.emplace_back("Spawn health override", Trinity::StringFormat("{}%", *data.curHealthPct));
    AddFlagOverride(rows, "Spawn NPC flags", data.npcflag);
    AddFlagOverride(rows, "Spawn unit flags", data.unit_flags);
    AddFlagOverride(rows, "Spawn unit flags 2", data.unit_flags2);
    AddFlagOverride(rows, "Spawn unit flags 3", data.unit_flags3);
    if (CreatureStaticFlagsOverride const* flags = sObjectMgr->GetCreatureStaticFlagsOverride(data.spawnId, map.GetDifficultyID()))
    {
        AddFlagOverride(rows, "Spawn static flags 1", flags->StaticFlags1);
        AddFlagOverride(rows, "Spawn static flags 2", flags->StaticFlags2);
        AddFlagOverride(rows, "Spawn static flags 3", flags->StaticFlags3);
        AddFlagOverride(rows, "Spawn static flags 4", flags->StaticFlags4);
        AddFlagOverride(rows, "Spawn static flags 5", flags->StaticFlags5);
        AddFlagOverride(rows, "Spawn static flags 6", flags->StaticFlags6);
        AddFlagOverride(rows, "Spawn static flags 7", flags->StaticFlags7);
        AddFlagOverride(rows, "Spawn static flags 8", flags->StaticFlags8);
    }
}
}

CatalogReply ReadCorpseDecay(std::string_view arguments, bool editable)
{
    if (arguments.empty())
        return { false, "BAD_REQUEST" };
    std::uint32_t entry;
    auto const [end, error] = std::from_chars(arguments.data(), arguments.data() + arguments.size(), entry);
    if (error != std::errc{} || end != arguments.data() + arguments.size() || !entry)
        return { false, "BAD_REQUEST" };
    CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(entry);
    if (!creature)
        return { false, "NOT_FOUND" };

    return { true, Trinity::StringFormat("{}|{}|{}", entry, Creature::GetDefaultCorpseDelay(creature->Classification), editable ? 1 : 0) };
}

void ReadRespawn(WorldSession& session, std::string_view operation, std::string_view arguments, std::function<void(CatalogReply)> callback)
{
    if (arguments.empty())
        return callback({ false, "BAD_REQUEST" });

    std::uint64_t id;
    auto const [end, error] = std::from_chars(arguments.data(), arguments.data() + arguments.size(), id);
    if (error != std::errc{} || end != arguments.data() + arguments.size() || !id)
        return callback({ false, "BAD_REQUEST" });

    if (operation == "NPC_RESPAWN")
    {
        if (id > std::numeric_limits<std::uint32_t>::max())
            return callback({ false, "BAD_REQUEST" });

        auto const entry = static_cast<std::uint32_t>(id);
        if (!sObjectMgr->GetCreatureTemplate(entry))
            return callback({ false, "NOT_FOUND" });

        // The creature table indexes entry ID. MIN and MAX distinguish all three cases in one row.
        std::string const query = Trinity::StringFormat(
            "SELECT MIN(spawntimesecs) AS minimumDelay, MAX(spawntimesecs) AS maximumDelay FROM creature WHERE id = {}", entry);
        session.GetQueryProcessor().AddCallback(WorldDatabase.AsyncQuery(query.c_str())).WithCallback(
            [entry, callback = std::move(callback)](QueryResult result)
            {
                if (!result)
                    return callback({ false, "RESPAWN_UNAVAILABLE" });

                Field const* fields = result->Fetch();
                if (fields[0].IsNull())
                    return callback({ true, Trinity::StringFormat("{}|DEFAULT|{}", entry, Creature::DefaultRespawnDelay) });

                uint32 const minimum = fields[0].GetUInt32();
                if (minimum == fields[1].GetUInt32())
                    return callback({ true, Trinity::StringFormat("{}|UNIFORM|{}", entry, minimum) });

                callback({ true, Trinity::StringFormat("{}|VARIES|{}", entry, Creature::DefaultRespawnDelay) });
            });
        return;
    }

    if (operation != "SPAWN_RESPAWN")
        return callback({ false, "BAD_REQUEST" });

    // A LEFT JOIN preserves the distinction between an absent spawn and a failed query.
    std::string const query = Trinity::StringFormat(
        "SELECT c.id, c.spawntimesecs FROM (SELECT CAST({} AS UNSIGNED) AS guid) requested "
        "LEFT JOIN creature c ON c.guid = requested.guid", id);
    session.GetQueryProcessor().AddCallback(WorldDatabase.AsyncQuery(query.c_str())).WithCallback(
        [id, callback = std::move(callback)](QueryResult result)
        {
            if (!result)
                return callback({ false, "RESPAWN_UNAVAILABLE" });

            Field const* fields = result->Fetch();
            if (fields[0].IsNull())
                return callback({ false, "NOT_FOUND" });

            callback({ true, Trinity::StringFormat("{}|{}|{}", id, fields[0].GetUInt32(), fields[1].GetUInt32()) });
        });
}

std::string_view AddSpawnRows(Rows& rows, Player& player, std::uint64_t& spawnId)
{
    Map const* map = player.FindMap();
    if (!map || !player.IsInWorld() || player.IsBeingTeleported())
        return "INVALID_CONTEXT";

    Unit const* selected = player.GetSelectedUnit();
    Creature const* creature = selected ? selected->ToCreature() : nullptr;
    CreatureData const* data = creature ? creature->GetCreatureData() : nullptr;
    if (!creature || !data || !data->dbData || !data->spawnId || creature->GetSpawnId() != data->spawnId
        || creature->IsSummon() || creature->IsPet() || creature->IsTotem() || !creature->IsInWorld()
        || creature->FindMap() != map || !player.InSamePhase(creature) || !player.HaveAtClient(creature)
        || sObjectMgr->GetCreatureData(data->spawnId) != data)
        return spawnId ? "STALE_TARGET" : "SELECT_PERSISTENT_CREATURE";
    if (spawnId && spawnId != data->spawnId)
        return "STALE_TARGET";

    spawnId = data->spawnId;
    LocaleConstant const locale = player.GetSession() ? player.GetSession()->GetSessionDbLocaleIndex() : DEFAULT_LOCALE;
    rows.emplace_back("Name", creature->GetNameForLocaleIdx(locale));
    rows.emplace_back("Spawn ID", std::to_string(spawnId));
    rows.emplace_back("Template ID", std::to_string(data->id));
    if (creature->GetEntry() != data->id)
        rows.emplace_back("Live template ID", std::to_string(creature->GetEntry()));
    rows.emplace_back("State", StateName(*creature));
    AddRespawnRows(rows, *creature, *data, *map);

    rows.emplace_back("Map", Trinity::StringFormat("{} (ID {})", map->GetMapName(), map->GetId()));
    if (map->GetInstanceId())
        rows.emplace_back("Instance ID", std::to_string(map->GetInstanceId()));
    if (data->mapId != map->GetId())
        rows.emplace_back("Spawn map ID", std::to_string(data->mapId));
    rows.emplace_back("Live position", FormatPosition(*creature));
    rows.emplace_back(creature->IsSpawnedOnTransport() ? "Spawn transport offsets" : "Loaded spawn position", FormatPosition(data->spawnPoint));
    if (data->phaseUseFlags || data->phaseId || data->phaseGroup || data->terrainSwapMap != -1)
        rows.emplace_back("Spawn phase data", Trinity::StringFormat("Phase {}, group {}, flags 0x{:X}, terrain map {}",
            data->phaseId, data->phaseGroup, data->phaseUseFlags, data->terrainSwapMap));
    if (data->spawnGroupData)
    {
        SpawnGroupTemplateData const& group = *data->spawnGroupData;
        rows.emplace_back("Spawn group", Trinity::StringFormat("ID {}, {} ({})", group.groupId, group.name,
            map->IsSpawnGroupActive(group.groupId) ? "active" : "inactive"));
    }
    AddOverrideRows(rows, *creature, *data, *map);
    return {};
}
}
