#ifndef WOW_EDITOR_INSPECTOR_H
#define WOW_EDITOR_INSPECTOR_H

#include "WoWEditorProtocol.h"
#include <cstdint>
#include <functional>
#include <utility>
#include <vector>

class Player;
class WorldSession;
struct CreatureTemplate;

namespace WoWEditor::Inspector
{
using Rows = std::vector<std::pair<std::string, std::string>>;

struct LevelRange
{
    unsigned Minimum;
    unsigned Maximum;
    bool Classic;
};

CatalogReply Handle(Player& player, std::string_view operation, std::string_view arguments);
CatalogReply ReadCombatDefaults(Player const& player, std::string_view arguments, bool editablePermission);
CatalogReply ReadCombatRange(Player const& player, std::uint32_t entry, Stats::Overrides const& levelAndAttackTime,
    std::optional<std::uint32_t> sample, std::uint32_t areaId, bool editablePermission);
CatalogReply ReadCorpseDecay(std::string_view arguments, bool editable);
void ReadRespawn(WorldSession& session, std::string_view operation, std::string_view arguments, std::function<void(CatalogReply)> callback);
std::optional<LevelRange> GetTemplateLevelRange(Player const& player, CreatureTemplate const& creature);
void AddCombatRows(Rows& rows, Player const& player, CreatureTemplate const& creature);
std::string_view AddSpawnRows(Rows& rows, Player& player, std::uint64_t& spawnId);
}

#endif
