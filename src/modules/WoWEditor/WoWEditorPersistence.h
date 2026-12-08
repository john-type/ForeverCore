#ifndef WOWEDITOR_PERSISTENCE_H
#define WOWEDITOR_PERSISTENCE_H

#include "Define.h"
#include "WoWEditorStats.h"
#include <functional>
#include <optional>
#include <string>
#include <string_view>

class Creature;
class Map;
class WorldSession;
struct Position;

namespace WoWEditor::Persistence
{
enum class Status
{
    Success,
    Invalid,
    Busy,
    DatabaseError,
    SaveUnconfirmed,
    DeleteUnconfirmed,
    SavedWithoutLiveSpawn,
    DeletedWithCleanupError
};

struct Result
{
    Status Outcome;
    uint64 SpawnId;
    std::string Rejection = {};
};

using Callback = std::function<void(Result)>;

struct PreparedName
{
    int32 RecordId;
    uint32 UniqueId;
    std::string Text;
};

bool IsSupportedMap(Map const& map);
bool CanSaveStats();
bool CanSaveStatRanges();
bool CanSaveName();
bool CanSaveCorpseDecay();
bool CanSaveCombat();
std::string_view GetDeleteRejection(Creature const& creature);

// Run these on the world thread. Validation errors can complete inline.
std::optional<PreparedName> PrepareName(std::string_view text, WorldSession& owner);
void Save(uint32 entry, uint32 display, Map& map, Position const& position, Stats::Overrides const& overrides,
    std::optional<uint32> respawnSeconds, std::optional<uint32> corpseDecaySeconds, std::optional<PreparedName> const& name, Callback callback);
void Delete(uint64 spawnId, Callback callback);
void Update();
}

#endif
