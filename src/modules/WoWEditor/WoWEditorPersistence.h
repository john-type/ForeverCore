#ifndef WOWEDITOR_PERSISTENCE_H
#define WOWEDITOR_PERSISTENCE_H

#include "Define.h"
#include <functional>

class Creature;
class Map;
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
};

using Callback = std::function<void(Result)>;

bool IsSupportedMap(Map const& map);
bool CanDeleteSpawn(Creature const& creature);

// Run these on the world thread. Validation errors can complete inline.
void Save(uint32 entry, uint32 display, Map& map, Position const& position, Callback callback);
void Delete(uint64 spawnId, Callback callback);
void Update();
}

#endif
