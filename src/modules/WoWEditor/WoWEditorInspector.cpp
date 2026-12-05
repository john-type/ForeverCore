#include "WoWEditorInspector.h"
#include "CreatureData.h"
#include "DB2Stores.h"
#include "Map.h"
#include "MovementDefines.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "StringFormat.h"
#include "WorldSession.h"
#include <array>
#include <charconv>
#include <limits>

namespace WoWEditor::Inspector
{
namespace
{
template <typename UInt>
std::optional<UInt> ParseNumber(std::string_view value)
{
    if (value.empty())
        return std::nullopt;

    UInt number;
    auto const [end, error] = std::from_chars(value.data(), value.data() + value.size(), number);
    if (error != std::errc{} || end != value.data() + value.size())
        return std::nullopt;
    return number;
}

std::string_view LocalizedName(LocalizedString const& names, LocaleConstant locale)
{
    if (IsValidLocale(locale))
        if (char const* name = names[locale]; name && *name)
            return name;
    return names[LOCALE_enUS] ? names[LOCALE_enUS] : "";
}

std::string ClassName(uint32 unitClass)
{
    switch (unitClass)
    {
        case UNIT_CLASS_WARRIOR: return "Warrior";
        case UNIT_CLASS_PALADIN: return "Paladin";
        case UNIT_CLASS_ROGUE: return "Rogue";
        case UNIT_CLASS_MAGE: return "Mage";
        default: return std::to_string(unitClass);
    }
}

std::string FactionName(uint32 id, LocaleConstant locale)
{
    if (FactionTemplateEntry const* factionTemplate = sFactionTemplateStore.LookupEntry(id))
        if (FactionEntry const* faction = sFactionStore.LookupEntry(factionTemplate->Faction))
            if (std::string_view const name = LocalizedName(faction->Name, locale); !name.empty())
                return Trinity::StringFormat("{} ({})", name, id);
    return std::to_string(id);
}

void AddGeneralRows(Rows& rows, Player const& player, CreatureTemplate const& creature)
{
    static constexpr std::array Classifications{ "Normal", "Elite", "Rare Elite", "Obsolete", "Rare", "Trivial", "Minor" };
    LocaleConstant const locale = player.GetSession()->GetSessionDbLocaleIndex();
    rows.emplace_back("Entry ID", std::to_string(creature.Entry));
    if (auto const levels = GetTemplateLevelRange(player, creature))
        rows.emplace_back("Level range", Trinity::StringFormat("{}–{} ({})", levels->Minimum, levels->Maximum,
            levels->Classic ? "Classic template" : "current context"));
    else
        rows.emplace_back("Level range", "Depends on spawn location");

    CreatureTypeEntry const* type = sCreatureTypeStore.LookupEntry(creature.type);
    std::string_view const typeName = type ? LocalizedName(type->Name, locale) : std::string_view{};
    rows.emplace_back("Type", typeName.empty() ? std::to_string(creature.type) : std::string(typeName));
    auto const classification = static_cast<std::size_t>(creature.Classification);
    rows.emplace_back("Classification", classification < Classifications.size()
        ? Classifications[classification] : std::to_string(classification));
    rows.emplace_back("Faction template", FactionName(creature.faction, locale));
    rows.emplace_back("Unit class", ClassName(creature.unit_class));
    std::string displays;
    for (CreatureModel const& model : creature.Models)
    {
        if (!displays.empty())
            displays += " / ";
        displays += std::to_string(model.CreatureDisplayID);
    }
    rows.emplace_back("Display IDs", displays.empty() ? "None" : std::move(displays));
}

std::string MovementName(uint32 type)
{
    switch (type)
    {
        case IDLE_MOTION_TYPE: return "Idle";
        case RANDOM_MOTION_TYPE: return "Random wander";
        case WAYPOINT_MOTION_TYPE: return "Waypoint";
        default: return std::to_string(type);
    }
}

void AddMovementRows(Rows& rows, CreatureTemplate const& creature)
{
    rows.emplace_back("Walk baseline", Trinity::StringFormat("{:.2f} yd/s ({:.2f}× template)",
        baseMoveSpeed[MOVE_WALK] * creature.speed_walk, creature.speed_walk));
    rows.emplace_back("Run baseline", Trinity::StringFormat("{:.2f} yd/s ({:.2f}× template)",
        baseMoveSpeed[MOVE_RUN] * creature.speed_run, creature.speed_run));
    rows.emplace_back("Movement type", MovementName(creature.MovementType));
    rows.emplace_back("Template model scale", Trinity::StringFormat("{:.2f}×", creature.scale));
    for (CreatureModel const& model : creature.Models)
    {
        rows.emplace_back(Trinity::StringFormat("Display {} scale", model.CreatureDisplayID),
            Trinity::StringFormat("{:.2f}×", model.DisplayScale));
        if (CreatureModelInfo const* info = sObjectMgr->GetCreatureModelInfo(model.CreatureDisplayID))
        {
            float const scale = creature.scale * model.DisplayScale;
            rows.emplace_back(Trinity::StringFormat("{} combat reach", model.CreatureDisplayID),
                Trinity::StringFormat("{:.2f} yd ({:.2f} base)", info->combat_reach * scale, info->combat_reach));
            rows.emplace_back(Trinity::StringFormat("{} bounding radius", model.CreatureDisplayID),
                Trinity::StringFormat("{:.2f} yd ({:.2f} base)", info->bounding_radius * scale, info->bounding_radius));
        }
    }
    rows.emplace_back("Context", "Model choice, spawn overrides and auras can change these values.");
}

void AddOtherRows(Rows& rows, Player const& player, CreatureTemplate const& creature)
{
    rows.emplace_back("AI name", creature.AIName.empty() ? "Default" : creature.AIName);
    std::string const& script = sObjectMgr->GetScriptName(creature.ScriptID);
    rows.emplace_back("Script name", script.empty() ? "None configured" : script);
    rows.emplace_back("NPC flags (template)", Trinity::StringFormat("0x{:016X}", creature.npcflag));
    rows.emplace_back("Unit flags (template)", Trinity::StringFormat("0x{:08X}", creature.unit_flags));
    rows.emplace_back("Unit flags 2 / 3", Trinity::StringFormat("0x{:08X} / 0x{:08X}", creature.unit_flags2, creature.unit_flags3));

    CreatureDifficulty const* difficulty = creature.GetDifficulty(player.GetMap()->GetDifficultyID());
    rows.emplace_back("Loot template ID", std::to_string(difficulty->LootID));
    std::string spells;
    for (uint32 spell : creature.spells)
        if (spell)
        {
            if (!spells.empty())
                spells += " / ";
            spells += std::to_string(spell);
        }
    rows.emplace_back("Assigned spell IDs", spells.empty() ? "None" : std::move(spells));

    bool hasEquipment = false;
    // The loader uses unsigned set IDs. The lookup takes int8 and reserves -1 (255) for a random set.
    for (unsigned set = 1; set < std::numeric_limits<uint8>::max(); ++set)
    {
        int8 id = static_cast<int8>(set);
        if (EquipmentInfo const* equipment = sObjectMgr->GetEquipmentInfo(creature.Entry, id))
        {
            hasEquipment = true;
            rows.emplace_back(Trinity::StringFormat("Equipment set {}", set),
                Trinity::StringFormat("Main {} / off {} / ranged {}", equipment->Items[0].ItemId,
                    equipment->Items[1].ItemId, equipment->Items[2].ItemId));
        }
    }
    if (!hasEquipment)
        rows.emplace_back("Equipment sets", "None configured");
}

CatalogReply PageRows(Rows const& rows, uint32 offset, std::string const& subject)
{
    if (offset > rows.size())
        return { false, "BAD_REQUEST" };

    constexpr std::size_t MaxOffsetBytes = std::numeric_limits<uint32>::digits10 + 1;
    std::size_t const headerBudget = MaxOffsetBytes + 1 + subject.size();
    std::string entries;
    std::size_t end = offset;
    for (; end < rows.size(); ++end)
    {
        auto const& [label, value] = rows[end];
        std::string row = "|" + ClipField(label, 40) + "," + ClipField(value, 120);
        if (headerBudget + entries.size() + row.size() > PayloadBudget)
            break;
        entries += row;
    }
    return { true, std::to_string(end < rows.size() ? end : 0) + "|" + subject + entries };
}
}

CatalogReply Handle(Player& player, std::string_view operation, std::string_view arguments)
{
    std::size_t const separator = arguments.find('|');
    if (separator == std::string_view::npos)
        return { false, "BAD_REQUEST" };

    std::string_view const subject = arguments.substr(0, separator);
    arguments.remove_prefix(separator + 1);
    Rows rows;
    if (operation == "SPAWN_INSPECT")
    {
        auto id = ParseNumber<std::uint64_t>(subject);
        auto const offset = ParseNumber<uint32>(arguments);
        if (!id || !offset || (!*id && *offset))
            return { false, "BAD_REQUEST" };
        if (std::string_view const error = AddSpawnRows(rows, player, *id); !error.empty())
            return { false, std::string(error) };
        return PageRows(rows, *offset, std::to_string(*id));
    }

    std::size_t const tabEnd = arguments.find('|');
    if (tabEnd == std::string_view::npos)
        return { false, "BAD_REQUEST" };
    auto const id = ParseNumber<uint32>(subject);
    auto const offset = ParseNumber<uint32>(arguments.substr(tabEnd + 1));
    if (!id || !*id || !offset || !player.FindMap())
        return { false, "BAD_REQUEST" };
    CreatureTemplate const* creature = sObjectMgr->GetCreatureTemplate(*id);
    if (!creature)
        return { false, "NOT_FOUND" };

    std::string_view const tab = arguments.substr(0, tabEnd);
    if (tab == "GENERAL")
        AddGeneralRows(rows, player, *creature);
    else if (tab == "COMBAT")
        AddCombatRows(rows, player, *creature);
    else if (tab == "MOVEMENT")
        AddMovementRows(rows, *creature);
    else if (tab == "OTHER")
        AddOtherRows(rows, player, *creature);
    else
        return { false, "BAD_REQUEST" };
    return PageRows(rows, *offset, std::to_string(*id));
}
}
